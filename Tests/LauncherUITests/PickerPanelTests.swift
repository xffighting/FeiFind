import AppKit
import FinderCore
import Testing
@testable import LauncherUI

private extension PickerInput {
    mutating func start(_ text: String = "报价", edit: Bool = false) throws -> Request {
        let request = begin(text, userEdit: edit)
        return try #require(request)
    }
}

struct PickerPanelTests {
    private let a = Entry(path: "/fixture/A/报价.xlsx", device: 1, inode: 10)
    private let b = Entry(path: "/fixture/B/报价.xlsx", device: 1, inode: 20)

    private func showing(_ entries: [Entry]) throws -> PickerInput {
        var input = PickerInput()
        let request = try input.start(edit: true)
        let received = input.receive(entries, for: request)
        #expect(received)
        return input
    }

    @Test func emptyInputNeverListsFilesAndInvalidatesPriorRequests() throws {
        var input = try showing([a])
        let old = try input.start(" 报价 ", edit: true)
        #expect(old.query == Query(text: " 报价 ", kind: .file))
        #expect(input.begin(" \t\n", userEdit: true) == nil)
        let accepted = input.receive([a], for: old)
        #expect(!accepted)
        #expect(input.entries.isEmpty)
        #expect(input.selection == nil)
    }

    @Test func staleResponsesAndReturnDuringSearchCannotChooseAnEntry() throws {
        var input = try showing([a])
        let old = try input.start(edit: true)
        let current = try input.start(edit: true)
        #expect(input.entries.isEmpty)
        #expect(input.key(36) == .consume)
        let stale = input.receive([a], for: old)
        let valid = input.receive([b], for: current)
        let duplicate = input.receive([a], for: current)
        #expect(!stale && valid && !duplicate)
        #expect(input.selection == b)
        #expect(input.key(36, up: true) == .consume)
    }

    @Test func onlyUserEditWithOneMatchCanAutoSelect() throws {
        for entries in [[a, b], []] {
            var input = try showing(entries)
            #expect(input.selection == nil)
            #expect(input.key(36) == .consume)
            #expect(input.key(36, up: true) == .consume)
            let refresh = try input.start()
            let received = input.receive([a], for: refresh)
            #expect(received)
            #expect(input.selection == nil)
            let edit = try input.start("A 报价", edit: true)
            let updated = input.receive([a], for: edit)
            #expect(updated)
            #expect(input.selection == a)
        }
    }

    @Test(arguments: [false, true])
    func automaticChoiceCannotSurviveNewAmbiguity(overlapping: Bool) throws {
        var input = try showing([a])
        #expect(input.selection == a)
        if overlapping {
            let unchanged = try input.start()
            let accepted = input.receive([a], for: unchanged)
            #expect(accepted && input.selection == a)
            _ = try input.start()
        }
        let refresh = try input.start()
        let received = input.receive([b, a], for: refresh)
        #expect(received)
        #expect(input.selection == nil)
        #expect(input.key(36) == .consume)
        #expect(input.key(36, up: true) == .consume)
        #expect(!input.picking)
    }

    @Test(arguments: [false, true])
    func choosingTheOnlyRowExplicitlyRetainsItsExactIdentity(byMouse: Bool) throws {
        var input = try showing([a])
        let choice = byMouse ? input.click(row: 0, double: false) : input.key(125)
        #expect(choice == .select)
        _ = try input.start()
        let refresh = try input.start()
        let reordered = input.receive([b, a], for: refresh)
        #expect(reordered && input.selection == a && input.row == 1)
        let replacement = Entry(path: a.path, modified: a.modified, device: a.device, inode: 99)
        let next = try input.start()
        let updated = input.receive([b, replacement], for: next)
        #expect(updated && input.selection == nil)
    }

    @Test func refreshRetainsExactChoiceNotRowOrFilename() throws {
        var input = try showing([a, b])
        #expect(input.key(125, flags: [.function, .numericPad]) == .select)
        #expect(input.selection == a)
        #expect(input.key(125) == .select)
        #expect(input.selection == b)
        let old = try input.start()
        let current = try input.start()
        #expect(input.selection == nil)
        let stale = input.receive([a], for: old)
        let reordered = input.receive([b, a], for: current)
        #expect(!stale && reordered)
        #expect(input.selection == b)
        #expect(input.row == 0)
        let removal = try input.start()
        let removed = input.receive([a], for: removal)
        #expect(removed)
        #expect(input.selection == nil)
    }

    @Test func samePathReplacementOrModificationClearsSelection() throws {
        for newFile in [Entry(path: a.path, modified: a.modified, device: 2, inode: a.inode),
                        Entry(path: a.path, modified: a.modified, device: a.device, inode: 99),
                        Entry(path: a.path, modified: a.modified.addingTimeInterval(1), device: a.device, inode: a.inode)] {
            var input = try showing([a])
            #expect(input.key(36) == .consume)
            let refresh = try input.start()
            let received = input.receive([newFile], for: refresh)
            #expect(received)
            #expect(input.selection == nil)
            #expect(input.key(36, up: true) == .consume)
        }
    }

    @Test func compositionRepeatsAndModifiedReturnNeverArm() throws {
        var input = try showing([a])
        for code: UInt16 in [36, 76, 53, 125, 126] {
            #expect(input.key(code, marked: true) == .pass)
            if code == 36 || code == 76 { #expect(input.key(code, up: true) == .consume) }
        }
        #expect(!input.returnHeld)
        #expect(input.key(36, repeating: true) == .consume)
        #expect(input.key(36, up: true) == .consume)
        for flag: NSEvent.ModifierFlags in [.command, .option, .control, .shift, .function] {
            #expect(input.key(36, flags: flag) == .consume)
            #expect(input.key(36, up: true) == .consume)
        }
        #expect(!input.picking)
    }

    @Test func returnWaitsForMatchingReleaseAndLocksUntilFailureOrEscape() throws {
        var input = try showing([a, b])
        #expect(input.click(row: 1, double: false) == .select)
        #expect(input.key(76, flags: .numericPad) == .consume)
        #expect(input.key(76, repeating: true) == .consume)
        #expect(input.key(36, up: true) == .consume)
        #expect(!input.picking)
        #expect(input.key(76, up: true) == .pick(b))
        #expect(input.picking)
        #expect(input.key(76, up: true) == .consume)
        #expect(input.key(126) == .consume)
        #expect(input.click(row: 0, double: false) == .consume)
        #expect(input.begin("A", userEdit: true) == nil)
        #expect(input.selection == b)
        #expect(input.key(53) == .dismiss)
        input.failed()
        #expect(input.key(126) == .select)
        #expect(input.selection == a)
    }

    @Test func changedSelectionOrRefreshBetweenClicksCannotPickAnotherFile() throws {
        var input = try showing([a, b])
        #expect(input.click(row: 0, double: false) == .select)
        #expect(input.key(36) == .consume)
        #expect(input.key(125) == .select)
        #expect(input.key(36, up: true) == .consume)
        #expect(input.click(row: 0, double: false) == .select)
        let refresh = try input.start()
        let reordered = input.receive([b, a], for: refresh)
        #expect(reordered)
        #expect(input.click(row: 0, double: true) == .consume)
        #expect(input.click(row: 0, double: false) == .select)
        #expect(input.click(row: 0, double: true) == .pick(b))
    }

    @Test func noHandoffWhileEitherReturnKeyIsStillHeld() throws {
        var input = try showing([a])
        #expect(input.key(36) == .consume)
        let request = try input.start()
        let refreshed = input.receive([a], for: request)
        #expect(refreshed)
        #expect(input.click(row: 0, double: false) == .select)
        #expect(input.click(row: 0, double: true) == .consume)
        #expect(input.key(76) == .consume)
        #expect(input.key(76, up: true) == .consume)
        #expect(input.key(36, up: true) == .consume)
        #expect(!input.picking)
        #expect(input.key(36) == .consume)
        #expect(input.key(36, up: true) == .pick(a))
        // A second keyDown during asynchronous handoff must survive hide's reset.
        #expect(input.key(76) == .consume)
        #expect(input.key(53) == .dismiss)
        input.clearResults()
        #expect(input.returnHeld)
        #expect(input.key(76, up: true) == .consume)
        #expect(!input.returnHeld)
    }

    @Test func dragRequiresOneDeliberatePressAndValidatesItsOriginalInCurrentScope() throws {
        var input = try showing([a, b])
        let scope = Scope(roots: ["/fixture/B"], applications: false)
        let end = NSPoint(x: 10, y: 14)
        var checked: [Entry] = []
        let validate: (Entry, Scope) -> Bool = { entry, current in
            checked.append(entry)
            return current == scope && entry == b
        }
        #expect(input.drag(to: end, in: scope, validate: validate) == .idle)
        #expect(input.click(row: 1, double: false, at: NSPoint(x: 10, y: 10)) == .select)
        #expect(input.drag(to: NSPoint(x: 12, y: 12), in: scope, validate: validate) == .idle)
        #expect(checked.isEmpty)
        #expect(input.drag(to: end, in: scope, validate: validate) == .file(b))
        #expect(input.drag(to: end, in: scope, validate: validate) == .idle)
        #expect(checked == [b])
        #expect(input.key(36) == .consume)
        #expect(input.key(36, up: true) == .consume)
        #expect(input.click(row: 1, double: true) == .consume)
        #expect(input.begin("A", userEdit: true) == nil)
        #expect(!input.picking)
        input.endDrag()
        #expect(input.click(row: 1, double: true) == .consume)
        #expect(input.key(36) == .consume)
        #expect(input.key(36, up: true) == .pick(b))
    }

    @Test func dragRejectsStaleFileAndNeverRetriesOrDoubleClicksThatPress() throws {
        var input = try showing([a])
        let scope = Scope(roots: [], applications: false)
        let end = NSPoint(x: 20, y: 0)
        #expect(input.click(row: 0, double: false, at: .zero) == .select)
        #expect(input.drag(to: end, in: scope) == .invalid)
        #expect(!input.dragging)
        #expect(input.selection == nil)
        #expect(input.drag(to: end, in: scope, validate: { _, _ in true }) == .idle)
        #expect(input.click(row: 0, double: true) == .consume)
    }

    @Test func releaseRefreshOrReturnCancelsDragEvenIfSelectionSurvives() throws {
        var input = try showing([a, b])
        let end = NSPoint(x: 20, y: 0)
        let scope = Scope(roots: [], applications: false)
        let valid: (Entry, Scope) -> Bool = { _, _ in true }
        #expect(input.click(row: 0, double: false, at: .zero) == .select)
        input.mouseUp()
        #expect(input.drag(to: end, in: scope, validate: valid) == .idle)
        #expect(input.click(row: 0, double: false, at: .zero) == .select)
        let request = try input.start()
        let received = input.receive([b, a], for: request)
        #expect(received && input.selection == a)
        #expect(input.drag(to: end, in: scope, validate: valid) == .idle)
        #expect(input.click(row: 1, double: false, at: .zero) == .select)
        #expect(input.key(76) == .consume)
        #expect(input.drag(to: end, in: scope, validate: valid) == .idle)
        #expect(input.key(76, up: true) == .consume)
        #expect(input.key(36) == .consume)
        #expect(input.click(row: 1, double: false, at: .zero) == .select)
        #expect(input.drag(to: end, in: scope, validate: valid) == .idle)
        #expect(input.key(36, up: true) == .consume)
        #expect(input.click(row: 0, double: false, at: .zero) == .select)
        input.mouseUp()
        #expect(input.click(row: 0, double: true, at: .zero) == .pick(b))
        #expect(input.drag(to: end, in: scope, validate: valid) == .idle)
    }

    @Test func repeatedClearsStillWaitForBothReturnReleasesWithoutPicking() throws {
        var input = try showing([a])
        #expect(input.key(36) == .consume)
        #expect(input.key(76) == .consume)
        input.clearResults()
        input.clearResults()
        #expect(input.returnHeld)
        #expect(input.key(36, up: true) == .consume)
        #expect(input.returnHeld)
        #expect(input.key(76, repeating: true) == .consume)
        #expect(input.key(76, up: true) == .consume)
        #expect(!input.returnHeld && !input.picking)
    }

    @Test @MainActor func failureAndLongManualPathFitWithoutOverlapping() throws {
        _ = NSApplication.shared
        let panel = PickerPanel()
        let view = try #require(NSApp.windows.first { $0.delegate === panel }?.contentView)
        let labels = view.subviews.compactMap { $0 as? NSTextField }
        let warning = try #require(labels.first { $0.stringValue.contains("勿拖到聊天框") })
        let status = try #require(labels.first { $0.cell?.wraps == true && !$0.isEditable })
        status.stringValue = "未能确认原窗口已选中此文件，请核对文件或手动拖入「打开」窗口。 可选中下方路径手动复制，或按 Esc 返回原窗口。"
        let required = try #require(status.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: status.bounds.width, height: 1000)))
        #expect(required.height <= status.bounds.height)
        #expect(status.frame.maxY <= warning.frame.minY)
        let paths = view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }
        let path = try #require(paths.first)
        let scroll = try #require(path.enclosingScrollView)
        #expect(scroll.frame.maxY <= status.frame.minY)
        #expect(path.isSelectable && !path.isEditable && scroll.hasVerticalScroller)
        let longPath = String(repeating: "/项目长目录", count: 50) + a.path
        path.string = longPath
        path.scrollRangeToVisible(NSRange(location: longPath.utf16.count - 1, length: 1))
        #expect(path.string == longPath)
        #expect(path.visibleRect.minY > 0)
    }

    @Test @MainActor func deniedKeyFocusEndsSessionOnceWithoutPicking() throws {
        _ = NSApplication.shared
        let panel = PickerPanel()
        var dismissals = 0
        panel.onDismiss = { [weak panel] in
            dismissals += 1
            panel?.hide() // The bridge ends its session and hides again.
        }
        panel.onPick = { _ in Issue.record("失焦时不可预选") }
        var attempted: NSPanel?
        panel.show(host: "测试宿主", snapshot: Search([a]), preferences: Preferences()) { window in
            attempted = window // Remain offscreen and never take keyboard focus.
        }
        let window = try #require(attempted)
        #expect(!window.isKeyWindow && !panel.isVisible)
        #expect(dismissals == 1)
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        panel.hide()
        #expect(dismissals == 1)
    }

    @Test @MainActor func hidingDoesNotNotifyTheBridgeOrPick() {
        _ = NSApplication.shared
        let panel = PickerPanel()
        var callbacks = 0
        panel.onDismiss = { callbacks += 1 }
        panel.onPick = { _ in callbacks += 1 }
        panel.refresh(snapshot: Search([a]), preferences: Preferences())
        panel.hide()
        panel.hide()
        #expect(!panel.isVisible)
        #expect(callbacks == 0)
    }
}
