import AppKit

/// TV mode. Groups · channels with what's on · a side panel that plays the selected channel muted after a
/// short rest, and a slim multiview tray along the bottom. Mac-native points, same header as Tonight.
final class ChannelsView: Canvas, NSTextFieldDelegate {
    override var native: Bool { true }
    enum Zone { case groups, list, slots }
    private var zone = Zone.list
    private var group = 0, item = 0, slot = 0
    private var list: [Channel] = []
    private var groupScroll: CGFloat = 0, listScroll: CGFloat = 0
    private let search = NSTextField()
    private var query = ""
    private var keyboard = false          // focus ring only after an arrow key, like Tonight
    private var hoverRow: Int?

    private let preview = VideoView()
    private var previewFor: Channel?, restedAt = Date()

    // layout (points)
    private let pad: CGFloat = 32, headH: CGFloat = 78, groupW: CGFloat = 188, groupRowH: CGFloat = 32, rowH: CGFloat = 58
    private let trayH: CGFloat = 64
    private var W: CGFloat { bounds.width }
    private var H: CGFloat { bounds.height }
    /// Narrow windows fold the group column into a pop-up in the header, so the preview panel keeps its room.
    private var compact: Bool { W < 1060 }
    private var panelW: CGFloat { compact ? (W >= 760 ? 280 : 0) : min(360, W * 0.32) }
    private var listX: CGFloat { compact ? pad : pad + groupW + 20 }
    private var listW: CGFloat { W - listX - pad - (panelW > 0 ? panelW + 24 : 0) }
    private var bodyY: CGFloat { headH }
    private var bodyBottom: CGFloat { H - trayH - 12 }
    private var searchRect = NSRect.zero, watchRect = NSRect.zero, groupRect = NSRect.zero
    private var panelWatch = NSRect.zero, panelAdd = NSRect.zero

    static var groupNames: [(String, Int)] { [("All channels", Playlist.channels.count)] + Playlist.groups.map { ($0.name, $0.channels.count) } }
    var currentGroupChannels: [Channel] { group == 0 ? Playlist.channels : Playlist.groups[group - 1].channels }
    var currentGroupName: String { group == 0 ? "All channels" : Playlist.groups[group - 1].name }

    override init(frame: NSRect) {
        super.init(frame: frame)
        search.placeholderString = "Search channels"
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.textColor = S.ink
        search.font = S.f(13)
        search.delegate = self
        addSubview(search)
        preview.pl.cornerRadius = 10
        addSubview(preview)
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tickVideo() }
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.needsDisplay = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func dataChanged() { refilter(keep: true); needsDisplay = true }
    func focusSearch() { window?.makeFirstResponder(search) }
    override func shown() { refilter(keep: true); restedAt = Date(); needsDisplay = true }
    override func hidden() { preview.attach(nil); previewFor = nil; if Pool.pinned != nil { Pool.pinned = nil } }

    private func refilter(keep: Bool) {
        if group > Playlist.groups.count { group = 0 }
        let cur = item < list.count ? list[item] : nil
        list = Playlist.search(query, in: query.isEmpty ? currentGroupChannels : Playlist.channels)
        if keep, let cur, let i = list.firstIndex(of: cur) { item = i } else if !keep { item = 0; listScroll = 0 }
        item = min(item, max(0, list.count - 1))
        restedAt = Date()
    }

    private var selected: Channel? { (zone == .slots && slot < 4) ? root.slots[slot] : (item < list.count ? list[item] : nil) }

    override func layout() {
        super.layout()
        updateFrames()
    }
    private func updateFrames() {
        computeHeader()
        search.frame = NSRect(x: searchRect.minX + 30, y: searchRect.minY + 6, width: searchRect.width - 40, height: 18)
        let pr = previewRect
        preview.isHidden = pr == .zero
        preview.frame = pr
    }
    private var previewRect: NSRect {
        guard panelW > 0 else { return .zero }
        let x = W - pad - panelW
        return NSRect(x: x, y: bodyY, width: panelW, height: panelW * 9 / 16)
    }

    func controlTextDidChange(_ n: Notification) { query = search.stringValue; refilter(keep: false); needsDisplay = true }
    func controlTextDidBeginEditing(_ obj: Notification) { needsDisplay = true }
    func controlTextDidEndEditing(_ obj: Notification) { needsDisplay = true }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)):
            zone = .list; keyboard = true; window?.makeFirstResponder(self); needsDisplay = true; return true
        case #selector(NSResponder.cancelOperation(_:)):
            if !search.stringValue.isEmpty { search.stringValue = ""; query = ""; refilter(keep: false) }
            zone = .list; window?.makeFirstResponder(self); needsDisplay = true; return true
        default: return false
        }
    }

    // MARK: video

    /// The selected channel plays muted in the panel once you've rested on it for half a second.
    private func tickVideo() {
        guard !isHidden, panelW > 0, let c = selected else { preview.attach(nil); preview.update(); return }
        if previewFor != c { previewFor = c; preview.attach(nil); restedAt = Date() }
        if Date().timeIntervalSince(restedAt) > 0.5 {
            if !Pool.isWarm(c.url) && Pool.pinned != c.url { Pool.warmPinned(c.url) }
            preview.attach(Pool.peek(c.url))
        }
        preview.update()
        if preview.moving != lastMoving { lastMoving = preview.moving; setNeedsDisplay(previewRect.insetBy(dx: -2, dy: -2)) }
    }
    private var lastMoving = false

    // MARK: drawing

    private func computeHeader() {
        var right = W - pad
        let n = root?.slots.compactMap { $0 }.count ?? 0
        watchRect = .zero
        if n > 0 {
            let w = textWidth("Watch \(n)", S.f(13, .semibold)) + 44
            watchRect = NSRect(x: right - w, y: 30, width: w, height: 30)
            right = watchRect.minX - 10
        }
        let sw = min(300, max(170, right - pad - 300 - (compact ? 190 : 0)))
        searchRect = NSRect(x: right - sw, y: 30, width: sw, height: 30)
        groupRect = .zero
        if compact {
            let gw = min(200, textWidth(currentGroupName, S.f(13, .medium)) + 46)
            groupRect = NSRect(x: searchRect.minX - 10 - gw, y: 30, width: gw, height: 30)
        }
    }

    override func paint(_ W: CGFloat, _ H: CGFloat) {
        S.bg.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        computeHeader()
        if search.frame.minX != searchRect.minX + 30 { updateFrames() }

        // header
        let tw = text("Channels", S.f(26, .heavy), S.ink, NSRect(x: pad, y: 28, width: 300, height: 34), kern: -0.4)
        text(query.isEmpty ? (compact ? "\(list.count)" : "\(currentGroupName) · \(list.count)") : "\(list.count) match\(list.count == 1 ? "" : "es")",
             S.f(14, .medium), S.dim, NSRect(x: pad + tw + 12, y: 40, width: 300, height: 18))
        if watchRect != .zero {
            let n = root.slots.compactMap { $0 }.count
            rr(watchRect, 8, S.amber)
            sym("play.fill", 10, S.bg, NSRect(x: watchRect.minX + 12, y: watchRect.minY + 10, width: 10, height: 10))
            text("Watch \(n)", S.f(13, .semibold), S.bg, NSRect(x: watchRect.minX + 28, y: watchRect.minY + 7, width: watchRect.width - 34, height: 17))
        }
        let editing = window?.firstResponder === search.currentEditor()
        rr(searchRect, 8, S.well)
        if editing { rrStroke(searchRect.insetBy(dx: 0.5, dy: 0.5), 8, S.amber.withAlphaComponent(0.7), 1) }
        sym("magnifyingglass", 12, S.faint, NSRect(x: searchRect.minX + 10, y: searchRect.minY + 8, width: 14, height: 14))

        if compact {
            rr(groupRect, 8, S.well)
            text(currentGroupName, S.f(13, .medium), S.ink, NSRect(x: groupRect.minX + 12, y: groupRect.minY + 7, width: groupRect.width - 36, height: 17))
            sym("chevron.up.chevron.down", 10, S.dim, NSRect(x: groupRect.maxX - 22, y: groupRect.minY + 9, width: 12, height: 12))
        } else { groupsColumn() }
        channelList()
        if panelW > 0 { details(NSRect(x: W - pad - panelW, y: bodyY, width: panelW, height: bodyBottom - bodyY)) }
        tray()
    }

    private func groupsColumn() {
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: 0, y: bodyY, width: listX - 8, height: bodyBottom - bodyY).clip()
        for (i, (name, n)) in ChannelsView.groupNames.enumerated() {
            let y = bodyY + CGFloat(i) * groupRowH - groupScroll
            if y > bodyBottom || y + groupRowH < bodyY { continue }
            let r = NSRect(x: pad - 10, y: y, width: groupW + 10, height: groupRowH - 2)
            let sel = group == i && query.isEmpty
            if sel { rr(r, 7, S.amber.withAlphaComponent(0.14)) }
            if zone == .groups && group == i && keyboard { rrStroke(r.insetBy(dx: 0.75, dy: 0.75), 7, S.amber, 1.5) }
            text(name, S.f(13, sel ? .semibold : .regular), sel ? S.ink : S.ink2, NSRect(x: r.minX + 10, y: r.minY + 7, width: r.width - 56, height: 17))
            text("\(n)", S.num(11), S.faint, NSRect(x: r.maxX - 46, y: r.minY + 8, width: 36, height: 15), align: .right)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func channelList() {
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: listX - 8, y: bodyY, width: listW + 16, height: bodyBottom - bodyY).clip()
        if list.isEmpty {
            text(Playlist.channels.isEmpty ? "No channels yet" : "Nothing matches “\(query)”", S.f(15, .semibold), S.ink2,
                 NSRect(x: listX, y: bodyY + 24, width: listW, height: 20))
            text(Playlist.channels.isEmpty ? "Add your playlist link in Settings (⌘,)" : "Try a team, a network or a show",
                 S.f(13), S.dim, NSRect(x: listX, y: bodyY + 48, width: listW, height: 18))
        }
        let now = nowMs()
        let first = max(0, Int(listScroll / rowH)), last = min(list.count, first + Int((bodyBottom - bodyY) / rowH) + 2)
        if first < last { for i in first..<last {
            let c = list[i]
            let y = bodyY + CGFloat(i) * rowH - listScroll
            let r = NSRect(x: listX - 8, y: y, width: listW + 16, height: rowH - 4)
            let sel = item == i && zone != .slots
            if sel { rr(r, 9, S.cardHi) } else if hoverRow == i { rr(r, 9, S.card) }
            if sel && zone == .list && keyboard { rrStroke(r.insetBy(dx: 0.75, dy: 0.75), 9, S.amber, 1.5) }
            logoBox(c, NSRect(x: r.minX + 8, y: r.minY + 8, width: 70, height: r.height - 16), radius: 7, bg: S.well)
            let tx = r.minX + 92
            var nameW = r.width - 100
            if let slotN = root?.slots.firstIndex(where: { $0 == c }) {
                let b = NSRect(x: r.maxX - 30, y: r.minY + 9, width: 20, height: 20)
                rr(b, 5, S.amber.withAlphaComponent(0.18))
                text("\(slotN + 1)", S.num(11, .bold), S.amber, NSRect(x: b.minX, y: b.minY + 3, width: b.width, height: 14), align: .center)
                nameW -= 30
            }
            text(c.name, S.f(13, .semibold), S.ink, NSRect(x: tx, y: r.minY + 10, width: nameW, height: 17))
            if let s = Library.epg.nowNext(c)?.now {
                let left = Fmt.left(s.stop, now), lw = textWidth(left, S.f(11)) + 4
                text(s.title, S.f(12), S.dim, NSRect(x: tx, y: r.minY + 30, width: r.width - 110 - lw, height: 16))
                text(left, S.f(11), S.faint, NSRect(x: r.maxX - 10 - lw, y: r.minY + 31, width: lw, height: 15), align: .right)
                let p = CGFloat(now - s.start) / CGFloat(max(1, s.stop - s.start))
                let bar = NSRect(x: r.minX + 8, y: r.maxY - 6, width: 70, height: 2)
                rr(bar, 1, S.line); rr(NSRect(x: bar.minX, y: bar.minY, width: bar.width * min(1, max(0, p)), height: 2), 1, S.ink2)
            } else {
                text(c.group, S.f(12), S.faint, NSRect(x: tx, y: r.minY + 30, width: r.width - 110, height: 16))
            }
        } }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func details(_ b: NSRect) {
        panelWatch = .zero; panelAdd = .zero
        guard let c = selected else { return }
        let pr = previewRect
        // under the video: the logo until frames arrive
        if !preview.moving {
            rr(pr, 10, S.card)
            logoBox(c, NSRect(x: pr.midX - 70, y: pr.midY - 36, width: 140, height: 72), radius: 10, bg: S.well)
        }
        let x = b.minX, w = b.width
        var y = pr.maxY + 16
        text(c.name, S.f(17, .bold), S.ink, NSRect(x: x, y: y, width: w, height: 22)); y += 24
        text(c.group, S.f(12), S.dim, NSRect(x: x, y: y, width: w, height: 16)); y += 28
        let now = nowMs()
        if let nn = Library.epg.nowNext(c) {
            if let s = nn.now {
                let lw = label("LIVE", .white, S.live, at: NSPoint(x: x, y: y), size: 10)
                text(Fmt.range(s.start, s.stop) + "  ·  " + Fmt.left(s.stop, now), S.f(12), S.dim, NSRect(x: x + lw + 8, y: y + 3, width: w - lw - 8, height: 16))
                y += 28
                text(s.title, S.f(14, .semibold), S.ink, NSRect(x: x, y: y, width: w, height: 18)); y += 26
                let p = CGFloat(now - s.start) / CGFloat(max(1, s.stop - s.start))
                rr(NSRect(x: x, y: y, width: w, height: 3), 1.5, S.line)
                rr(NSRect(x: x, y: y, width: w * min(1, max(0, p)), height: 3), 1.5, S.amber)
                y += 14
                if let d = s.desc, y < b.maxY - 120 { para(d, S.f(12), S.dim, NSRect(x: x, y: y, width: w, height: 48)); y += 56 }
            }
            if let n = nn.next, y < b.maxY - 90 {
                text("UP NEXT · " + Fmt.ampm(n.start), S.f(10, .bold), S.faint, NSRect(x: x, y: y, width: w, height: 14), kern: 0.8)
                text(n.title, S.f(12, .medium), S.ink2, NSRect(x: x, y: y + 17, width: w, height: 16))
            }
        } else {
            text(Library.epg.isEmpty ? (Library.status.isEmpty ? "No guide yet" : Library.status) : "No guide info for this channel",
                 S.f(12), S.dim, NSRect(x: x, y: y, width: w, height: 16))
        }
        // actions pinned to the panel's bottom
        let by = b.maxY - 34, half = (w - 8) / 2
        panelWatch = NSRect(x: x, y: by, width: half, height: 30)
        rr(panelWatch, 8, S.ink)
        sym("play.fill", 10, S.bg, NSRect(x: panelWatch.midX - 26, y: by + 10, width: 10, height: 10))
        text("Watch", S.f(13, .semibold), S.bg, NSRect(x: panelWatch.midX - 12, y: by + 7, width: 50, height: 17))
        let inSlot = root.slots.contains { $0 == c }
        panelAdd = NSRect(x: x + half + 8, y: by, width: half, height: 30)
        rr(panelAdd, 8, S.well)
        text(inSlot ? "In multiview ✓" : "Add to multiview", S.f(12, .medium), S.ink2, NSRect(x: panelAdd.minX, y: by + 8, width: half, height: 16), align: .center)
    }

    // MARK: multiview tray

    private func slotRect(_ i: Int) -> NSRect {
        let y = H - trayH + 4, h: CGFloat = 44
        let watchW: CGFloat = 116, lead: CGFloat = 92, g: CGFloat = 8
        if i == 4 { return NSRect(x: W - pad - watchW, y: y, width: watchW, height: h) }
        let w = min(230, (W - pad * 2 - lead - watchW - 5 * g) / 4)
        return NSRect(x: pad + lead + CGFloat(i) * (w + g), y: y, width: w, height: h)
    }

    private func tray() {
        S.line.setFill(); NSRect(x: 0, y: H - trayH - 8, width: W, height: 1).fill()
        text("MULTIVIEW", S.f(10, .bold), S.faint, NSRect(x: pad, y: H - trayH + 19, width: 90, height: 14), kern: 1)
        for i in 0..<4 {
            let r = slotRect(i), c = root.slots[i]
            let f = zone == .slots && slot == i
            if let c {
                rr(r, 8, f ? S.cardHi : S.card)
                logoBox(c, NSRect(x: r.minX + 5, y: r.minY + 5, width: 52, height: r.height - 10), radius: 5, bg: S.well)
                text(c.name, S.f(12, .medium), S.ink, NSRect(x: r.minX + 65, y: r.minY + 7, width: r.width - 88, height: 16))
                text(Library.scoreLine(on: c) ?? Library.epg.nowTitle(c) ?? "", S.num(11), S.dim, NSRect(x: r.minX + 65, y: r.minY + 24, width: r.width - 74, height: 14))
            } else {
                let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
                p.lineWidth = 1; p.setLineDash([4, 3], count: 2, phase: 0)
                (f ? S.amber : S.line.withAlphaComponent(0.9)).setStroke(); p.stroke()
                text("Empty", S.f(12), S.faint, NSRect(x: r.minX + 14, y: r.minY + 14, width: r.width - 40, height: 16))
            }
            text("\(i + 1)", S.num(10, .bold), S.faint, NSRect(x: r.maxX - 18, y: r.minY + 5, width: 12, height: 13), align: .right)
            if f && keyboard { rrStroke(r.insetBy(dx: 0.75, dy: 0.75), 8, S.amber, 1.5) }
        }
        let r = slotRect(4), n = root.slots.compactMap { $0 }.count
        rr(r, 9, n > 0 ? S.amber : S.well)
        let fg = n > 0 ? S.bg : S.faint
        sym("play.fill", 11, fg, NSRect(x: r.minX + 22, y: r.midY - 6, width: 12, height: 12))
        text(n > 0 ? "Watch \(n)" : "Watch", S.f(13, .semibold), fg, NSRect(x: r.minX + 40, y: r.midY - 9, width: r.width - 44, height: 17))
        if zone == .slots && slot == 4 && keyboard { rrStroke(r.insetBy(dx: -2, dy: -2), 11, S.amber, 1.5) }
    }

    // MARK: input

    private func keepVisible() {
        let visH = bodyBottom - bodyY
        let y = CGFloat(item) * rowH
        if y < listScroll { listScroll = y }
        if y + rowH > listScroll + visH { listScroll = y + rowH - visH }
        let gy = CGFloat(group) * groupRowH
        if gy < groupScroll { groupScroll = gy }
        if gy + groupRowH > groupScroll + visH { groupScroll = gy + groupRowH - visH }
    }

    private func pickGroup(_ i: Int) {
        group = i
        if !query.isEmpty { query = ""; search.stringValue = "" }
        refilter(keep: false)
        root.guideGroup = group
    }

    override func keyDown(with e: NSEvent) {
        let ch = e.charactersIgnoringModifiers ?? ""
        let arrow = [123, 124, 125, 126].contains(Int(e.keyCode))
        if arrow && !keyboard { keyboard = true; needsDisplay = true; return }   // first press shows where you are
        switch e.keyCode {
        case 126: // up
            switch zone {
            case .groups: if group > 0 { pickGroup(group - 1) }
            case .list: if item > 0 { item -= 1 } else { focusSearch() }
            case .slots: zone = .list
            }
        case 125: // down
            switch zone {
            case .groups: if group < ChannelsView.groupNames.count - 1 { pickGroup(group + 1) }
            case .list: if item < list.count - 1 { item += 1 } else { zone = .slots; slot = 4 }
            case .slots: break
            }
        case 123: // left
            switch zone {
            case .list: if compact { groupMenu() } else { zone = .groups }
            case .slots: slot = max(0, slot - 1)
            case .groups: break
            }
        case 124:
            switch zone {
            case .groups: zone = .list
            case .slots: slot = min(4, slot + 1)
            case .list: zone = .slots; slot = 4
            }
        case 36, 76: activate()
        case 49: if zone == .list, item < list.count { root.watchAlone(list[item], zap: list) }
        case 53: if !query.isEmpty { search.stringValue = ""; query = ""; refilter(keep: false) } else { root.back() }
        case 51, 117: if zone == .slots, slot < 4 { root.setSlot(slot, nil) }
        case 48: zone = zone == .groups ? .list : zone == .list ? .slots : .groups; keyboard = true
        default:
            if ch.lowercased() == "m", zone == .list, item < list.count { root.channelOptions(list[item], zap: list); return }
            if let c = ch.first, c.isLetter || c.isNumber, !e.modifierFlags.contains(.command) {
                window?.makeFirstResponder(search)
                search.stringValue = ch
                search.currentEditor()?.moveToEndOfDocument(nil)
                query = ch; refilter(keep: false)
            } else { super.keyDown(with: e) }
        }
        restedAt = Date()
        keepVisible()
        needsDisplay = true
    }

    private func activate() {
        switch zone {
        case .groups: zone = .list
        case .list: if item < list.count { root.addToSlot(list[item]) }
        case .slots: if slot == 4 { root.watchSlots() } else if root.slots[slot] != nil { root.setSlot(slot, nil) } else { zone = .list }
        }
        needsDisplay = true
    }

    private func groupMenu() {
        let m = NSMenu()
        for (i, (name, n)) in ChannelsView.groupNames.enumerated() {
            let it = NSMenuItem(title: "\(name)  (\(n))", action: #selector(MenuAction.go), keyEquivalent: "")
            it.state = i == group && query.isEmpty ? .on : .off
            let a = MenuAction { [weak self] in self?.pickGroup(i); self?.zone = .list; self?.needsDisplay = true }
            it.target = a; it.representedObject = a
            m.addItem(it)
        }
        m.popUp(positioning: nil, at: NSPoint(x: groupRect.minX, y: groupRect.maxY + 4), in: self)
    }

    private func listIndex(_ p: NSPoint) -> Int? {
        guard p.x >= listX - 8 && p.x <= listX + listW + 8 && p.y >= bodyY && p.y < bodyBottom else { return nil }
        let i = Int((p.y - bodyY + listScroll) / rowH)
        return i < list.count ? i : nil
    }

    override func click(_ p: NSPoint, count: Int) {
        keyboard = false
        if groupRect.contains(p) { groupMenu(); return }
        if p.y < headH && !searchRect.contains(p) && !watchRect.contains(p) { window?.performDrag(with: NSApp.currentEvent!); return }
        if watchRect.contains(p) || slotRect(4).contains(p) { root.watchSlots(); return }
        if searchRect.contains(p) { focusSearch(); return }
        if panelWatch.contains(p), let c = selected { root.watchAlone(c, zap: list); return }
        if panelAdd.contains(p), let c = selected {
            if let i = root.slots.firstIndex(where: { $0 == c }) { root.setSlot(i, nil) } else { root.addToSlot(c) }
            needsDisplay = true; return
        }
        if previewRect.contains(p), count >= 2, let c = selected { root.watchAlone(c, zap: list); return }
        for i in 0..<4 where slotRect(i).contains(p) {
            zone = .slots; slot = i; needsDisplay = true
            if count >= 2 { activate() }
            return
        }
        if !compact && p.x >= pad - 10 && p.x <= pad + groupW && p.y >= bodyY && p.y < bodyBottom {
            let i = Int((p.y - bodyY + groupScroll) / groupRowH)
            if i < ChannelsView.groupNames.count { zone = .groups; pickGroup(i); needsDisplay = true }
            return
        }
        if let i = listIndex(p) {
            zone = .list; item = i; restedAt = Date(); needsDisplay = true
            if count >= 2 { root.watchAlone(list[i], zap: list) }
        }
    }

    override func rightClick(_ p: NSPoint) {
        if let i = listIndex(p) { zone = .list; item = i; needsDisplay = true; root.channelOptions(list[i], zap: list) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        let h = listIndex(pt(e))
        if h != hoverRow { hoverRow = h; needsDisplay = true }
    }
    override func mouseExited(with e: NSEvent) { if hoverRow != nil { hoverRow = nil; needsDisplay = true } }

    override func scrollWheel(with e: NSEvent) {
        let p = pt(e), d = -e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12)
        let visH = bodyBottom - bodyY
        if !compact && p.x < listX - 8 {
            groupScroll = min(max(0, CGFloat(ChannelsView.groupNames.count) * groupRowH - visH), max(0, groupScroll + d))
        } else {
            listScroll = min(max(0, CGFloat(list.count) * rowH - visH), max(0, listScroll + d))
            hoverRow = listIndex(p)
        }
        needsDisplay = true
    }
}
