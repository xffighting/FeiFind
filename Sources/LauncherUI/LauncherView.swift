import AppKit
import FinderCore

@MainActor private func label(_ text: String, _ size: CGFloat, weight: NSFont.Weight = .regular,
                              color: NSColor = .secondaryLabelColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    return field
}

final class LauncherView: NSView {
    static let boundsRect = NSRect(x: 0, y: 0, width: 720, height: 540)
    override var isFlipped: Bool { true }
    let search = NSTextField()
    let kind = NSPopUpButton()
    let folder = NSPopUpButton()
    let period = NSPopUpButton()
    let reset = NSButton(title: "重置筛选", target: nil, action: nil)
    let settings = NSButton()
    let more = NSButton(title: "更多操作", target: nil, action: nil)
    let heading = label("收藏与最近打开", 12, weight: .medium)
    let total = label("", 12)
    let table = ResultsTable()
    private let status = label("", 12)
    private let title = label("", 17, weight: .medium, color: .labelColor)
    private let detail = label("", 13)
    private let illustration = NSImageView()
    private let kinds: [Kind?] = [nil, .file, .folder, .app]
    var selectedKind: Kind? { kinds[kind.indexOfSelectedItem] }
    var selectedPeriod: Filters.Period { Filters.Period.allCases[period.indexOfSelectedItem] }

    init() {
        super.init(frame: Self.boundsRect)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        let background = NSVisualEffectView(frame: bounds)
        background.material = .popover
        background.state = .active
        background.blendingMode = .behindWindow
        addSubview(background)

        let glass = NSImageView()
        glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        glass.symbolConfiguration = .init(pointSize: 22, weight: .medium)
        glass.contentTintColor = .controlAccentColor
        place(glass, 22, 19, 28, 28)
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 23)
        search.placeholderString = "搜索文件、文件夹或应用"
        search.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.setAccessibilityLabel("飞寻搜索")
        place(search, 61, 17, 590, 34)
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "设置")
        settings.isBordered = false
        settings.imagePosition = .imageOnly
        settings.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        settings.toolTip = "设置搜索范围、查看访问问题"
        place(settings, 664, 16, 36, 34)
        line(at: 64)
        kind.addItems(withTitles: ["所有类型", "文件", "文件夹", "应用"])
        folder.addItems(withTitles: ["所有目录", "选取目录…"])
        period.addItems(withTitles: ["不限修改时间", "今天修改", "近 7 天修改", "近 30 天修改"])
        for button in [kind, folder, period] { button.bezelStyle = .rounded }
        kind.setAccessibilityLabel("类型")
        folder.setAccessibilityLabel("目录")
        period.setAccessibilityLabel("修改时间")
        place(kind, 18, 76, 116, 28)
        place(folder, 140, 76, 215, 28)
        place(period, 361, 76, 152, 28)
        reset.isBordered = false
        reset.contentTintColor = .controlAccentColor
        place(reset, 522, 76, 75, 28)
        place(heading, 22, 115, 330, 20)
        total.alignment = .right
        place(total, 380, 115, 318, 20)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        place(scroll, 8, 139, 704, 329)
        let column = NSTableColumn(identifier: .init("Entry"))
        column.width = scroll.contentSize.width
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.focusRingType = .none
        table.style = .plain
        table.rowHeight = 54
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setAccessibilityLabel("搜索结果")
        scroll.documentView = table
        table.sizeLastColumnToFit()
        illustration.image = NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: nil)
        illustration.symbolConfiguration = .init(pointSize: 38, weight: .light)
        illustration.contentTintColor = .secondaryLabelColor
        place(illustration, 324, 232, 72, 57)
        title.alignment = .center
        detail.alignment = .center
        place(title, 36, 306, 648, 26)
        place(detail, 36, 342, 648, 23)
        apply(Filters())
        showPrompt(nil)
        line(at: 469)
        place(status, 22, 479, 553, 19)
        place(label("↑↓ 选择    ↩ 打开    ⌘↩ 访达    ⌘Y 预览    ⌘C 复制    ⌥⌘C 路径    Esc 收起", 12), 22, 505, 585, 21)
        more.bezelStyle = .rounded
        more.toolTip = "右键项目也能收藏或共享，可拖出文件"
        place(more, 597, 487, 105, 33)
    }

    required init?(coder: NSCoder) { nil }

    private func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        view.frame = NSRect(x: x, y: y, width: width, height: height)
        addSubview(view)
    }

    private func line(at y: CGFloat) {
        let separator = NSBox()
        separator.boxType = .separator
        place(separator, 0, y, bounds.width, 1)
    }

    func setStatus(_ text: String) {
        status.stringValue = text
        status.toolTip = text
    }

    func showPrompt(_ text: String?, detail subtitle: String = "") {
        for view in [title, detail, illustration] { view.isHidden = text == nil }
        title.stringValue = text ?? ""
        detail.stringValue = subtitle
    }

    func apply(_ filters: Filters) {
        kind.selectItem(at: kinds.firstIndex(of: filters.kind) ?? 0)
        period.selectItem(at: Filters.Period.allCases.firstIndex(of: filters.period) ?? 0)
        if folder.numberOfItems > 2 { folder.removeItem(at: 2) }
        if let path = filters.folder {
            folder.menu?.addItem(withTitle: (path as NSString).abbreviatingWithTildeInPath, action: nil, keyEquivalent: "")
            folder.selectItem(at: 2)
        } else {
            folder.selectItem(at: 0)
        }
        folder.toolTip = filters.folder ?? "选取一个已收录的目录进行筛选"
        reset.isHidden = filters == Filters()
    }
}

/// Unlike the standard inactive table selection, this stays distinct while
/// the text field owns keyboard focus, including in a dark appearance.
final class ResultRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: 9, yRadius: 9).fill()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: 4, y: 14, width: 3, height: 26), xRadius: 1.5, yRadius: 1.5).fill()
    }
}

final class ResultCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ResultCell")
    private let name = label("", 15, weight: .medium, color: .labelColor)
    private let parent = label("", 12)
    private let date = label("", 12)
    private let symbol = NSImageView()
    private let star = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        for view in [name, parent, date, symbol, star] { addSubview(view) }
        date.alignment = .right
        parent.lineBreakMode = .byTruncatingMiddle
        symbol.symbolConfiguration = .init(pointSize: 23, weight: .regular)
        symbol.contentTintColor = .controlAccentColor
        star.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "已收藏")
        star.contentTintColor = .systemOrange
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        symbol.frame = NSRect(x: 12, y: 9, width: 35, height: 36)
        name.frame = NSRect(x: 58, y: 26, width: max(0, bounds.width - 238), height: 22)
        parent.frame = NSRect(x: 58, y: 6, width: max(0, bounds.width - 238), height: 18)
        star.frame = NSRect(x: bounds.width - 173, y: 18, width: 17, height: 18)
        date.frame = NSRect(x: bounds.width - 153, y: 17, width: 134, height: 20)
    }

    func configure(_ entry: Entry, favorite: Bool) {
        let icon: String
        switch entry.kind {
        case .file: icon = "doc.text"
        case .folder: icon = "folder.fill"
        case .app: icon = "app.dashed"
        }
        symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        name.stringValue = entry.name
        parent.stringValue = (entry.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        date.stringValue = entry.modified.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute().locale(Locale(identifier: "zh_CN")))
        star.isHidden = !favorite
        toolTip = entry.path
    }
}
