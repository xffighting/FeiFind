import Darwin
import Foundation
import Testing
@testable import FinderCore

final class PickerFileTests {
    private let fm = FileManager.default
    private let root = "/private/tmp/FeiFind-PickerFileTests-\(UUID().uuidString)"
    private var scope: Scope { Scope(roots: [root], applications: false) }

    init() throws {
        try fm.createDirectory(atPath: root, withIntermediateDirectories: false)
    }

    deinit {
        guard root.hasPrefix("/private/tmp/FeiFind-PickerFileTests-"), resolved(root) == root else {
            Issue.record("Unexpected fixture directory")
            return
        }
        do { try fm.removeItem(atPath: root) } catch { Issue.record(error) }
    }

    private func resolved(_ path: String) -> String? {
        guard let actual = realpath(path, nil) else { return nil }
        defer { free(actual) }
        return String(cString: actual)
    }

    private func file(_ relative: String = "项目报价.xlsx") throws -> Entry {
        let url = URL(fileURLWithPath: root + "/" + relative, isDirectory: false)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        return try #require(FileScanner.scan(scope, under: [url.path]).entries.first)
    }

    @Test func legacyPreferencesPreserveSettingsAndRequireExplicitOptIn() throws {
        let legacy = Data(#"""
        {"scope":{"roots":["/fixture"],"exclusions":["/fixture/skip"],"applications":false},
         "alternateKey":true,"favorites":["/fixture/a"],"history":{"/fixture/a":{"count":3,"last":123}}}
        """#.utf8)
        let prefs = try JSONDecoder().decode(Preferences.self, from: legacy)
        #expect(prefs.scope == Scope(roots: ["/fixture"], exclusions: ["/fixture/skip"], applications: false))
        #expect(prefs.alternateKey)
        #expect(prefs.favorites == ["/fixture/a"])
        #expect(prefs.history["/fixture/a"]?.count == 3)
        #expect(prefs.history["/fixture/a"]?.last == Date(timeIntervalSinceReferenceDate: 123))
        #expect(prefs.pickerEnabled != true)
        #expect(Preferences().pickerEnabled != true)
        var optedIn = prefs
        optedIn.pickerEnabled = true
        let saved = try JSONEncoder().encode(optedIn)
        #expect(try JSONDecoder().decode(Preferences.self, from: saved) == optedIn)
    }

    @Test func disableStopsBeforeFailedSaveAndRetriesEvenWhenAlreadyOff() throws {
        let storage = Storage(URL(fileURLWithPath: root, isDirectory: true))
        var current = Preferences()
        current.scope = scope
        current.favorites = [root + "/报价.xlsx"]
        current.pickerEnabled = true
        try storage.save(current)

        // Stand in for the bridge's pending ticket and the index update callback.
        var ticketActive = true, probes = 0
        var refresh: (() -> Void)? = { probes += 1 }
        func apply(_ next: Preferences) {
            current = next
            if next.pickerEnabled != true { ticketActive = false; refresh = nil }
        }
        do {
            try PickerSetting.setEnabled(false, current: current, apply: apply) { next in
                #expect(current.pickerEnabled == false)
                #expect(next == current)
                #expect(!ticketActive)
                #expect(refresh == nil)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            Issue.record("The write failure must reach the menu")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteOutOfSpace)
        }
        #expect(current.pickerEnabled == false)
        refresh?()
        #expect(probes == 0)
        #expect(try storage.preferences().pickerEnabled == true)

        try PickerSetting.setEnabled(false, current: current, apply: apply, save: storage.save)
        let restored = try storage.preferences()
        #expect(restored.pickerEnabled == false)
        #expect(restored.scope == scope)
        #expect(restored.favorites == [root + "/报价.xlsx"])
    }

    @Test func enableRequiresSuccessfulSaveBeforeStarting() throws {
        var events: [String] = []
        func apply(_ next: Preferences) {
            #expect(next.pickerEnabled == true)
            events.append("start")
        }
        #expect(throws: CocoaError.self) {
            try PickerSetting.setEnabled(true, current: Preferences(), apply: apply) { _ in
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        #expect(events.isEmpty)
        try PickerSetting.setEnabled(true, current: Preferences(), apply: apply) { next in
            #expect(next.pickerEnabled == true)
            events.append("save")
        }
        #expect(events == ["save", "start"])
    }

    @Test func failedDisableExplainsRestartRetryAndRevocation() {
        let warning = PickerSetting.disableWarning
        for text in ["本次已关闭", "未保存", "重启", "可能", PickerSetting.retryTitle, "系统设置 → 隐私与安全性 → 辅助功能", "撤销"] {
            #expect(warning.contains(text))
        }
    }

    @Test func searchHelpOnlyRecommendsRegisteredShortcuts() {
        for key in ["⌥ 空格", "⌃⌥ 空格"] {
            #expect(PickerSetting.searchHint(registered: true, keyName: key).contains(key))
            let fallback = PickerSetting.searchHint(registered: false, keyName: key)
            #expect(fallback.contains("菜单栏"))
            #expect(fallback.contains("打开飞寻"))
            #expect(!fallback.contains("空格"))
        }
    }

    @Test func fileSearchMatchesPinyinAndPathFragments() throws {
        let entry = try file("业务 资料/B/项目报价.xlsx")
        let engine = Search(FileScanner.scan(scope).entries)
        for query in ["xmbj", "xiangmubaojia", "业务 资料/B xlsx", "报价 业务 资料"] {
            #expect(engine.results(Query(text: query, kind: .file)) == [entry])
        }
        #expect(engine.results(Query(text: "业务 资料/A xmbj", kind: .file)).isEmpty)
        #expect(FileScanner.validForPicker(entry, in: scope))
    }

    @Test func changedFileNeedsFreshSelectionButRemainsOpenable() throws {
        let entry = try file()
        #expect(FileScanner.validForPicker(entry, in: scope))
        try fm.setAttributes([.modificationDate: entry.modified.addingTimeInterval(-60)], ofItemAtPath: entry.path)
        #expect(FileScanner.valid(entry, in: scope))
        #expect(!FileScanner.validForPicker(entry, in: scope))
        let fresh = try #require(FileScanner.scan(scope).entries.first)
        #expect(FileScanner.validForPicker(fresh, in: scope))
    }

    @Test func excludedOrDeletedFileIsRejected() throws {
        let entry = try file("A/已选.txt")
        let excluded = Scope(roots: [root], exclusions: [root + "/A"], applications: false)
        #expect(!FileScanner.validForPicker(entry, in: excluded))
        try #require(resolved(entry.path) == root + "/A/已选.txt")
        try fm.removeItem(atPath: entry.path)
        #expect(!FileScanner.validForPicker(entry, in: scope))
    }

    @Test func sameNameAndModificationTimeDoNotAuthorizeReplacement() throws {
        let original = try file(), replacement = try file("另一个.xlsx")
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        for path in [original.path, replacement.path] {
            try fm.setAttributes([.modificationDate: fixed], ofItemAtPath: path)
        }
        let entry = try #require(FileScanner.scan(scope, under: [original.path]).entries.first)
        try #require(resolved(original.path) == root + "/项目报价.xlsx")
        try #require(resolved(replacement.path) == root + "/另一个.xlsx")
        try #require(rename(replacement.path, original.path) == 0)
        let fresh = try #require(FileScanner.scan(scope).entries.first)
        #expect(fresh.modified == entry.modified)
        #expect(fresh.inode != entry.inode)
        #expect(!FileScanner.validForPicker(entry, in: scope))
        #expect(FileScanner.validForPicker(fresh, in: scope))
    }

    @Test func directoriesAndPackagesAreNotRegularFiles() throws {
        for name in ["目录", "报表.numbers", "示例.app"] {
            try fm.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: false)
        }
        let entries = FileScanner.scan(scope).entries
        try #require(entries.count == 3)
        #expect(entries.contains { $0.kind == .file }) // Packages appear as files in normal search.
        for entry in entries {
            #expect(FileScanner.valid(entry, in: scope))
            #expect(!FileScanner.validForPicker(entry, in: scope))
        }
    }

    @Test func symbolicAndHardLinksAreRejected() throws {
        let entry = try file()
        let symbolic = root + "/符号链接"
        try fm.createSymbolicLink(atPath: symbolic, withDestinationPath: entry.path)
        let linked = Entry(path: symbolic, modified: entry.modified, device: entry.device, inode: entry.inode)
        #expect(!FileScanner.validForPicker(linked, in: scope))
        try fm.linkItem(atPath: entry.path, toPath: root + "/硬链接")
        #expect(FileScanner.valid(entry, in: scope))
        #expect(!FileScanner.validForPicker(entry, in: scope))
    }

    @Test func finderAliasIsNotAnOriginalFile() throws {
        let file = try file()
        var finderInfo = [UInt8](repeating: 0, count: 32)
        finderInfo[8] = 0x80 // Finder kIsAlias, big endian.
        let status = finderInfo.withUnsafeBytes {
            setxattr(file.path, "com.apple.FinderInfo", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        try #require(status == 0)
        let alias = try #require(FileScanner.scan(scope).entries.first)
        #expect(FileScanner.valid(alias, in: scope))
        #expect(!FileScanner.validForPicker(alias, in: scope))
    }
}
