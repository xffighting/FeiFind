import AppKit
import FinderCore
import Testing
@testable import LauncherUI

struct LauncherUITests {
    @Test func shortcutsOnlyMatchExactModifiers() {
        #expect(Shortcut.match(126, [.function, .numericPad]) == .move(-1))
        #expect(Shortcut.match(125, []) == .move(1))
        #expect(Shortcut.match(36, []) == .file(.open))
        #expect(Shortcut.match(76, [.command, .numericPad]) == .file(.reveal))
        #expect(Shortcut.match(16, [.command]) == .file(.preview))
        #expect(Shortcut.match(8, [.command]) == .file(.copyFile))
        #expect(Shortcut.match(8, [.command, .option]) == .file(.copyPath))
        #expect(Shortcut.match(53, []) == .dismiss)
        #expect(Shortcut.match(36, [.option]) == nil)
        #expect(Shortcut.match(8, [.shift, .command]) == nil)
        #expect(Shortcut.match(49, []) == nil, "空格应当允许输入多个搜索词")
    }

    @Test func markedInputAndSelectedTextTakePrecedence() {
        for code: UInt16 in [125, 126, 36, 53] {
            #expect(Shortcut.match(code, [], composing: true) == nil)
        }
        #expect(Shortcut.match(8, [.command], composing: true) == nil)
        #expect(Shortcut.match(8, [.command], hasSelection: true) == nil)
        #expect(Shortcut.match(8, [.command, .option], hasSelection: true) == .file(.copyPath))
    }

    @Test func filtersCombineWithoutAlteringSearchTextAndUseLocalCalendarDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now = try #require(calendar.date(from: DateComponents(year: 2025, month: 3, day: 11, hour: 12)))
        let start = try #require(calendar.date(from: DateComponents(year: 2025, month: 3, day: 5)))
        let filters = Filters(kind: .app, folder: "/private/tmp/样 本", period: .week)
        let query = filters.query(text: "名片 hxmp", now: now, calendar: calendar)
        #expect(query == Query(text: "名片 hxmp", kind: .app, folder: "/private/tmp/样 本", since: start))
        #expect(Filters(period: .today).query(text: "", now: now, calendar: calendar).since == calendar.startOfDay(for: now))
        #expect(Filters().query(text: "") == Query())
    }

    @MainActor @Test func noActionCanBypassIdentityCheck() {
        let record = Entry(path: "/private/tmp/不可操作", device: 1, inode: 233)
        let actions = FileActions()
        var dispatched = false
        actions.open = { _ in dispatched = true; return true }
        actions.reveal = { _ in dispatched = true }
        actions.preview = { _ in dispatched = true }
        actions.share = { _ in dispatched = true }
        actions.favorite = { _ in dispatched = true }
        actions.pasteboard = { dispatched = true; return NSPasteboard.withUniqueName() }
        var checks: [Entry] = []
        for action in FileAction.allCases {
            actions.validate = nil
            #expect(actions.perform(action, on: record) == .stale)
            actions.validate = { checks.append($0); return false }
            #expect(actions.perform(action, on: record) == .stale)
        }
        #expect(checks == Array(repeating: record, count: FileAction.allCases.count))
        #expect(!dispatched)
    }

    @MainActor @Test func actionsTargetExactURLAndOnlySuccessfulOpenCounts() {
        let entry = Entry(path: "/private/tmp/样 本 #1.pdf")
        let actions = FileActions()
        actions.validate = { $0 == entry }
        var calls: [String] = []
        actions.open = { url in calls.append("open"); return url == entry.url }
        actions.didOpen = { if $0 == entry { calls.append("didOpen") } }
        actions.reveal = { if $0 == entry.url { calls.append("reveal") } }
        actions.preview = { if $0 == entry.url { calls.append("preview") } }
        actions.share = { if $0 == entry.url { calls.append("share") } }
        actions.favorite = { if $0 == entry { calls.append("favorite") } }
        #expect(actions.perform(.open, on: entry) == .dismiss)
        actions.open = { _ in false }
        #expect(actions.perform(.open, on: entry) == .failed)
        #expect(actions.perform(.reveal, on: entry) == .dismiss)
        #expect(actions.perform(.preview, on: entry) == .handled)
        #expect(actions.perform(.favorite, on: entry) == .handled)
        #expect(actions.perform(.share, on: entry) == .handled)
        #expect(actions.perform(.drag, on: entry) == .drag(entry.url))
        #expect(calls == ["open", "didOpen", "reveal", "preview", "favorite", "share"])
    }

    @MainActor @Test func copyFileAndPathHaveDistinctPasteboardTypes() throws {
        let entry = Entry(path: "/private/tmp/样 本 #1.pdf")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let actions = FileActions()
        actions.validate = { $0 == entry }
        actions.pasteboard = { board }
        #expect(actions.perform(.copyFile, on: entry) == .copied)
        let value = try #require(board.string(forType: .fileURL))
        #expect(URL(string: value) == entry.url)
        #expect(actions.perform(.copyPath, on: entry) == .copied)
        #expect(board.string(forType: .string) == entry.path)
        #expect(board.string(forType: .fileURL) == nil)
        actions.validate = { _ in false }
        #expect(actions.perform(.copyFile, on: entry) == .stale)
        #expect(board.string(forType: .string) == entry.path)
    }

    @Test @MainActor func vanishedSelectionStaysClearedUntilUserChoosesOrSearchesAgain() throws {
        _ = NSApplication.shared
        let launcher = Launcher()
        let ui = try #require(NSApp.windows.compactMap { $0.contentView as? LauncherView }
            .first { $0.table.delegate === launcher })
        let a = Entry(path: "/private/tmp/报价-A", device: 1, inode: 1)
        let b = Entry(path: "/private/tmp/报价-B", device: 1, inode: 2)
        var validated: [Entry] = []
        launcher.onValidate = { validated.append($0); return false }
        launcher.submit("报价")
        launcher.display([], favorites: [], total: 0)
        launcher.display([a, b], favorites: [], total: 2)
        #expect(launcher.selection == a)
        launcher.handle(.move(1))
        #expect(launcher.selection == b)

        launcher.display([a], favorites: [], total: 1)
        #expect(launcher.selection == nil)
        #expect(!ui.more.isEnabled)
        launcher.handle(.file(.open))
        launcher.display([a], favorites: [], total: 1)
        #expect(launcher.selection == nil)
        launcher.display([], favorites: [], total: 0)
        launcher.display([b, a], favorites: [], total: 2)
        #expect(launcher.selection == nil)
        launcher.handle(.file(.copyFile))
        #expect(validated.isEmpty)

        launcher.handle(.move(1))
        #expect(launcher.selection == b)
        #expect(ui.more.isEnabled)
        launcher.display([a, b], favorites: [], total: 2)
        #expect(launcher.selection == b)
        launcher.display([], favorites: [], total: 0)
        launcher.display([a], favorites: [], total: 1)
        #expect(launcher.selection == nil)
        launcher.submit("报价-A")
        launcher.display([a], favorites: [], total: 1)
        #expect(launcher.selection == a)
    }

    @Test @MainActor func refreshRequiresPathDeviceInodeAndKindButNotModificationDate() {
        _ = NSApplication.shared
        let launcher = Launcher()
        let a = Entry(path: "/private/tmp/A", device: 1, inode: 1)
        let b = Entry(path: "/private/tmp/B", device: 1, inode: 2)
        let updated = Entry(path: b.path, modified: b.modified.addingTimeInterval(5), device: 1, inode: 2)
        var validated: [Entry] = []
        launcher.onValidate = { validated.append($0); return false }
        for replacement in [Entry(path: "/private/tmp/B2", device: 1, inode: 2),
                            Entry(path: b.path, device: 2, inode: 2),
                            Entry(path: b.path, device: 1, inode: 3),
                            Entry(path: b.path, kind: .folder, device: 1, inode: 2)] {
            launcher.submit("")
            launcher.display([b, a], favorites: [], total: 2)
            launcher.display([a, updated], favorites: [], total: 2)
            #expect(launcher.selection == updated)
            launcher.display([a, replacement], favorites: [], total: 2)
            #expect(launcher.selection == nil)
            launcher.handle(.file(.open))
        }
        #expect(validated.isEmpty)
    }

    @Test @MainActor func failedValidationRefreshCannotRetargetTheNextReturn() {
        _ = NSApplication.shared
        let launcher = Launcher()
        let old = Entry(path: "/private/tmp/A", device: 1, inode: 1)
        let replacement = Entry(path: old.path, device: 1, inode: 2)
        var validated: [Entry] = []
        launcher.onValidate = { validated.append($0); return false }
        launcher.submit("A")
        launcher.display([old], favorites: [], total: 1)
        launcher.handle(.file(.open))
        launcher.display([replacement], favorites: [], total: 1)
        launcher.handle(.file(.open))
        #expect(validated == [old])
    }

    @Test @MainActor func launcherClearsStaleRowsBeforeEveryQueryAndTracksSelection() {
        _ = NSApplication.shared
        let launcher = Launcher()
        var queries: [Query] = []
        var validated: [Entry] = []
        launcher.onQuery = { [weak launcher] query in
            #expect(launcher?.selection == nil)
            queries.append(query)
        }
        launcher.onValidate = { validated.append($0); return false }
        let a = Entry(path: "/private/tmp/客户/报价.xlsx")
        let b = Entry(path: "/private/tmp/客户/报价.pdf")
        launcher.submit("客户 报价")
        launcher.display([a, b], favorites: [a.path], total: 45)
        #expect(launcher.selection == a)
        launcher.handle(.move(-1))
        #expect(launcher.selection == a)
        launcher.handle(.move(1))
        launcher.handle(.move(1))
        #expect(launcher.selection == b)
        launcher.display([b, a], favorites: [], total: 46)
        #expect(launcher.selection == b)
        launcher.submit("hxmp")
        launcher.handle(.file(.open))
        #expect(validated.isEmpty)
        launcher.display([a], favorites: [], total: 45)
        launcher.handle(.file(.open))
        #expect(validated == [a])
        #expect(queries == [Query(text: "客户 报价"), Query(text: "hxmp"), Query(text: "hxmp")])
        #expect(launcher.selection == nil)
        launcher.display([], favorites: [], total: 0)
        launcher.handle(.move(1))
        #expect(launcher.selection == nil)
        #expect(!launcher.isVisible)
        #expect(!launcher.isReady)
    }
}
