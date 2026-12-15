import AppKit
import Testing
@testable import LauncherUI

struct PickerBridgeTests {
    private let target = URL(fileURLWithPath: "/private/tmp/B/项目报价.xlsx", isDirectory: false)
    private let original = PickerIdentity(host: 21, parent: 101, panel: 102)

    @Test func optInAndCurrentTrustRequiredEvenAfterPrompt() {
        #expect(!PickerPolicy.probe(enabled: false, trusted: true, host: 21, own: 42))
        #expect(!PickerPolicy.probe(enabled: true, trusted: false, host: 21, own: 42))
        #expect(!PickerPolicy.probe(enabled: true, trusted: true, host: 42, own: 42))
        #expect(PickerPolicy.probe(enabled: true, trusted: true, host: 21, own: 42))
    }

    @Test func onlyNativeOpenWithBrowserAndUnambiguousAction() {
        func admits(_ id: String = "open-panel", _ action: String = "打开", role: String = "AXWindow",
                    browser: Bool = true, nested: Bool = false, directory: Bool = false) -> Bool {
            PickerPolicy.admits(role: role, identifier: id, action: action, browser: browser,
                                nested: nested, directoriesOnly: directory)
        }
        #expect(admits())
        #expect(admits("open-panel", "Upload", role: "AXSheet"))
        #expect(!admits("save-panel"))
        #expect(!admits("open-panel", "替换"))
        #expect(!admits("open-panel", "Choose Folder"))
        #expect(!admits(directory: true))
        #expect(!admits(nested: true))
        #expect(!admits(role: "AXTextArea"))
        #expect(!admits(browser: false))
        #expect(!admits("chat"))
    }

    @Test func dismissedOrLostSessionsNeverReshowTheSamePanel() {
        var state = PickerSessions<Int>()
        func begin(_ id: PickerIdentity<Int>) -> Bool { state.begin(id) }
        #expect(begin(original))
        #expect(!begin(original))
        state.end()
        #expect(!begin(original))
        let other = PickerIdentity(host: 22, parent: 101, panel: 102)
        #expect(begin(other))
        state.end()
        #expect(!begin(original))
        #expect(begin(PickerIdentity(host: 21, parent: 101, panel: 103)))
    }

    @Test func revokedProbeAndPickTicketsCannotBecomeValidAgain() {
        let ticket = PickerTicket()
        #expect(ticket.active)
        ticket.cancel()
        let next = PickerTicket()
        #expect(!ticket.active)
        #expect(next.active)
    }

    @Test func pickPreemptsAProbeAndLateCompletionsCannotConsumeNewWork() throws {
        let work = PickerWork()
        let probe = try #require(work.start(host: 21, picking: false))
        #expect(work.start(host: 21, picking: false) == nil)
        let pick = try #require(work.start(host: 21, picking: true))
        #expect(!probe.active)
        #expect(!work.finish(probe))
        #expect(work.start(host: 21, picking: true) == nil)
        #expect(work.start(host: 21, picking: false) == nil)
        #expect(work.finish(pick))
        #expect(!work.finish(pick))
    }

    @Test func sleepAndInactiveSessionBlockNewWorkUntilBothRecover() throws {
        for picking in [true, false] {
            let work = PickerWork()
            let ticket = try #require(work.start(host: 21, picking: picking))
            work.observe(NSWorkspace.screensDidSleepNotification)
            #expect(!ticket.active)
            #expect(work.start(host: 21, picking: false) == nil)
            work.observe(NSWorkspace.sessionDidResignActiveNotification)
            work.observe(NSWorkspace.screensDidWakeNotification)
            work.observe(NSWorkspace.didDeactivateApplicationNotification)
            #expect(work.start(host: 22, picking: true) == nil)
            work.observe(NSWorkspace.sessionDidBecomeActiveNotification)
            #expect(!work.finish(ticket))
            #expect(work.start(host: 22, picking: false) != nil)
        }
    }

    @Test func lossOfHostPermissionOrScopeRevokesBothKindsOfWork() throws {
        for picking in [true, false] {
            for next: pid_t? in [nil, 22] {
                let work = PickerWork()
                let old = try #require(work.start(host: 21, picking: picking))
                work.keepOnly(host: 21)
                #expect(old.active)
                work.keepOnly(host: next)
                #expect(!old.active)
                let fresh = try #require(work.start(host: 21, picking: false))
                #expect(!work.finish(old))
                #expect(work.finish(fresh))
            }
        }
    }

    @Test func originalParentPanelAndFileAreMandatoryBeforeEveryWrite() {
        for current: PickerIdentity<Int>? in [nil, .init(host: 21, parent: 100, panel: 102),
                                             .init(host: 21, parent: 101, panel: 103),
                                             .init(host: 20, parent: 101, panel: 102), original] {
            var writes = 0
            let ok = PickerHandoff.run(target, current: { current == original }, valid: { current != original },
                locate: { .navigate($0) }, navigate: { _ in writes += 1; return true },
                select: { _ in writes += 1; return true }, readback: { [target] })
            #expect(!ok)
            #expect(writes == 0)
        }
    }

    @Test func crossDirectorySelectsExactlyOnceAndOnlyAfterNavigation() {
        var writes: [URL] = []
        let parent = target.deletingLastPathComponent()
        let ok = PickerHandoff.run(target, current: { true }, valid: { true },
            locate: { writes.isEmpty ? .navigate(parent) : .file($0) },
            navigate: { writes.append($0); return true }, select: { writes.append($0); return true },
            readback: { [target] })
        #expect(ok)
        #expect(writes == [parent, target])
    }

    @Test func cancellationOrReplacementDuringLookupSuppressesWrite() {
        for revoke in [true, false] {
            var live = true, valid = true, writes = 0
            let ok = PickerHandoff.run(target, current: { live }, valid: { valid },
                locate: { live = !revoke; valid = revoke; return .file($0) },
                navigate: { _ in writes += 1; return false }, select: { _ in writes += 1; return true },
                readback: { [target] })
            #expect(!ok)
            #expect(writes == 0)
        }
    }

    @Test func selectionIsNotSuccessWithoutAnExactUniqueReadbackAndLivePanel() {
        let other = URL(fileURLWithPath: "/private/tmp/A/项目报价.xlsx")
        for result in [[], [other], [target, other], [target]] {
            var live = true, writes = 0
            let ok = PickerHandoff.run(target, current: { live }, valid: { true },
                locate: { .file($0) }, navigate: { _ in false },
                select: { _ in writes += 1; return true }, readback: { live = result != [target]; return result })
            #expect(!ok)
            #expect(writes == 1)
        }
    }

    @Test func nativeTreeRequiresOpenControlsFileBrowserAndNoSheet() {
        let tree = PanelFixture()
        let adapter = PickerAX(io: tree, host: 21, live: { true })
        #expect(adapter.detect() == PickerIdentity(host: 21, parent: 1, panel: 1))
        tree.values[4]?["AXIdentifier"] = "sidebar"
        #expect(adapter.detect() == nil)
        tree.values[4]?["AXIdentifier"] = "files"
        tree.values[1]?["AXSheets"] = [7]
        #expect(adapter.detect() == nil)
        tree.values[1]?["AXSheets"] = [Int]()
        tree.values[1]?["AXCancelButton"] = nil
        #expect(adapter.detect() == nil)
        tree.values[1]?["AXCancelButton"] = 3
        tree.values[1]?["AXIdentifier"] = "save-panel"
        #expect(adapter.detect() == nil)
    }

    @Test func navigationNeedsOnePositivelyIdentifiedFileBrowserEvenWhenEmpty() {
        for kind in ["two", "split", "profile", "empty"] {
            let tree = PanelFixture()
            tree.values[1]?["AXDocument"] = "file:///private/tmp/A/"
            tree.writable.insert("AXDocument")
            tree.values[4]?["AXRows"] = [Int]()
            if kind == "two" {
                tree.values[1]?["AXChildren"] = [2, 3, 4, 7]
                tree.values[7] = ["AXRole": "AXTable", "AXIdentifier": "files"]
            } else if kind == "split" {
                tree.values[1]?["AXChildren"] = [2, 3, 7]
                tree.values[7] = ["AXRole": "AXSplitGroup", "AXChildren": [8, 4]]
                tree.values[8] = ["AXRole": "AXOutline", "AXSubrole": "AXSourceList"]
                tree.values[4]?["AXIdentifier"] = nil
            } else if kind == "profile" { tree.values[4]?["AXIdentifier"] = "profile" }
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            #expect((adapter.detect() != nil) == (kind == "empty"), "browser: \(kind)")
            #expect(!adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true }))
            #expect(tree.writes == (kind == "empty" ? ["AXDocument"] : []), "browser: \(kind)")
        }
    }

    @Test func failedFinalProbeCannotPresentAPanel() {
        let tree = PanelFixture()
        var reads = 0
        tree.onRead = { node, key in if node == 1 && key == "AXSheets" { reads += 1 } }
        let adapter = PickerAX(io: tree, host: 21, live: { reads < 3 })
        #expect(adapter.detect() == nil)
    }

    @Test func attachedSheetMustBelongToTheOriginalFocusedWindow() {
        let tree = PanelFixture()
        tree.values[0]?["AXFocusedWindow"] = 9
        tree.values[9] = ["AXRole": "AXWindow", "AXSheets": [1]]
        tree.values[1]?["AXRole"] = "AXSheet"
        tree.values[1]?["AXParent"] = 9
        let adapter = PickerAX(io: tree, host: 21, live: { true })
        #expect(adapter.detect() == PickerIdentity(host: 21, parent: 9, panel: 1))
        tree.values[1]?["AXParent"] = 8
        #expect(adapter.detect() == nil)
    }

    @Test func nativeSelectionRejectsDisabledDuplicateStaleOrUnreadableRows() {
        for failure in ["disabled", "duplicate", "stale", "unreadable", "readonly", "none"] {
            let tree = PanelFixture()
            tree.values[5]?["AXURL"] = target
            if failure == "disabled" { tree.values[5]?["AXEnabled"] = false }
            if failure == "duplicate" { tree.values[4]?["AXRows"] = [5, 5] }
            if failure == "stale" { tree.values[5]?["AXURL"] = target.deletingLastPathComponent() }
            if failure == "unreadable" { tree.values[4]?["AXSelectedRows"] = nil }
            if failure == "readonly" { tree.writable = [] }
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true })
            #expect(ok == (failure == "none"))
            #expect(tree.writes == (failure == "none" ? ["AXSelectedRows"] : []))
        }
    }

    @Test func navigationMustNotOverwriteNewFocusOrDirectoryDuringValidation() {
        for change in ["focus", "directory", "save"] {
            let tree = PanelFixture()
            tree.values[1]?["AXDocument"] = "file:///private/tmp/A/"
            tree.writable.insert("AXDocument")
            var checks = 0
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1)) {
                checks += 1
                if checks == 3 {
                    if change == "focus" { tree.values[0]?["AXFocusedWindow"] = 9 }
                    if change == "directory" { tree.values[1]?["AXDocument"] = "file:///private/tmp/C/" }
                    if change == "save" { tree.values[1]?["AXIdentifier"] = "save-panel" }
                }
                return true
            }
            #expect(!ok)
            #expect(tree.writes.isEmpty, "unexpected write after \(change)")
        }
    }

    @Test func ambiguousBrowserOrConflictingCellDoesNotAuthorizeSelection() {
        for ambiguity in ["cell", "nonlocal", "secondList", "duplicateCellURL"] {
            let tree = PanelFixture()
            tree.values[5]?["AXURL"] = target
            tree.values[5]?["AXChildren"] = [6]
            tree.values[6] = ["AXURL": target]
            if ambiguity == "cell" { tree.values[6]?["AXURL"] = "file:///private/tmp/other" }
            if ambiguity == "nonlocal" { tree.values[6]?["AXURL"] = "file://remote/path" }
            if ambiguity == "secondList" {
                tree.values[1]?["AXChildren"] = [2, 3, 4, 7]
                tree.values[7] = ["AXRole": "AXTable", "AXIdentifier": "files", "AXSelectedRows": [8]]
            }
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true })
            #expect(ok == (ambiguity == "duplicateCellURL"))
            #expect(tree.writes == (ambiguity == "duplicateCellURL" ? ["AXSelectedRows"] : []))
        }
    }

    @Test func conflictingOrNonlocalEvidenceCannotHideBehindAGoodMatch() {
        for kind in ["cell", "remoteDirectory", "malformedDirectory"] {
            let tree = PanelFixture()
            tree.values[5]?["AXURL"] = target
            if kind == "cell" {
                tree.values[4]?["AXRows"] = [5, 6]
                tree.values[6] = ["AXRole": "AXRow", "AXURL": target, "AXChildren": [7]]
                tree.values[7] = ["AXURL": "file:///private/tmp/other"]
            } else {
                tree.values[1]?["AXDocument"] = kind == "remoteDirectory" ? "file://remote/B/" : "?"
            }
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            #expect(!adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true }))
            #expect(tree.writes.isEmpty, "conflict: \(kind)")
        }
    }

    @Test func changesWhileScanningLaterRowsCannotAuthorizeAWrite() {
        for change in ["url", "disabled", "replaced"] {
            let tree = PanelFixture()
            tree.values[4]?["AXRows"] = [5, 6]
            tree.values[5]?["AXURL"] = target
            tree.values[6] = ["AXRole": "AXRow", "AXURL": "file:///private/tmp/other"]
            var scans = 0, valid = true
            tree.onRead = { node, key in
                guard node == 6, key == "AXURL" else { return }
                scans += 1
                guard scans == 2 else { return }
                if change == "url" { tree.values[5]?["AXURL"] = "file:///private/tmp/new" }
                if change == "disabled" { tree.values[5]?["AXEnabled"] = false }
                if change == "replaced" { valid = false }
            }
            defer { tree.onRead = nil }
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            #expect(!adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { valid }))
            #expect(scans >= 2)
            #expect(tree.writes.isEmpty, "changed during scan: \(change)")
        }
    }

    @Test func readbackMustResolveTheSelectedObjectNotJustCompareItsIdentity() {
        for selection in ["AXSelectedRows", "AXSelectedChildren"] {
            for change in ["url", "disabled", "directory", "none"] {
                let tree = PanelFixture()
                tree.values[5]?["AXURL"] = target
                if selection == "AXSelectedChildren" {
                    tree.values[4]?["AXRows"] = nil
                    tree.values[4]?["AXChildren"] = [5]
                    tree.values[4]?[selection] = [Int]()
                    tree.writable = [selection]
                }
                var reads = 0
                tree.onRead = { node, key in
                    guard node == 4, key == selection, !tree.writes.isEmpty else { return }
                    reads += 1
                    guard reads == 2 else { return }
                    if change == "url" { tree.values[5]?["AXURL"] = "file:///private/tmp/new" }
                    if change == "disabled" { tree.values[5]?["AXEnabled"] = false }
                    if change == "directory" { tree.values[1]?["AXDocument"] = "file:///private/tmp/C/" }
                }
                defer { tree.onRead = nil }
                let adapter = PickerAX(io: tree, host: 21, live: { true })
                let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true })
                #expect(ok == (change == "none"), "\(selection) changed: \(change)")
                #expect(tree.writes == [selection])
            }
        }
    }

    @Test func focusLostReadingOriginalDirectoryPreventsNavigation() {
        let tree = PanelFixture()
        tree.values[1]?["AXDocument"] = "file:///private/tmp/A/"
        tree.writable.insert("AXDocument")
        var reads = 0
        tree.onRead = { node, key in
            guard node == 1, key == "AXDocument" else { return }
            reads += 1
            if reads == 2 { tree.values[0]?["AXFocusedWindow"] = 9 }
        }
        defer { tree.onRead = nil }
        let adapter = PickerAX(io: tree, host: 21, live: { true })
        #expect(!adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true }))
        #expect(tree.writes.isEmpty)
    }

    @Test func rowReplacedDuringLastValidationCannotReceiveSelection() {
        let tree = PanelFixture()
        tree.values[5]?["AXURL"] = target
        let adapter = PickerAX(io: tree, host: 21, live: { true })
        var checks = 0
        let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1)) {
            checks += 1
            if checks == 3 { tree.values[5]?["AXURL"] = "file:///private/tmp/other" }
            return true
        }
        #expect(!ok)
        #expect(tree.writes.isEmpty)
    }

    @Test func staleRowOrDirectoryCannotPassSelectionReadback() {
        for change in ["rows", "directory", "disabled"] {
            let tree = PanelFixture()
            tree.values[1]?["AXDocument"] = target.deletingLastPathComponent().absoluteString
            tree.values[5]?["AXURL"] = target
            tree.onSelect = {
                if change == "rows" { tree.values[4]?["AXRows"] = [Int]() }
                if change == "directory" { tree.values[1]?["AXDocument"] = "file:///private/tmp/C/" }
                if change == "disabled" { tree.values[5]?["AXEnabled"] = false }
            }
            defer { tree.onSelect = nil }
            let adapter = PickerAX(io: tree, host: 21, live: { true })
            let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true })
            #expect(!ok, "stale selection after \(change)")
            #expect(tree.writes == ["AXSelectedRows"])
        }
    }

    @Test func navigationRequiresWritableDirectoryAndExactReadback() {
        for failure in ["readonly", "wrong", "revoked", "none"] {
            let tree = PanelFixture()
            tree.values[1]?["AXDocument"] = URL(fileURLWithPath: "/private/tmp/A", isDirectory: true).absoluteString
            if failure != "readonly" { tree.writable.insert("AXDocument") }
            tree.onNavigate = {
                if failure == "wrong" { tree.values[1]?["AXDocument"] = nil }
                tree.values[5]?["AXURL"] = target
            }
            defer { tree.onNavigate = nil }
            let adapter = PickerAX(io: tree, host: 21, live: { failure != "revoked" || tree.writes.isEmpty })
            let ok = adapter.pick(target, in: .init(host: 21, parent: 1, panel: 1), valid: { true })
            #expect(ok == (failure == "none"))
            #expect(tree.writes == (failure == "readonly" ? [] : failure == "none" ? ["AXDocument", "AXSelectedRows"] : ["AXDocument"]))
        }
    }
}

private final class PanelFixture: PickerIO {
    var values: [Int: [String: Any]] = [
        0: ["AXFocusedWindow": 1],
        1: ["AXRole": "AXWindow", "AXIdentifier": "open-panel", "AXDefaultButton": 2,
            "AXCancelButton": 3, "AXChildren": [2, 3, 4]],
        2: ["AXRole": "AXButton", "AXTitle": "Open"], 3: ["AXRole": "AXButton"],
        4: ["AXRole": "AXOutline", "AXIdentifier": "files", "AXRows": [5], "AXSelectedRows": [Int]()],
        5: ["AXRole": "AXRow", "AXEnabled": true]
    ]
    var writable: Set<String> = ["AXSelectedRows"]
    var writes: [String] = []
    var onNavigate: (() -> Void)?
    var onSelect: (() -> Void)?
    var onRead: ((Int, String) -> Void)?
    func application(_ pid: pid_t) -> Int { 0 }
    func read(_ element: Int, _ key: String) -> Any? {
        onRead?(element, key)
        return values[element]?[key]
    }
    func writable(_ element: Int, _ key: String) -> Bool { writable.contains(key) }
    func set(_ element: Int, _ key: String, _ value: Any) -> Bool {
        writes.append(key)
        values[element]?[key] = value
        if key == "AXDocument" { onNavigate?() }
        if key == "AXSelectedRows" { onSelect?() }
        return true
    }
}
