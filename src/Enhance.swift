import AppKit
import AVFoundation
import VideoToolbox
import CoreImage
import QuartzCore
import Metal

/// Enhance: the Mac's own video hardware makes the big screen look better than the feed it gets.
/// 720p-class feeds are upscaled to 1080p (Apple's live super resolution) and ~30 fps feeds get an
/// in-between frame for every real one (60 fps). Only the big / full-screen tile, only when it helps:
/// a feed already as sharp as the screen isn't upscaled, and 1080p is never smoothed (an M1 needs
/// ~90 ms per 1080p frame for that; 720p takes ~6 ms). V or Settings toggles it.
enum Enhance {
    static let changed = Notification.Name("slate.enhance")
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "enhance") }
        set { UserDefaults.standard.set(newValue, forKey: "enhance"); NotificationCenter.default.post(name: changed, object: nil) }
    }
    /// Invent in-between frames for 30 fps channels. Off by default: on an M1 the invented frames are softer
    /// than real ones, and with half of what you see invented, faces in wide shots turn to mush.
    static var smooth: Bool {
        get { UserDefaults.standard.bool(forKey: "enhanceSmooth") }
        set { UserDefaults.standard.set(newValue, forKey: "enhanceSmooth"); NotificationCenter.default.post(name: changed, object: nil) }
    }
    /// V and Settings cycle: off → sharpen → sharpen + smooth → off.
    static func next() {
        if !on { on = true; smooth = false } else if !smooth { smooth = true } else { on = false; smooth = false }
    }
    static var state: String {
        !on ? "Enhance off" : smooth ? "Enhance: sharpen + smooth 30 fps (smoothing softens fast action)" : "Enhance: sharpen (real frames only)"
    }
    static var supported: Bool {
        if #available(macOS 26.0, *) {
            return VTLowLatencySuperResolutionScalerConfiguration.isSupported || VTLowLatencyFrameInterpolationConfiguration.isSupported
        }
        return false
    }
    static var label: String {
        !supported ? "Enhance picture: needs macOS 26" : "Enhance picture (V): " + (!on ? "off" : smooth ? "sharpen + smooth 30 fps" : "sharpen")
    }
}

/// One line per channel with the feed's real size and frame rate (names only, never links), so we know
/// which channels Enhance can help. ~/Library/Application Support/DeVigTV/feeds.txt
enum FeedLog {
    private static var seen = Set<String>()
    static func note(_ name: String, _ w: Int, _ h: Int, _ fps: Int) {
        let key = "\(name)|\(w)x\(h)|\(fps)"
        guard w > 0, fps > 0, !seen.contains(key) else { return }
        seen.insert(key)
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeVigTV")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("feeds.txt")
        let help = (w <= 1280 ? "sharpen" : "") + (fps <= 31 && w <= 1280 ? (w <= 1280 ? "+smooth" : "smooth") : "")
        let line = String(format: "%@  %@  %dx%d  %d fps  %@\n", ISO8601DateFormatter().string(from: Date()), name, w, h, fps, help.isEmpty ? "already full quality" : "enhance: " + help)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
}

@available(macOS 26.0, *)
final class Enhancer: NSObject {
    /// Sits on top of the normal picture; hidden whenever enhanced frames stop coming, so the plain video shows through.
    let view = NSView()
    private let display = AVSampleBufferDisplayLayer()
    private var output: AVPlayerItemVideoOutput?
    private weak var item: AVPlayerItem?
    private var timer: Timer?          // main thread, 10 Hz: only shows/hides the overlay
    private var puller: Thread?        // pulls every real frame off the main thread, so a busy UI can't drop frames
    private var running = false
    private var pending = 0
    private var timebase: CMTimebase?
    /// How far ahead of the clock we ask the decoder for frames, so each one is ready before it's due.
    private let lookahead = CMTime(value: 1, timescale: 10)
    private var leads: [Double] = []
    private var lateCount = 0, dropCount = 0
    var wantScale = false
    var wantSmooth = true
    /// Test hook: called on the work queue with (source, enhanced) once in a while.
    /// (source, upscaled without cleanup, final) — so a test can compare all three on the same frame.
    var onSample: ((CVPixelBuffer, CVPixelBuffer, CVPixelBuffer) -> Void)?
    /// Cleanup strength: 0 = off, 1 = full. Smooths streaming blockiness / shimmer before upscaling, keeps edges.
    var cleanStrength: Float = 0.6
    /// Test hook: (invented in-between frame, the real frame right after it).
    var onMid: ((CVPixelBuffer, CVPixelBuffer) -> Void)?
    private var cleanMs: [Double] = []

    // work-queue state
    private let q = DispatchQueue(label: "slate.enhance", qos: .userInteractive)
    private var srcW = 0, srcH = 0
    private var sr: VTFrameProcessor?, srPool: CVPixelBufferPool?
    private var fi: VTFrameProcessor?, fiPool: CVPixelBufferPool?
    private var prev: CVPixelBuffer?, prevT = -1.0
    private var fmt: CMVideoFormatDescription?, fmtW = 0, fmtH = 0

    // stats (written on the queue, read on main)
    private let lock = NSLock()
    private var lastShown = 0.0
    private var msWindow: [Double] = []
    private var shownCount = 0, procCount = 0, smoothCount = 0
    private var dtWindow: [Double] = []
    /// Median and spread of the gap between real frames (ms), for diagnosing odd feeds.
    /// Real frames that never made it to the screen (a gap of 1.5× the normal frame time or more).
    var skipped: Int {
        lock.lock(); defer { lock.unlock() }
        let s = dtWindow.sorted(); guard s.count > 10 else { return 0 }
        let med = s[s.count / 2]
        return dtWindow.reduce(0) { $0 + ($1 > med * 1.5 ? Int(($1 / med).rounded()) - 1 : 0) }
    }
    var frameGaps: (median: Double, p10: Double, p90: Double) {
        lock.lock(); defer { lock.unlock() }
        let s = dtWindow.sorted(); guard !s.isEmpty else { return (0, 0, 0) }
        return (s[s.count / 2] * 1000, s[s.count / 10] * 1000, s[s.count * 9 / 10] * 1000)
    }
    private var modeText = ""

    override init() {
        super.init()
        display.videoGravity = .resizeAspect
        display.backgroundColor = NSColor.clear.cgColor
        view.layer = display
        view.wantsLayer = true
        view.isHidden = true
    }

    var active: Bool { output != nil }

    /// "720p→1080p · 30→60 fps", or "" when nothing is being enhanced right now.
    var mode: String { lock.lock(); defer { lock.unlock() }; return CACurrentMediaTime() - lastShown < 1 ? modeText : "" }
    /// Average and worst milliseconds per source frame over the last ~2 s, frames shown, frames processed, in-betweens made.
    var stats: (avg: Double, p95: Double, shown: Int, processed: Int, smoothed: Int) {
        lock.lock(); defer { lock.unlock() }
        let s = msWindow.sorted()
        return (s.isEmpty ? 0 : s.reduce(0, +) / Double(s.count), s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * 0.95))], shownCount, procCount, smoothCount)
    }

    func start(_ newItem: AVPlayerItem?) {
        if newItem !== item { detach(); attach(newItem) }
        guard output != nil else { return }
        if timer == nil {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.watch() }
            RunLoop.main.add(t, forMode: .common); timer = t
        }
        lock.lock(); let go = !running; running = true; lock.unlock()
        if go {
            let th = Thread { [weak self] in
                while true {
                    guard let me = self else { return }
                    me.lock.lock(); let on = me.running; me.lock.unlock()
                    if !on { return }
                    autoreleasepool { me.pull() }
                    usleep(2000)
                }
            }
            th.name = "slate.enhance.pull"
            th.qualityOfService = .userInteractive
            th.start(); puller = th
        }
    }

    func stop() {
        lock.lock(); running = false; lock.unlock()
        puller = nil
        timer?.invalidate(); timer = nil
        detach()
        view.isHidden = true
        display.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    private func attach(_ it: AVPlayerItem?) {
        guard let it else { return }
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        out.suppressesPlayerRendering = false
        it.add(out)
        // show enhanced frames on the player's own clock: steady pacing, and in sync with the sound
        timebase = nil
        if let src = it.timebase {
            var tb: CMTimebase?
            CMTimebaseCreateWithSourceTimebase(allocator: nil, sourceTimebase: src, timebaseOut: &tb)
            if let tb {
                CMTimebaseSetTime(tb, time: CMTimebaseGetTime(src))
                CMTimebaseSetRate(tb, rate: 1)
                timebase = tb
                display.controlTimebase = tb
            }
        }
        display.sampleBufferRenderer.flush()
        lock.lock(); output = out; item = it; lock.unlock()
        q.async { self.prev = nil; self.prevT = -1 }
    }

    private func detach() {
        lock.lock(); let o = output, it = item; output = nil; item = nil; lock.unlock()
        if let o, let it { it.remove(o) }
    }

    private func watch() {
        lock.lock(); let last = lastShown; lock.unlock()
        let stale = CACurrentMediaTime() - last > 0.5
        if view.isHidden != stale { view.isHidden = stale }
    }

    var steps = 0, fresh = 0
    /// Pull thread: grab every new real frame a little ahead of its time and hand it to the work queue.
    private func pull() {
        steps += 1
        lock.lock(); let out = output; lock.unlock()
        guard let out else { return }
        let now = out.itemTime(forHostTime: CACurrentMediaTime())
        let ask = CMTimeAdd(now, lookahead)
        var shown = CMTime.invalid
        guard out.hasNewPixelBuffer(forItemTime: ask),
              let pb = out.copyPixelBuffer(forItemTime: ask, itemTimeForDisplay: &shown), shown.isValid else { return }
        fresh += 1
        lock.lock()
        leads.append(shown.seconds - now.seconds); if leads.count > 600 { leads.removeFirst() }
        if pending >= 6 { dropCount += 1; lock.unlock(); return }   // never let a backlog build: lag would grow
        pending += 1
        let scale = wantScale, smooth = wantSmooth
        lock.unlock()
        q.async {
            self.process(pb, shown.seconds, scale: scale, smooth: smooth)
            self.lock.lock(); self.pending -= 1; self.lock.unlock()
        }
    }

    /// Median ms a frame was in hand before it was due, frames that arrived too late, frames dropped for backlog.
    var pacing: (leadMs: Double, late: Int, dropped: Int) {
        lock.lock(); defer { lock.unlock() }
        let s = leads.sorted()
        return (s.isEmpty ? 0 : s[s.count / 2] * 1000, lateCount, dropCount)
    }

    /// The frame the display layer is actually showing right now (test use).
    func onScreen() -> CVPixelBuffer? { display.sampleBufferRenderer.displayedPixelBuffer() }

    // MARK: work queue

    private func process(_ pb: CVPixelBuffer, _ secs: Double, scale: Bool, smooth: Bool) {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        if w != srcW || h != srcH { rebuild(w, h) }
        let t0 = CACurrentMediaTime()
        let raw = pb
        let tc = CACurrentMediaTime()
        let pb = cleanStrength > 0 ? (clean(raw) ?? raw) : raw
        let cms = (CACurrentMediaTime() - tc) * 1000
        lock.lock(); cleanMs.append(cms); if cleanMs.count > 120 { cleanMs.removeFirst() }; lock.unlock()
        let dt = prevT >= 0 ? secs - prevT : 0
        // smooth only feeds that are normally under 45 fps; a single late frame on a 60 fps feed doesn't count
        lock.lock(); let typical = dtWindow.count >= 15 ? dtWindow.suffix(61).sorted()[min(30, dtWindow.suffix(61).count / 2)] : dt; lock.unlock()
        let doSmooth = smooth && fi != nil && prev != nil && typical > 1.0 / 45 && dt > 1.0 / 45 && dt < 0.1
        var mid: CVPixelBuffer?
        if doSmooth, let p = prev { mid = interpolate(p, pb, prevT, secs) }
        let doScale = scale && sr != nil
        let cur = doScale ? (upscale(pb, secs) ?? pb) : pb
        let midOut = mid.map { doScale ? (upscale($0, secs - dt / 2) ?? $0) : $0 }
        let ms = (CACurrentMediaTime() - t0) * 1000
        prev = pb; prevT = secs

        let outH = CVPixelBufferGetHeight(cur)
        var parts: [String] = []
        if doScale { parts.append("\(label(h))→\(label(outH))") }
        if midOut != nil { parts.append("\(Int((1 / dt).rounded()))→\(Int((2 / dt).rounded())) fps") }
        lock.lock()
        msWindow.append(ms); if msWindow.count > 120 { msWindow.removeFirst(msWindow.count - 120) }
        procCount += 1
        if dt > 0 { dtWindow.append(dt); if dtWindow.count > 3000 { dtWindow.removeFirst() } }
        if midOut != nil { smoothCount += 1 }
        modeText = parts.joined(separator: " · ")
        lock.unlock()

        if let m = midOut { show(m, at: secs - dt / 2) }
        show(cur, at: secs)
        if let cb = onMid, let m = midOut, procCount % 90 == 50 { cb(m, cur) }
        if let cb = onSample, procCount % 90 == 45 { cb(raw, (doScale ? upscale(raw, secs) : nil) ?? raw, cur) }
    }

    private func label(_ h: Int) -> String { h >= 1000 ? "1080p" : h >= 700 ? "720p" : "\(h)p" }

    private func rebuild(_ w: Int, _ h: Int) {
        sr?.endSession(); fi?.endSession()
        sr = nil; fi = nil; srPool = nil; fiPool = nil; prev = nil; prevT = -1
        srcW = w; srcH = h
        let maxD = VTLowLatencySuperResolutionScalerConfiguration.maximumDimensions ?? CMVideoDimensions(width: 1280, height: 1280)
        let minD = VTLowLatencySuperResolutionScalerConfiguration.minimumDimensions ?? CMVideoDimensions(width: 0, height: 0)
        if VTLowLatencySuperResolutionScalerConfiguration.isSupported,
           w <= Int(maxD.width), h <= Int(maxD.height), w >= Int(minD.width), h >= Int(minD.height),
           let f = VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(frameWidth: w, frameHeight: h).max() {
            let c = VTLowLatencySuperResolutionScalerConfiguration(frameWidth: w, frameHeight: h, scaleFactor: f)
            let p = VTFrameProcessor()
            if (try? p.startSession(configuration: c)) != nil {
                sr = p
                srPool = Enhancer.pool(c.destinationPixelBufferAttributes, Int((Float(w) * f).rounded()), Int((Float(h) * f).rounded()))
            }
        }
        if VTLowLatencyFrameInterpolationConfiguration.isSupported, w <= 1280, h <= 1280,
           let c = VTLowLatencyFrameInterpolationConfiguration(frameWidth: w, frameHeight: h, numberOfInterpolatedFrames: 1) {
            let p = VTFrameProcessor()
            if (try? p.startSession(configuration: c)) != nil {
                fi = p
                fiPool = Enhancer.pool(c.destinationPixelBufferAttributes, w, h)
            }
        }
        NSLog("enhance: source %dx%d  upscale %@  smooth %@", w, h, sr == nil ? "no" : "yes", fi == nil ? "no" : "yes")
    }

    // MARK: cleanup (Metal): edge-keeping smoothing of the decoded 720p frame, luma and colour planes

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    // Edge-keeping (bilateral) smoothing: neighbours that are close in brightness are averaged, real edges
    // (big brightness steps) are left alone. That removes the low-level blocking, banding and shimmer
    // streaming compression leaves, without blurring lines, numbers or faces.
    kernel void cleanY(texture2d<float, access::read> src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant float &k [[buffer(0)]],
                       uint2 g [[thread_position_in_grid]]) {
        if (g.x >= dst.get_width() || g.y >= dst.get_height()) return;
        int2 n = int2(src.get_width(), src.get_height()) - 1;
        float c = src.read(g).r, sum = 0, ws = 0;
        const float rs = 0.028;   // ~7 of 255 levels: compression noise is smaller than this, detail is bigger
        for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            float v = src.read(uint2(clamp(int2(g) + int2(x, y), int2(0), n))).r;
            float d = v - c;
            float w = exp(-float(x * x + y * y) / 4.5 - d * d / (2 * rs * rs));
            sum += v * w; ws += w;
        }
        dst.write(float4(mix(c, sum / ws, k)), g);
    }
    kernel void cleanC(texture2d<float, access::read> src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant float &k [[buffer(0)]],
                       uint2 g [[thread_position_in_grid]]) {
        if (g.x >= dst.get_width() || g.y >= dst.get_height()) return;
        int2 n = int2(src.get_width(), src.get_height()) - 1;
        float2 c = src.read(g).rg, sum = 0; float ws = 0;
        const float rs = 0.035;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 v = src.read(uint2(clamp(int2(g) + int2(x, y), int2(0), n))).rg;
            float2 d = v - c;
            float w = exp(-float(x * x + y * y) / 2.0 - dot(d, d) / (2 * rs * rs));
            sum += v * w; ws += w;
        }
        dst.write(float4(mix(c, sum / ws, k), 0, 0), g);
    }
    """
    private var mtl: MTLDevice?, mq: MTLCommandQueue?, psY: MTLComputePipelineState?, psC: MTLComputePipelineState?
    private var texCache: CVMetalTextureCache?, cleanPool: CVPixelBufferPool?, cleanW = 0, cleanH = 0, cleanBroken = false

    private func clean(_ pb: CVPixelBuffer) -> CVPixelBuffer? {
        if cleanBroken { return nil }
        if mtl == nil {
            guard let d = MTLCreateSystemDefaultDevice(), let lib = try? d.makeLibrary(source: Enhancer.shader, options: nil),
                  let fy = lib.makeFunction(name: "cleanY"), let fc = lib.makeFunction(name: "cleanC"),
                  let y = try? d.makeComputePipelineState(function: fy), let c = try? d.makeComputePipelineState(function: fc) else {
                NSLog("enhance: cleanup unavailable"); cleanBroken = true; return nil
            }
            mtl = d; mq = d.makeCommandQueue(); psY = y; psC = c
            CVMetalTextureCacheCreate(nil, nil, d, nil, &texCache)
        }
        guard CVPixelBufferGetPlaneCount(pb) == 2, let cache = texCache, let mq, let psY, let psC else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        if w != cleanW || h != cleanH || cleanPool == nil {
            cleanPool = Enhancer.pool([kCVPixelBufferPixelFormatTypeKey as String: CVPixelBufferGetPixelFormatType(pb),
                                       kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                                       kCVPixelBufferMetalCompatibilityKey as String: true], w, h)
            cleanW = w; cleanH = h
        }
        guard let out = newBuffer(cleanPool, like: pb) else { return nil }
        func tex(_ b: CVPixelBuffer, _ plane: Int, _ f: MTLPixelFormat) -> MTLTexture? {
            var t: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, b, nil, f, CVPixelBufferGetWidthOfPlane(b, plane), CVPixelBufferGetHeightOfPlane(b, plane), plane, &t)
            return t.flatMap { CVMetalTextureGetTexture($0) }
        }
        guard let sy = tex(pb, 0, .r8Unorm), let sc = tex(pb, 1, .rg8Unorm),
              let dy = tex(out, 0, .r8Unorm), let dc = tex(out, 1, .rg8Unorm),
              let cb = mq.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return nil }
        var k = cleanStrength, kc = min(1, cleanStrength * 1.3)
        for (ps, s, d, kk) in [(psY, sy, dy, k), (psC, sc, dc, kc)] {
            var kv = kk
            enc.setComputePipelineState(ps)
            enc.setTexture(s, index: 0); enc.setTexture(d, index: 1)
            enc.setBytes(&kv, length: 4, index: 0)
            let tg = MTLSize(width: 16, height: 16, depth: 1)
            enc.dispatchThreadgroups(MTLSize(width: (d.width + 15) / 16, height: (d.height + 15) / 16, depth: 1), threadsPerThreadgroup: tg)
        }
        _ = k; _ = kc
        enc.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        return cb.status == .completed ? out : nil
    }

    var cleanTime: Double { lock.lock(); defer { lock.unlock() }; return cleanMs.isEmpty ? 0 : cleanMs.reduce(0, +) / Double(cleanMs.count) }

    private static func pool(_ attrs: [String: Any], _ w: Int, _ h: Int) -> CVPixelBufferPool? {
        var a = attrs
        a[kCVPixelBufferWidthKey as String] = w
        a[kCVPixelBufferHeightKey as String] = h
        var p: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 6] as CFDictionary, a as CFDictionary, &p)
        return p
    }

    private func newBuffer(_ pool: CVPixelBufferPool?, like src: CVPixelBuffer) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
        if let b { CVBufferPropagateAttachments(src, b) }   // keep the feed's colour info (BT.709 etc.)
        return b
    }

    private func run(_ p: VTFrameProcessor, _ params: VTFrameProcessorParameters) -> Bool {
        let s = DispatchSemaphore(value: 0)
        var ok = false
        p.process(parameters: params) { _, e in ok = e == nil; s.signal() }
        return s.wait(timeout: .now() + 0.25) == .success && ok
    }

    private func upscale(_ pb: CVPixelBuffer, _ secs: Double) -> CVPixelBuffer? {
        guard let p = sr, let d = newBuffer(srPool, like: pb) else { return nil }
        let t = CMTime(seconds: secs, preferredTimescale: 90000)
        guard let s = VTFrameProcessorFrame(buffer: pb, presentationTimeStamp: t),
              let df = VTFrameProcessorFrame(buffer: d, presentationTimeStamp: t) else { return nil }
        return run(p, VTLowLatencySuperResolutionScalerParameters(sourceFrame: s, destinationFrame: df)) ? d : nil
    }

    private func interpolate(_ a: CVPixelBuffer, _ b: CVPixelBuffer, _ ta: Double, _ tb: Double) -> CVPixelBuffer? {
        guard let p = fi, let d = newBuffer(fiPool, like: b) else { return nil }
        guard let fa = VTFrameProcessorFrame(buffer: a, presentationTimeStamp: CMTime(seconds: ta, preferredTimescale: 90000)),
              let fb = VTFrameProcessorFrame(buffer: b, presentationTimeStamp: CMTime(seconds: tb, preferredTimescale: 90000)),
              let fd = VTFrameProcessorFrame(buffer: d, presentationTimeStamp: CMTime(seconds: (ta + tb) / 2, preferredTimescale: 90000)),
              let params = VTLowLatencyFrameInterpolationParameters(sourceFrame: fb, previousFrame: fa, interpolationPhase: [0.5], destinationFrames: [fd])
        else { return nil }
        return run(p, params) ? d : nil
    }

    private func show(_ pb: CVPixelBuffer, at secs: Double) {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        if fmt == nil || w != fmtW || h != fmtH {
            var f: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &f)
            fmt = f; fmtW = w; fmtH = h
        } else if !CMVideoFormatDescriptionMatchesImageBuffer(fmt!, imageBuffer: pb) {
            var f: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &f)
            fmt = f
        }
        guard let fmt else { return }
        let pts = CMTime(seconds: secs, preferredTimescale: 90000)
        let onClock = timebase != nil
        if let tb = timebase, CMTimebaseGetTime(tb).seconds > secs { lock.lock(); lateCount += 1; lock.unlock() }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: onClock ? pts : .invalid, decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fmt, sampleTiming: &timing, sampleBufferOut: &sb)
        guard let sb else { return }
        if !onClock, let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let r = display.sampleBufferRenderer
        if r.status == .failed { r.flush() }
        r.enqueue(sb)
        lock.lock(); lastShown = CACurrentMediaTime(); shownCount += 1; lock.unlock()
    }
}

/// `Slate --enhancetest`: plays Apple's public HLS test stream (not the provider, so it uses none of the plan's
/// streams) muted and off screen, runs Enhance on it for 25 s, logs speed and CPU, saves a plain-vs-enhanced
/// crop to the temp folder, then quits. ~/Library/Application Support/DeVigTV/enhancetest.txt
enum EnhanceTest {
    static var on: Bool { CommandLine.arguments.contains("--enhancetest") }

    static func run() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeVigTV")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines: [String] = []
        func log(_ s: String) { NSLog("enhancetest %@", s); lines.append(s) }
        func finish() {
            try? (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("enhancetest.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
        guard #available(macOS 26.0, *), Enhance.supported else { log("Enhance not supported on this Mac"); finish(); return }
        let args = CommandLine.arguments
        var link = args.firstIndex(of: "--stream").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            ?? "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"
        var source = "test stream, not the provider"
        // --channel NAME: a real channel from Slate's cached playlist (the link is never logged)
        if let want = args.firstIndex(of: "--channel").flatMap({ $0 + 1 < args.count ? args[$0 + 1].lowercased() : nil }) {
            let list = (try? String(contentsOf: Playlist.cacheFile, encoding: .utf8)).map { Playlist.parse($0).list } ?? []
            guard let ch = list.first(where: { $0.name.lowercased() == want }) ?? list.first(where: { $0.name.lowercased().contains(want) }) else {
                log("no channel matching \(want)"); finish(); return
            }
            link = ch.url
            source = "real channel: \(ch.name)"
        }
        // open it exactly the way Slate does (same user agent, buffer and settings)
        guard let player = Pool.make(link), let item = player.currentItem else { log("couldn't open"); finish(); return }
        if let maxH = args.firstIndex(of: "--height").flatMap({ $0 + 1 < args.count ? Double(args[$0 + 1]) : nil }) {
            item.preferredMaximumResolution = CGSize(width: maxH * 16 / 9, height: maxH)
        }
        player.isMuted = true
        player.play()
        let e = Enhancer()
        var win: NSWindow?
        if args.contains("--window") {   // on-screen path (display link + display layer), kept behind other windows
            let full = args.contains("--full")   // full-screen size, like watching full screen
            let rect = full ? (NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)) : NSRect(x: 60, y: 60, width: 960, height: 540)
            let w = NSWindow(contentRect: rect, styleMask: full ? [.borderless] : [.titled], backing: .buffered, defer: false)
            if full { log(String(format: "full-screen size %.0fx%.0f, backing scale %.0f", rect.width, rect.height, NSScreen.main?.backingScaleFactor ?? 0)) }
            let pl = AVPlayerLayer(player: player); pl.videoGravity = .resizeAspect
            let v = NSView(); v.layer = pl; v.wantsLayer = true
            w.contentView = NSView(); v.frame = w.contentView!.bounds; w.contentView!.addSubview(v)
            e.view.frame = w.contentView!.bounds; w.contentView!.addSubview(e.view)
            w.orderBack(nil); win = w
        }
        e.wantScale = true
        e.wantSmooth = args.contains("--smooth")
        if args.contains("--busy") {   // stand-in for Slate's main thread: UI, other tiles, scores
            Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { _ in usleep(useconds_t.random(in: 3000...12000)) }
            log("main thread kept busy like the real app")
        }
        // watch what the display layer really shows: true on-screen frame rate and evenness
        var screenTimes: [Double] = []
        let screenLock = NSLock()
        var watching = true
        if win != nil {
            Thread.detachNewThread {
                var last: IOSurfaceID = 0
                while true {
                    screenLock.lock(); let on = watching; screenLock.unlock()
                    if !on { break }
                    if let b = e.onScreen(), let sf = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue(), IOSurfaceGetID(sf) != last {
                        last = IOSurfaceGetID(sf)
                        screenLock.lock(); screenTimes.append(CACurrentMediaTime()); screenLock.unlock()
                    }
                    usleep(1000)
                }
            }
        }
        var saved = false
        if let k = args.firstIndex(of: "--clean").flatMap({ $0 + 1 < args.count ? Float(args[$0 + 1]) : nil }) { e.cleanStrength = k }
        log(String(format: "cleanup strength %.2f", e.cleanStrength))
        var midSaved = 0
        e.onMid = { mid, real in
            midSaved += 1
            guard midSaved <= 8 else { return }
            let ctx = CIContext(), cs = CGColorSpace(name: CGColorSpace.sRGB)!
            for (n, b) in [("mid", mid), ("real", real)] {
                let img = CIImage(cvPixelBuffer: b)
                try? ctx.writePNGRepresentation(of: img, to: URL(fileURLWithPath: NSTemporaryDirectory() + "slate-enh-\(n)\(midSaved).png"), format: .RGBA8, colorSpace: cs)
            }
        }
        e.onSample = { src, srOnly, out in
            guard !saved else { return }
            saved = true
            savePair(src, srOnly, out)
        }
        func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        var started = false
        var cpu0 = 0.0, shown0 = 0, t0 = 0.0, plainCPU = 0.0
        let begin = Date()
        var plain0 = 0.0
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { tm in
            let el = Date().timeIntervalSince(begin)
            if !started {
                if player.timeControlStatus == .playing && item.presentationSize.height > 0 {
                    if plain0 == 0 { plain0 = cpu(); t0 = CACurrentMediaTime(); return }
                    if CACurrentMediaTime() - t0 < 5 { return }   // 5 s plain playback for a CPU baseline
                    plainCPU = (cpu() - plain0) / (CACurrentMediaTime() - t0)
                    started = true
                    e.start(item)
                    cpu0 = cpu(); t0 = CACurrentMediaTime(); shown0 = e.stats.shown
                    let sz = item.presentationSize
                    let fps = item.tracks.compactMap { $0.assetTrack?.nominalFrameRate }.first { $0 > 0 } ?? 0
                    log(String(format: "stream %.0fx%.0f, %.0f fps (%@)", sz.width, sz.height, fps, source))
                    log(String(format: "plain playback: %.0f%% of one core", plainCPU * 100))
                } else if el > 40 { log("stream never started: " + (item.error.map { "\($0.localizedDescription)" } ?? "no error, still waiting")); tm.invalidate(); finish() }
                return
            }
            let run = CACurrentMediaTime() - t0
            if run >= 25 {
                tm.invalidate()
                let s = e.stats
                log("mode: " + (e.mode.isEmpty ? "(nothing enhanced)" : e.mode))
                let g = e.frameGaps
                log(String(format: "gap between real frames: median %.1f ms (10%%: %.1f, 90%%: %.1f)  player: %@  stalls: %d", g.median, g.p10, g.p90,
                           player.timeControlStatus == .playing ? "playing" : player.timeControlStatus == .paused ? "paused" : "waiting/buffering",
                           item.accessLog()?.events.last?.numberOfStalls ?? -1))
                let pc = e.pacing
                log(String(format: "frames in hand before due: %.0f ms (median)  late: %d  dropped for backlog: %d", pc.leadMs, pc.late, pc.dropped))
                screenLock.lock(); watching = false
                let ts = screenTimes.filter { $0 >= t0 + 2 }; screenLock.unlock()
                if ts.count > 20 {
                    let gaps = zip(ts.dropFirst(), ts).map { ($0 - $1) * 1000 }.sorted()
                    let span = ts.last! - ts.first!
                    log(String(format: "ON SCREEN: %.1f fps  gap median %.1f ms, 95%% under %.1f ms, longest %.0f ms, gaps over 25 ms: %d",
                               Double(ts.count - 1) / span, gaps[gaps.count / 2], gaps[gaps.count * 95 / 100], gaps.last!, gaps.filter { $0 > 25 }.count))
                }
                log(String(format: "real frames skipped: %d of %d (%.0f%%)", e.skipped, e.stats.processed + e.skipped, Double(e.skipped) / Double(max(1, e.stats.processed + e.skipped)) * 100))
                log(String(format: "cleanup: %.1f ms per frame", e.cleanTime))
                if let ev = item.accessLog()?.events.last {
                    log(String(format: "stream quality picked: %.2f Mbps (download speed %.1f Mbps), %d switches", ev.indicatedBitrate / 1e6, ev.observedBitrate / 1e6, item.accessLog()!.events.count - 1))
                }
                if let a = item.asset as? AVURLAsset {
                    let v = a.variants.map { v -> String in
                        let sz = v.videoAttributes?.presentationSize ?? .zero
                        return String(format: "%.0fp %.1f Mbps", sz.height, (v.peakBitRate ?? v.averageBitRate ?? 0) / 1e6)
                    }
                    log("versions the provider offers: " + (v.isEmpty ? "only one" : v.joined(separator: ", ")))
                }
                log(String(format: "per source frame: avg %.1f ms, p95 %.1f ms", s.avg, s.p95))
                log(String(format: "frames shown: %.1f per second (%d in-between frames made)", Double(s.shown - shown0) / run, s.smoothed))
                log(String(format: "with Enhance: %.0f%% of one core (plain was %.0f%%)", (cpu() - cpu0) / run * 100, plainCPU * 100))
                log("crops: \(NSTemporaryDirectory())slate-enh-plain.png and slate-enh-sharp.png")
                if let w = win {
                    log("on-screen overlay visible: \(!e.view.isHidden)  steps \(e.steps)  new frames \(e.fresh)  window visible: \(w.occlusionState.contains(.visible))  link on window: \(e.view.window != nil)")
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", NSTemporaryDirectory() + "slate-enh-window.png"]
                    try? p.run(); p.waitUntilExit()
                    if args.contains("--full") {   // same view with Enhance off, a moment later
                        e.stop()
                        Thread.sleep(forTimeInterval: 0.05)
                        CATransaction.flush()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                        let q = Process(); q.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                        q.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", NSTemporaryDirectory() + "slate-enh-window-off.png"]
                        try? q.run(); q.waitUntilExit()
                    }
                }
                e.stop(); player.pause()
                finish()
            }
        }
    }

    /// Same crops from the centre: ordinary stretch, upscaler alone, upscaler + cleanup; plus 2× zooms of each.
    private static func savePair(_ src: CVPixelBuffer, _ srOnly: CVPixelBuffer, _ out: CVPixelBuffer) {
        let ctx = CIContext()
        let a = CIImage(cvPixelBuffer: src), m = CIImage(cvPixelBuffer: srOnly), b = CIImage(cvPixelBuffer: out)
        let k = b.extent.width / a.extent.width
        let plain = a.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
        let crop = CGRect(x: b.extent.midX - 320, y: b.extent.midY - 180, width: 640, height: 360)
        let zoom = CGRect(x: b.extent.midX - 160, y: b.extent.midY - 90, width: 320, height: 180)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        for (name, img) in [("plain", plain), ("sharp", m), ("clean", b)] {
            let url = URL(fileURLWithPath: NSTemporaryDirectory() + "slate-enh-\(name).png")
            try? ctx.writePNGRepresentation(of: img.cropped(to: crop), to: url, format: .RGBA8, colorSpace: cs)
            let z = img.cropped(to: zoom).transformed(by: CGAffineTransform(translationX: -zoom.minX, y: -zoom.minY))
                .samplingNearest().transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            try? ctx.writePNGRepresentation(of: z, to: URL(fileURLWithPath: NSTemporaryDirectory() + "slate-enh-\(name)-zoom.png"), format: .RGBA8, colorSpace: cs)
        }
    }
}
