import AppKit

extension NSColor {
    convenience init(argb: UInt32) {
        self.init(srgbRed: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                  blue: CGFloat(argb & 0xFF) / 255, alpha: CGFloat((argb >> 24) & 0xFF) / 255)
    }
}

/// Same colours as DeVig TV on the Onn (Home.java / Ui.java).
enum T {
    static let page = NSColor(argb: 0xFF0A0D13)
    static let card = NSColor(argb: 0xFF141A24)
    static let cardOn = NSColor(argb: 0xFF1E2532)
    static let seg = NSColor(argb: 0xFF2A3140)
    static let ink = NSColor(argb: 0xFFF2F4F8)
    static let dim = NSColor(argb: 0xFF9AA3B2)
    static let faint = NSColor(argb: 0xFF5A6377)
    static let green = NSColor(argb: 0xFF3DDC84)
    static let red = NSColor(argb: 0xFFFF5A36)
    static let redSoft = NSColor(argb: 0xFFFF8A6E)
    static let amber = NSColor(argb: 0xFFFFB547)
    static let live = NSColor(argb: 0xFFFF453A)
    static let accent = NSColor(argb: 0xFF0A84FF)
    static let bgTop = NSColor(argb: 0xFF161B26)
    static let bgBottom = NSColor(argb: 0xFF040506)
    static let glass = NSColor(argb: 0x17FFFFFF)
    static let glass2 = NSColor(argb: 0x2BFFFFFF)
    static let logoBox = NSColor(argb: 0xFF24262C)
    static let text = NSColor(argb: 0xFFF5F5F7)
    static let tdim = NSColor(argb: 0x99EBEBF5)
    static let tfaint = NSColor(argb: 0x5CEBEBF5)
    static let onFocus = NSColor(argb: 0xFF111114)

    static func f(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: s, weight: w) }
}

// MARK: drawing helpers (all views are flipped: y grows down)

func rr(_ r: NSRect, _ radius: CGFloat, _ c: NSColor) {
    c.setFill()
    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
}

func rrStroke(_ r: NSRect, _ radius: CGFloat, _ c: NSColor, _ w: CGFloat) {
    c.setStroke()
    let p = NSBezierPath(roundedRect: r.insetBy(dx: w / 2, dy: w / 2), xRadius: radius, yRadius: radius)
    p.lineWidth = w
    p.stroke()
}

func attrs(_ f: NSFont, _ c: NSColor, kern: CGFloat = 0, align: NSTextAlignment = .left) -> [NSAttributedString.Key: Any] {
    let p = NSMutableParagraphStyle()
    p.lineBreakMode = .byTruncatingTail
    p.alignment = align
    var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c, .paragraphStyle: p]
    if kern != 0 { a[.kern] = kern }
    return a
}

/// One line of text, vertically centred on `y` … actually top-aligned at r.minY, cut with … to r.width.
@discardableResult
func text(_ s: String, _ f: NSFont, _ c: NSColor, _ r: NSRect, kern: CGFloat = 0, align: NSTextAlignment = .left) -> CGFloat {
    let a = NSAttributedString(string: s, attributes: attrs(f, c, kern: kern, align: align))
    a.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    return min(a.size().width, r.width)
}

/// Several lines wrapped in r (cut at the bottom).
func para(_ s: String, _ f: NSFont, _ c: NSColor, _ r: NSRect) {
    let p = NSMutableParagraphStyle()
    p.lineBreakMode = .byWordWrapping
    p.lineSpacing = 2
    NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
        .draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
}

func textWidth(_ s: String, _ f: NSFont, kern: CGFloat = 0) -> CGFloat {
    NSAttributedString(string: s, attributes: attrs(f, .white, kern: kern)).size().width
}

/// Draws an image fitted (aspect) inside r.
func drawFit(_ img: NSImage, _ r: NSRect) {
    let s = img.size
    guard s.width > 0, s.height > 0 else { return }
    let k = min(r.width / s.width, r.height / s.height)
    let w = s.width * k, h = s.height * k
    img.draw(in: NSRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), from: .zero,
             operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
}

/// Channel logo on its dark rounded box (like the TV's LOGO_BOX).
func logoBox(_ c: Channel?, _ r: NSRect, radius: CGFloat = 12, bg: NSColor = T.logoBox) { channelMark(c, r, radius: radius, bg: bg) }

/// Channel logo, or a clean wordmark of the channel's short name when the playlist has none (or it won't load).
func channelMark(_ c: Channel?, _ r: NSRect, radius: CGFloat = 10, bg: NSColor = S.well) {
    rr(r, radius, bg)
    if let img = Images.get(c?.logo) { drawFit(img, r.insetBy(dx: r.width * 0.09, dy: r.height * 0.14)); return }
    guard let c else { return }
    let w = wordmark(c.name)
    var fs = r.height * 0.34
    while fs > 8 && textWidth(w, S.f(fs, .heavy)) > r.width * 0.82 { fs -= 1 }
    text(w, S.f(fs, .heavy), tint(w).blended(withFraction: 0.55, of: .white) ?? .white,
         NSRect(x: r.minX, y: r.midY - fs * 0.62, width: r.width, height: fs * 1.3), align: .center)
}

/// "MyNetworkTV 33 Miami (WBFS)" → "MyNetworkTV"; "Sky Sports Main Event" → "SKY SPORTS".
func wordmark(_ name: String) -> String {
    var n = name.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
    n = n.replacingOccurrences(of: #"^(?:US|UK|CA|USA)\s*[:|\-]\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
    let words = n.split(separator: " ").map(String.init).filter { Int($0) == nil && !["HD", "FHD", "4K", "UHD", "East", "West"].contains($0) }
    let first = words.first ?? n
    if first.count >= 5 || words.count == 1 { return first }
    return words.prefix(2).joined(separator: " ").uppercased()
}

func gradient(_ r: NSRect, _ top: NSColor, _ bottom: NSColor) {
    NSGradient(starting: top, ending: bottom)?.draw(in: r, angle: 90 + 180) // flipped: top → bottom
}

enum Fmt {
    static func clock(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm"; return f.string(from: d)
    }
    static func ampm(_ ms: Int64) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm a"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
    static func day(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"; return f.string(from: d) }
    static func range(_ a: Int64, _ b: Int64) -> String { ampm(a) + " – " + ampm(b) }
    static func left(_ stop: Int64, _ now: Int64) -> String {
        let m = max(0, Int((stop - now) / 60_000))
        return m >= 60 ? "\(m / 60) h \(m % 60) min left" : "\(m) min left"
    }
    static func startsIn(_ start: Int64, _ now: Int64) -> String {
        let m = Int((start - now) / 60_000)
        if m <= 0 { return "starting" }
        return m >= 60 ? "in \(m / 60) h \(m % 60) min" : "in \(m) min"
    }
}

func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

// MARK: Slate (Mac redesign): graphite + amber; red only means live.

enum S {
    static let bg = NSColor(argb: 0xFF090B10)
    static let side = NSColor(argb: 0xFF10141C)
    static let card = NSColor(argb: 0xFF151922)
    static let cardHi = NSColor(argb: 0xFF202633)
    static let well = NSColor(argb: 0xFF242A36)
    static let line = NSColor(argb: 0x14FFFFFF)
    static let ink = NSColor(argb: 0xFFF3F4F6)
    static let ink2 = NSColor(argb: 0xFFC9CDD4)
    static let dim = NSColor(argb: 0xFF9BA1AC)
    static let faint = NSColor(argb: 0xFF6B7280)
    static let amber = NSColor(argb: 0xFFFFB020)
    static let live = NSColor(argb: 0xFFFF453A)
    static let green = NSColor(argb: 0xFF30D158)
    static func f(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: s, weight: w) }
    /// Digits that don't jiggle when a score changes.
    static func num(_ s: CGFloat, _ w: NSFont.Weight = .bold) -> NSFont { .monospacedDigitSystemFont(ofSize: s, weight: w) }
    static let accent = NSColor(argb: 0xFF1675FF)
    static let sidebarW: CGFloat = 232
}

/// An SF Symbol drawn in one colour, centred in r.
func sym(_ name: String, _ size: CGFloat, _ c: NSColor, _ r: NSRect, weight: NSFont.Weight = .medium) {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [c]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
    drawFit(img, r)
}

/// A stable colour for a name (team or channel), for marks when there's no logo yet.
func tint(_ name: String) -> NSColor {
    var h: UInt32 = 2166136261
    for b in name.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
    return NSColor(hue: CGFloat(h % 360) / 360, saturation: 0.55, brightness: 0.55, alpha: 1)
}

/// The short form of a team name for marks: "Golden State Warriors" → "GSW", "Miami" → "MIA".
func initials(_ name: String) -> String {
    let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !["the", "of", "fc", "cf", "sc"].contains($0.lowercased()) }
    if words.count >= 2 { return String(words.prefix(3).compactMap(\.first)).uppercased() }
    return String((words.first ?? name).prefix(3)).uppercased()
}

/// National teams (cricket, rugby, soccer, tennis): the country's flag, drawn by the system emoji font, so no download.
enum Flags {
    private static let codes: [String: String] = [
        "afghanistan": "AF", "argentina": "AR", "australia": "AU", "austria": "AT", "bangladesh": "BD", "belgium": "BE", "brazil": "BR",
        "canada": "CA", "chile": "CL", "china": "CN", "colombia": "CO", "croatia": "HR", "czechia": "CZ", "czech republic": "CZ",
        "denmark": "DK", "ecuador": "EC", "egypt": "EG", "fiji": "FJ", "finland": "FI", "france": "FR", "georgia": "GE", "germany": "DE",
        "ghana": "GH", "greece": "GR", "hong kong": "HK", "hungary": "HU", "iceland": "IS", "india": "IN", "indonesia": "ID", "iran": "IR",
        "ireland": "IE", "israel": "IL", "italy": "IT", "jamaica": "JM", "japan": "JP", "kenya": "KE", "mexico": "MX", "morocco": "MA",
        "namibia": "NA", "nepal": "NP", "netherlands": "NL", "new zealand": "NZ", "nigeria": "NG", "norway": "NO", "oman": "OM",
        "pakistan": "PK", "paraguay": "PY", "peru": "PE", "poland": "PL", "portugal": "PT", "qatar": "QA", "romania": "RO", "russia": "RU",
        "samoa": "WS", "saudi arabia": "SA", "senegal": "SN", "serbia": "RS", "singapore": "SG", "south africa": "ZA", "south korea": "KR",
        "korea republic": "KR", "spain": "ES", "sri lanka": "LK", "sweden": "SE", "switzerland": "CH", "tonga": "TO", "tunisia": "TN",
        "turkey": "TR", "türkiye": "TR", "uae": "AE", "united arab emirates": "AE", "ukraine": "UA", "uruguay": "UY", "usa": "US",
        "united states": "US", "uruguay women": "UY", "venezuela": "VE", "west indies": "JM", "zimbabwe": "ZW", "ivory coast": "CI",
        "england": "gbeng", "scotland": "gbsct", "wales": "gbwls", "northern ireland": "GB", "great britain": "GB"]
    private static let suffix = Rx(#"\s+(?:women|men|w|u\d+|a|xi|xv|7s|sevens)$"#, ci: true)

    static func emoji(_ name: String) -> String? {
        let n = suffix.replace(name.trimmingCharacters(in: .whitespaces)).lowercased()
        guard let c = codes[n] else { return nil }
        if c.hasPrefix("gb") {   // England / Scotland / Wales: tag sequences
            return "\u{1F3F4}" + c.unicodeScalars.map { String(UnicodeScalar(0xE0000 + $0.value)!) }.joined() + "\u{E007F}"
        }
        return c.unicodeScalars.map { String(UnicodeScalar(0x1F1E6 - 65 + $0.value)!) }.joined()
    }
}

/// Team logo, a flag for a national team, or a monogram in the team's colour. Never blank.
func teamMark(_ logo: String?, _ name: String, _ r: NSRect) {
    if let img = Images.get(logo) { drawFit(img, r); return }
    if let f = Flags.emoji(name) {
        S.well.setFill(); NSBezierPath(ovalIn: r).fill()
        let fs = r.height * 0.56
        text(f, NSFont.systemFont(ofSize: fs), .white, NSRect(x: r.minX, y: r.midY - fs * 0.62, width: r.width, height: fs * 1.3), align: .center)
        return
    }
    tint(name).setFill(); NSBezierPath(ovalIn: r).fill()
    let fs = r.height * (initials(name).count > 2 ? 0.3 : 0.36)
    text(initials(name), S.f(fs, .heavy), .white, NSRect(x: r.minX, y: r.midY - fs * 0.62, width: r.width, height: fs * 1.3), align: .center)
}

/// Small rounded label, e.g. LIVE or 8:00 PM. Returns its width.
@discardableResult
func label(_ t: String, _ fg: NSColor, _ bg: NSColor, at p: NSPoint, size: CGFloat = 11) -> CGFloat {
    let f = S.f(size, .bold), w = textWidth(t, f, kern: 0.5) + 14, h = size + 9
    rr(NSRect(x: p.x, y: p.y, width: w, height: h), 5, bg)
    text(t, f, fg, NSRect(x: p.x, y: p.y + 4, width: w, height: size + 4), kern: 0.5, align: .center)
    return w
}

/// A view that only paints (overlays on top of video); clicks pass through.
final class Paint: NSView {
    var paint: ((NSRect) -> Void)?
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ d: NSRect) { paint?(bounds) }
}
