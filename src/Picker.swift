import AppKit

/// Channel picker panel: type to search, ↓/↑ to move, Return to play, Esc to close.
final class Picker: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onPick: ((Channel) -> Void)?
    var onClose: (() -> Void)?
    private let title = NSTextField(labelWithString: "")
    private let field = NSSearchField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private var rows: [Channel] = []

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.94).cgColor
        layer?.cornerRadius = 14
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = .white
        field.placeholderString = "Search channels (e.g. espn, nba, fox)"
        field.font = .systemFont(ofSize: 17)
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(searchChanged)
        let col = NSTableColumn(identifier: .init("c"))
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 34
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.doubleAction = #selector(pickSelected)
        table.target = self
        table.style = .plain
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        for v in [title, field, scroll] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 18, y: 16, width: bounds.width - 36, height: 26)
        field.frame = NSRect(x: 16, y: 50, width: bounds.width - 32, height: 30)
        scroll.frame = NSRect(x: 8, y: 90, width: bounds.width - 16, height: bounds.height - 100)
        table.tableColumns.first?.width = scroll.frame.width - 20
    }

    func open(title t: String) {
        title.stringValue = t
        isHidden = false
        if Playlist.channels.isEmpty {
            title.stringValue = "No channels yet · Channels ▸ Set Playlist Link…"
        }
        field.stringValue = ""
        searchChanged()
        window?.makeFirstResponder(field)
    }

    func close() {
        isHidden = true
        onClose?()
    }

    @objc private func searchChanged() {
        rows = Playlist.search(field.stringValue)
        table.reloadData()
        if !rows.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false); table.scrollRowToVisible(0) }
    }

    @objc private func pickSelected() {
        let r = table.selectedRow
        guard r >= 0, r < rows.count else { return }
        isHidden = true
        onPick?(rows[r])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): step(1); return true
        case #selector(NSResponder.moveUp(_:)): step(-1); return true
        case #selector(NSResponder.insertNewline(_:)): pickSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        default: return false
        }
    }

    private func step(_ d: Int) {
        guard !rows.isEmpty else { return }
        let r = max(0, min(rows.count - 1, table.selectedRow + d))
        table.selectRowIndexes([r], byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField) ?? {
            let f = NSTextField(labelWithString: "")
            f.identifier = id
            f.lineBreakMode = .byTruncatingTail
            return f
        }()
        let c = rows[row]
        let s = NSMutableAttributedString(string: c.name, attributes: [
            .font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: NSColor.white])
        if !c.group.isEmpty {
            s.append(NSAttributedString(string: "   " + c.group, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 1, alpha: 0.45)]))
        }
        cell.attributedStringValue = s
        return cell
    }
}
