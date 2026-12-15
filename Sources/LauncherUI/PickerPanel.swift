import AppKit
import Carbon.HIToolbox
import FinderCore

extension PickerOutcome.Failure {
    func message(selection: Entry?) -> String {
        if self == .unconfirmed, selection != nil {
            return "未能确认原窗口已选中此文件。请核对文件，可手动拖入「打开」窗口或选中下方路径手动复制。按 Esc 返回原窗口。"
        }
        return "无法核验原文件或文件已不在搜索范围内。请重新搜索，或按 Esc 返回原窗口。"
    }
}

/// Keep the identity and origin of a choice across overlapping refreshes, never its row.
struct PickerInput {
    fileprivate struct Choice: Sendable {
        let entry: Entry
        let explicit: Bool
    }

    final class Request: Sendable {
        let query: Query
        let userEdit: Bool
        fileprivate let previous: Choice?
        fileprivate let ticket = PickerTicket()

        fileprivate init(_ text: String, userEdit: Bool, previous: Choice?) {
            query = Query(text: text, kind: .file)
            self.userEdit = userEdit
            self.previous = previous
        }

        // Check only this picker's shortlist off the main thread. One extra hit
        // distinguishes a complete result from a page that cannot prove uniqueness.
        func matches(in snapshot: Search, preferences: Preferences) -> (entries: [Entry], complete: Bool)? {
            guard ticket.active else { return nil }
            let limit = 150
            let hits = snapshot.results(query, preferences, limit: limit + 1, cancelled: { !self.ticket.active })
            var entries: [Entry] = []
            for hit in hits.prefix(limit) {
                guard ticket.active else { return nil }
                if FileScanner.validForPicker(hit, in: preferences.scope) { entries.append(hit) }
            }
            return ticket.active ? (entries, hits.count <= limit) : nil
        }
    }

    enum Action: Equatable { case pass, consume, select, dismiss, pick(Entry) }
    enum Drag: Equatable { case idle, invalid, file(Entry) }
    private(set) var entries: [Entry] = []
    private var choice: Choice?
    var selection: Entry? { choice?.entry }
    private(set) var picking = false
    private(set) var dragging = false
    var busy: Bool { picking || dragging }
    var row: Int? { selection.flatMap { entries.firstIndex(of: $0) } }
    private var request: Request?
    private var armed: UInt16?
    private var repeatingArrow: UInt16?
    private var heldReturns: Set<UInt16> = []
    var returnHeld: Bool { !heldReturns.isEmpty }
    private var firstClick: Entry?
    private var press: NSPoint?

    mutating func clearResults() {
        request?.ticket.cancel()
        request = nil
        choice = nil
        entries = []
        armed = nil
        repeatingArrow = nil
        firstClick = nil
        press = nil
        picking = false
        dragging = false
    }

    mutating func begin(_ text: String, userEdit: Bool) -> Request? {
        guard !busy else { return nil }
        let previous = choice ?? request?.previous
        clearResults() // invalidates the gesture, not the physical key state
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        request = Request(text, userEdit: userEdit, previous: userEdit ? nil : previous)
        return request
    }

    mutating func receive(_ results: [Entry], complete: Bool = true, for response: Request) -> Bool {
        guard response === request else { return false }
        request = nil
        entries = results
        let unique = complete && results.count == 1
        if response.userEdit, unique, let only = results.first {
            choice = Choice(entry: only, explicit: false)
        } else if let previous = response.previous, previous.explicit || unique,
                  results.contains(previous.entry) {
            choice = previous
        }
        return true
    }

    mutating func failed(_ reason: PickerOutcome.Failure) {
        picking = false
        if reason == .invalidOriginal, let selection {
            choice = nil
            entries.removeAll { $0 == selection }
        }
    }

    mutating func click(row: Int, double: Bool, at point: NSPoint? = nil) -> Action {
        let first = firstClick
        firstClick = nil
        press = nil
        armed = nil
        repeatingArrow = nil
        guard !busy, entries.indices.contains(row) else { return .consume }
        let entry = entries[row]
        if double {
            guard first == entry, !returnHeld else { return .consume }
            picking = true
            return .pick(entry)
        }
        firstClick = entry
        press = returnHeld ? nil : point
        choice = Choice(entry: entry, explicit: true)
        return .select
    }

    mutating func mouseUp() { press = nil }

    mutating func drag(to point: NSPoint, in scope: Scope,
                       validate: (Entry, Scope) -> Bool = FileScanner.validForPicker) -> Drag {
        guard !busy, !returnHeld, let origin = press, let entry = firstClick, entry == selection,
              hypot(point.x - origin.x, point.y - origin.y) >= 4 else { return .idle }
        // Consume this press even on failure; never retarget by the row under the pointer.
        press = nil
        firstClick = nil
        guard validate(entry, scope) else {
            failed(.invalidOriginal)
            return .invalid
        }
        dragging = true
        return .file(entry)
    }

    mutating func endDrag() { dragging = false }

    mutating func key(_ code: UInt16, up: Bool = false, flags: NSEvent.ModifierFlags = [],
                      repeating: Bool = false, marked: Bool = false) -> Action {
        let priorArrow = repeatingArrow
        repeatingArrow = nil // rearmed only by an accepted arrow in this generation
        let pressing = press != nil
        press = nil
        firstClick = nil
        let isReturn = Int(code) == kVK_Return || Int(code) == kVK_ANSI_KeypadEnter
        if isReturn {
            if up { heldReturns.remove(code) } else { heldReturns.insert(code) }
        }
        if marked { armed = nil; return .pass }
        if !up, Int(code) == kVK_Escape { armed = nil; return .dismiss }
        guard !busy else { return .consume }

        let modified = !flags.intersection([.command, .control, .option, .shift]).isEmpty
        if isReturn {
            // Keep focus through auto-repeat. Never return focus to the host on keyDown.
            if up {
                guard armed == code else { return .consume }
                armed = nil
                guard !returnHeld, !modified, !flags.contains(.function), let selection else { return .consume }
                picking = true
                return .pick(selection)
            }
            if !repeating {
                armed = !pressing && heldReturns.count == 1 && !modified && !flags.contains(.function) && selection != nil ? code : nil
            }
            return .consume
        }
        guard !up else { return .pass }
        armed = nil
        guard !modified, Int(code) == kVK_UpArrow || Int(code) == kVK_DownArrow else { return .pass }
        guard !entries.isEmpty, !repeating || priorArrow == code else { return .consume }
        repeatingArrow = code
        let down = Int(code) == kVK_DownArrow
        let next = (row ?? (down ? -1 : entries.count)) + (down ? 1 : -1)
        choice = Choice(entry: entries[min(entries.count - 1, max(0, next))], explicit: true)
        return .select
    }
}

private final class PickerWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    var handleKey: ((NSEvent, Bool) -> Bool)?
    var composing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp {
            if handleKey?(event, composing) == true { return }
            // A menu-bar app may have no Edit menu. Copy only the user's text selection.
            if event.type == .keyDown, !composing,
               event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               let editor = firstResponder as? NSTextView {
                switch Int(event.keyCode) {
                case kVK_ANSI_A: editor.selectAll(nil); return
                case kVK_ANSI_C: editor.copy(nil); return
                case kVK_ANSI_V where editor.isEditable: editor.pasteAsPlainText(nil); return
                default: break
                }
            }
        }
        super.sendEvent(event)
    }
}

private final class PickerTable: NSTableView {
    var click: ((Int, NSEvent) -> Void)?
    var drag: ((NSEvent) -> Void)?
    var releasePress: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        // Do not let native type selection or a delayed doubleAction select by row.
        let point = convert(event.locationInWindow, from: nil)
        click?(row(at: point), event)
    }

    override func mouseDragged(with event: NSEvent) { drag?(event) }
    override func mouseUp(with event: NSEvent) { releasePress?() }
}

@MainActor final class PickerPanel: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSDraggingSource {
    var onDismiss: (() -> Void)?
    var onPick: ((Entry) -> Void)?
    var isVisible: Bool { window.isVisible }

    private let window = PickerWindow(contentRect: NSRect(x: 0, y: 0, width: 690, height: 452),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let hostLabel = NSTextField(labelWithString: "")
    private let search = NSTextField()
    private let table = PickerTable()
    private let path = NSTextView(frame: .zero)
    private let status = NSTextField(wrappingLabelWithString: "")
    private let searchQueue = DispatchQueue(label: "FeiFind.picker.search", qos: .userInitiated)
    private var input = PickerInput()
    private var snapshot: Search?
    private var preferences = Preferences()
    private var refreshPending = false
    private var failure: PickerOutcome.Failure?
    private weak var dragSession: NSDraggingSession?

    override init() {
        super.init()
        window.delegate = self
        window.title = "飞寻 · 预选文件"
        window.isFloatingPanel = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.animationBehavior = .none
        window.handleKey = { [weak self] event, marked in
            guard let self, self.window.isKeyWindow else { return false }
            let action = self.input.key(event.keyCode, up: event.type == .keyUp, flags: event.modifierFlags,
                                        repeating: event.type == .keyDown && event.isARepeat, marked: marked)
            if self.snapshot == nil {
                if !self.input.returnHeld { self.window.orderOut(nil) }
                return true
            }
            self.handle(action)
            return action != .pass
        }
        table.click = { [weak self] row, event in
            guard let self else { return }
            let enabled = self.window.isKeyWindow && !self.window.composing
            self.handle(self.input.click(row: enabled ? row : -1, double: event.clickCount == 2,
                                         at: event.clickCount == 1 ? event.locationInWindow : nil))
        }
        table.releasePress = { [weak self] in self?.input.mouseUp() }
        table.drag = { [weak self] event in self?.drag(event) }
        buildView()
    }

    func show(host: String, snapshot: Search, preferences: Preferences) {
        show(host: host, snapshot: snapshot, preferences: preferences) { panel in
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func show(host: String, snapshot: Search, preferences: Preferences, orderFront: (NSPanel) -> Void) {
        hide()
        guard !input.returnHeld else { return }
        self.snapshot = snapshot
        self.preferences = preferences
        hostLabel.stringValue = "为「\(host)」预选文件 · 最后请在原窗口确认"
        search.isEnabled = true
        search.stringValue = ""
        render()
        orderFront(window)
        if !focusSearch() { dismiss() }
    }

    private func focusSearch() -> Bool {
        guard snapshot != nil, window.isKeyWindow, window.makeFirstResponder(search),
              window.isKeyWindow, let responder = window.firstResponder else { return false }
        return responder === search || responder === search.currentEditor()
    }

    func refresh(snapshot: Search, preferences: Preferences) {
        guard isVisible, self.snapshot != nil else { return }
        self.snapshot = snapshot
        self.preferences = preferences
        if input.busy { refreshPending = true; return }
        request(userEdit: false)
    }

    func failed(_ reason: PickerOutcome.Failure) {
        guard isVisible, snapshot != nil else { return }
        input.failed(reason)
        failure = reason
        search.isEnabled = true
        guard focusSearch() else { dismiss(); return }
        if refreshPending { request(userEdit: false) } else { render() }
    }

    func hide() {
        guard snapshot != nil else { return } // The bridge may hide again while waiting for keyUp.
        snapshot = nil  // invalidate before orderOut, which can synchronously resign key
        dragSession = nil
        input.clearResults()
        failure = nil
        refreshPending = false
        window.endEditing(for: nil)
        search.stringValue = ""
        hostLabel.stringValue = ""
        preferences = Preferences()
        render()
        // A second press during an asynchronous pick must not leak repeats either.
        if window.isKeyWindow && input.returnHeld {
            search.isEnabled = false
            status.stringValue = "请松开回车键以返回原窗口。"
        } else {
            input = PickerInput()
            window.orderOut(nil)
        }
    }

    private func dismiss() {
        guard snapshot != nil else { return }
        hide()
        onDismiss?()
    }

    func windowDidResignKey(_ notification: Notification) {
        if snapshot != nil { dismiss() }
        else if input.returnHeld { input = PickerInput(); window.orderOut(nil) }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard snapshot != nil, !input.busy else { return }
        failure = nil
        request(userEdit: true)
    }

    private func drag(_ event: NSEvent) {
        guard snapshot != nil, window.isKeyWindow, !window.composing else { input.mouseUp(); return }
        switch input.drag(to: event.locationInWindow, in: preferences.scope) {
        case .idle: return
        case .invalid:
            failure = .invalidOriginal
            render()
        case .file(let entry):
            let item = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
            let p = table.convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32),
                                  contents: NSImage(systemSymbolName: "doc.fill", accessibilityDescription: entry.name))
            search.isEnabled = false
            dragSession = table.beginDraggingSession(with: [item], event: event, source: self)
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication && input.dragging ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard session === dragSession else { return }
        dragSession = nil
        input.endDrag()
        // A drop is not evidence of preselection; never invoke onPick for it.
        guard operation.isEmpty else { dismiss(); return }
        search.isEnabled = true
        guard focusSearch() else { dismiss(); return }
        if refreshPending { request(userEdit: false) }
    }

    private func request(userEdit: Bool) {
        guard let snapshot else { return }
        refreshPending = false
        let pending = input.begin(search.stringValue, userEdit: userEdit)
        render()
        guard let pending else { return }
        if failure == nil { status.stringValue = "正在搜索…" }
        searchQueue.async { [weak self, preferences] in
            guard let matches = pending.matches(in: snapshot, preferences: preferences) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.input.receive(matches.entries, complete: matches.complete, for: pending) else { return }
                self.render()
            }
        }
    }

    private func handle(_ action: PickerInput.Action) {
        switch action {
        case .dismiss: dismiss()
        case .select:
            guard focusSearch() else { dismiss(); return }
            failure = nil
            renderSelection()
        case .pick(let entry):
            search.isEnabled = false
            failure = nil
            renderSelection()
            onPick?(entry)
        case .pass, .consume: break
        }
    }

    private func render() {
        table.reloadData()
        renderSelection()
    }

    private func renderSelection() {
        if let row = input.row {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
        let selectedPath = input.selection?.path ?? ""
        if path.string != selectedPath {
            path.string = selectedPath
            path.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        status.textColor = failure == nil ? .secondaryLabelColor : .systemOrange
        if let failure {
            status.stringValue = failure.message(selection: input.selection)
        } else if input.picking { status.stringValue = "正在预选…  Esc 取消" }
        else if input.selection != nil { status.stringValue = "回车或双击只预选文件，不打开也不发送。  Esc 收起" }
        else if !input.entries.isEmpty { status.stringValue = "请先用 ↑ ↓ 或鼠标选定一个文件。  Esc 收起" }
        else if search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status.stringValue = "输入文件名、拼音或路径片段。  Esc 收起"
        } else { status.stringValue = "暂无可选文件。请尝试更具体的文件名或路径。  Esc 收起" }
    }

    private func buildView() {
        guard let view = window.contentView else { return }
        hostLabel.frame = NSRect(x: 20, y: 412, width: 650, height: 22)
        hostLabel.font = .systemFont(ofSize: 14, weight: .medium)
        search.frame = NSRect(x: 20, y: 370, width: 650, height: 36)
        search.font = .systemFont(ofSize: 21)
        search.placeholderString = "搜索本地文件"
        search.delegate = self
        search.usesSingleLineMode = true

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 132, width: 666, height: 226))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.frame = scroll.contentView.bounds
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 54
        table.refusesFirstResponder = true
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(NSTableColumn(identifier: .init("File")))
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        table.sizeLastColumnToFit()

        let warning = NSTextField(labelWithString: "手动拖动：只拖到原「打开」面板，勿拖到聊天框等其他位置，以免直接发送。")
        warning.frame = NSRect(x: 20, y: 104, width: 650, height: 22)
        warning.font = .systemFont(ofSize: 13, weight: .medium)
        status.frame = NSRect(x: 20, y: 58, width: 650, height: 42)
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 0

        let pathScroll = NSScrollView(frame: NSRect(x: 20, y: 12, width: 650, height: 42))
        pathScroll.hasVerticalScroller = true
        pathScroll.drawsBackground = false
        path.frame = pathScroll.contentView.bounds
        path.drawsBackground = false
        path.isEditable = false
        path.isSelectable = true
        path.isRichText = false
        path.font = .systemFont(ofSize: 13)
        path.textColor = .labelColor
        path.isVerticallyResizable = true
        path.autoresizingMask = .width
        path.textContainer?.widthTracksTextView = true
        path.textContainer?.lineFragmentPadding = 0
        path.setAccessibilityLabel("完整文件路径")
        pathScroll.documentView = path
        for item in [hostLabel, search, scroll, warning, status, pathScroll] { view.addSubview(item) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { input.entries.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("ResultRow")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? ResultRow ?? ResultRow()
        view.identifier = id
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard input.entries.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: ResultCell.id, owner: nil) as? ResultCell ?? ResultCell()
        cell.configure(input.entries[row], favorite: false)
        return cell
    }
}
