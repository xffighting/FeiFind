import AppKit
import FinderCore
import QuickLookUI

@MainActor
public final class Launcher: NSObject, NSTextFieldDelegate, NSTableViewDelegate, NSTableViewDataSource {
    public var onQuery: ((Query) -> Void)?
    public var onValidate: ((Entry) -> Bool)? { didSet { actions.validate = onValidate } }
    public var onFavorite: ((Entry) -> Void)? { didSet { actions.favorite = onFavorite } }
    public var onOpen: ((Entry) -> Void)? { didSet { actions.didOpen = onOpen } }
    public var onSettings: (() -> Void)?

    private let actions = FileActions()
    private let panel = SearchPanel()
    private let ui = LauncherView()
    private var entries: [Entry] = []
    private var favorites: Set<String> = []
    private var filters = Filters()
    private var previewPanel: NSPanel?
    private var picker: NSSharingServicePicker?
    private var status = ""
    private var query = Query()
    private var awaitingFirstResult = true

    public override init() {
        super.init()
        panel.contentView = ui
        panel.initialFirstResponder = ui.search
        panel.handle = { [weak self] in self?.handle($0) }
        ui.search.delegate = self
        ui.table.delegate = self
        ui.table.dataSource = self
        ui.table.target = self
        ui.table.action = #selector(click)
        ui.table.doubleAction = #selector(doubleClick)
        ui.table.contextMenu = { [weak self] row in self?.menu(for: row) }
        ui.kind.target = self
        ui.kind.action = #selector(changeFilters)
        ui.period.target = self
        ui.period.action = #selector(changeFilters)
        ui.folder.target = self
        ui.folder.action = #selector(chooseFolder)
        ui.reset.target = self
        ui.reset.action = #selector(resetFilters)
        ui.settings.target = self
        ui.settings.action = #selector(settings)
        ui.more.target = self
        ui.more.action = #selector(more)
        actions.preview = { [weak self] in self?.preview($0) }
        actions.share = { [weak self] in self?.share($0) }
    }

    public var isVisible: Bool { panel.isVisible }
    public var isReady: Bool {
        panel.isVisible && panel.isKeyWindow && ui.search.currentEditor() != nil
    }

    public func show() {
        previewPanel?.close()
        filters = Filters()
        ui.apply(filters)
        submit("")
        panel.position()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(ui.search)
    }

    public func hide() {
        previewPanel?.close()
        previewPanel = nil
        panel.orderOut(nil)
    }

    public func setStatus(_ text: String) {
        status = text
        ui.setStatus(text)
    }

    public func submit(_ text: String) {
        ui.search.stringValue = text
        request()
    }

    public func controlTextDidChange(_ obj: Notification) { request() }

    private func request(selectFirstResult: Bool = true) {
        awaitingFirstResult = selectFirstResult
        query = filters.query(text: ui.search.stringValue)
        entries.removeAll()
        ui.table.reloadData()
        clearSelection()
        ui.setStatus(status)
        ui.showPrompt(nil)
        ui.heading.stringValue = "正在搜索…"
        onQuery?(query)
    }

    public func display(_ entries: [Entry], favorites: Set<String>, total: Int) {
        let old = selection
        self.entries = entries
        self.favorites = favorites
        ui.table.reloadData()
        let home = query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && filters == Filters()
        ui.heading.stringValue = home ? "收藏与最近打开" : "搜索结果 · \(entries.count)"
        ui.total.stringValue = "已收录 \(total.formatted()) 项"
        if entries.isEmpty {
            clearSelection()
            ui.showPrompt(home ? "输入文件名、拼音或首字母" : "没有找到匹配的项目",
                          detail: home ? "试试「客户 报价 xlsx」。收藏和最近打开的项目会出现在这里。" : "试试更短的关键词、重置筛选，或在设置中检查搜索范围。")
            return
        }

        ui.showPrompt(nil)
        // Only the first nonempty response to a user query may choose a new target.
        if awaitingFirstResult {
            awaitingFirstResult = false
            select(0)
        } else if let old, let index = entries.firstIndex(where: {
            $0.path == old.path && $0.device == old.device && $0.inode == old.inode && $0.kind == old.kind
        }) {
            select(index)
        } else {
            clearSelection()
        }
    }

    private func clearSelection() {
        ui.table.deselectAll(nil)
        // reloadData can drop an out-of-range row without a selection notification.
        ui.more.isEnabled = false
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        ui.more.isEnabled = selection != nil
    }

    private func select(_ row: Int) {
        guard entries.indices.contains(row) else { return }
        ui.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        ui.table.scrollRowToVisible(row)
    }

    var selection: Entry? {
        let row = ui.table.selectedRow
        return entries.indices.contains(row) ? entries[row] : nil
    }

    func handle(_ shortcut: Shortcut) {
        switch shortcut {
        case .dismiss: hide()
        case .move(let delta): select(min(entries.count - 1, max(0, ui.table.selectedRow + delta)))
        case .file(let action): if let selection { perform(action, on: selection) }
        }
    }

    @objc private func click() { panel.makeFirstResponder(ui.search) }
    @objc private func doubleClick() {
        let row = ui.table.clickedRow
        if entries.indices.contains(row) { perform(.open, on: entries[row]) }
    }

    @objc private func settings() {
        hide()
        onSettings?()
    }

    @objc private func changeFilters() {
        filters.kind = ui.selectedKind
        filters.period = ui.selectedPeriod
        refreshFilters()
    }

    @objc private func resetFilters() {
        filters = Filters()
        refreshFilters()
    }

    @objc private func chooseFolder() {
        if ui.folder.indexOfSelectedItem == 0 {
            filters.folder = nil
            refreshFilters()
            return
        }
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.canCreateDirectories = false
        dialog.prompt = "限定目录"
        dialog.message = "仅筛选已收录的项目。要添加搜索范围，请打开飞寻设置。"
        if let folder = filters.folder { dialog.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        dialog.beginSheetModal(for: panel) { [weak self] result in
            guard let self else { return }
            if result == .OK { self.filters.folder = dialog.url?.path }
            self.refreshFilters()
        }
    }

    private func refreshFilters() {
        ui.apply(filters)
        request()
        panel.makeFirstResponder(ui.search)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("ResultRow")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? ResultRow ?? ResultRow()
        view.identifier = id
        return view
    }

    public func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: ResultCell.id, owner: nil) as? ResultCell ?? ResultCell()
        let entry = entries[row]
        cell.configure(entry, favorite: favorites.contains(entry.path))
        return cell
    }

    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard entries.indices.contains(row) else { return nil }
        return perform(.drag, on: entries[row]) as NSURL?
    }

    @discardableResult
    private func perform(_ action: FileAction, on entry: Entry) -> URL? {
        switch actions.perform(action, on: entry) {
        case .dismiss: hide()
        case .handled: break
        case .drag(let url): return url
        case .copied: ui.setStatus(action == .copyPath ? "已复制完整路径" : "已复制文件，可直接粘贴")
        case .failed: ui.setStatus("操作失败，请检查项目和访问权限。")
        case .stale:
            request(selectFirstResult: false)
            ui.setStatus("项目已变动或不可访问，请重新扫描。")
        }
        return nil
    }

    @objc private func more() {
        menu(for: ui.table.selectedRow)?.popUp(positioning: nil, at: NSPoint(x: 0, y: ui.more.bounds.height), in: ui.more)
    }

    private func menu(for row: Int) -> NSMenu? {
        guard entries.indices.contains(row) else { return nil }
        select(row)
        let entry = entries[row]
        let menu = NSMenu()
        func add(_ title: String, _ icon: String, _ action: FileAction) {
            let item = menu.addItem(withTitle: title, action: #selector(menuAction), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            item.representedObject = (entry, action)
        }
        add("打开", "arrow.up.forward.app", .open)
        add("在访达中显示", "folder", .reveal)
        add("快速查看", "eye", .preview)
        menu.addItem(.separator())
        add("复制项目", "doc.on.doc", .copyFile)
        add("复制完整路径", "link", .copyPath)
        let starred = favorites.contains(entry.path)
        add(starred ? "取消收藏" : "加入收藏", starred ? "star.slash" : "star", .favorite)
        add("共享…", "square.and.arrow.up", .share)
        return menu
    }

    @objc private func menuAction(_ item: NSMenuItem) {
        guard let (entry, action) = item.representedObject as? (Entry, FileAction) else { return }
        perform(action, on: entry)
    }

    private func share(_ url: URL) {
        picker = NSSharingServicePicker(items: [url])
        picker?.show(relativeTo: ui.more.bounds, of: ui.more, preferredEdge: .maxY)
    }

    private func preview(_ url: URL) {
        previewPanel?.close()
        let frame = NSRect(x: 0, y: 0, width: 660, height: 470)
        let window = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = url.lastPathComponent
        window.level = .floating
        guard let view = QLPreviewView(frame: frame, style: .normal) else {
            ui.setStatus("暂时无法快速查看。")
            return
        }
        window.contentView = view
        view.previewItem = url as NSURL
        window.center()
        window.makeKeyAndOrderFront(nil)
        previewPanel = window
    }
}
