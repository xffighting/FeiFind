import Darwin
import Foundation
import Testing
@testable import FinderCore

final class ScanTests {
    private let fm = FileManager.default
    private let root = "/private/tmp/FeiFind-ScanTests-\(UUID().uuidString)"
    private var scope: Scope { Scope(roots: [root], applications: false) }

    init() throws {
        try fm.createDirectory(atPath: root, withIntermediateDirectories: false)
    }

    deinit {
        guard let resolved = realpath(root, nil) else { Issue.record("Missing test directory"); return }
        defer { free(resolved) }
        guard root.hasPrefix("/private/tmp/FeiFind-ScanTests-"), String(cString: resolved) == root else {
            Issue.record("Unexpected test directory")
            return
        }
        do { try fm.removeItem(atPath: root) } catch { Issue.record(error) }
    }

    @discardableResult
    private func file(_ relative: String) throws -> String {
        let url = URL(fileURLWithPath: root + "/" + relative, isDirectory: false)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        return url.path
    }

    @Test func testEventFilterUsesComponentBoundariesAndDoesNotRequireExistingFiles() {
        let scope = Scope(roots: [root + "/"], exclusions: [root + "/排除/"], applications: false)
        for path in [root, root + "/同步/没有了.xlsx", root + "/排除备份", root + "/Cafe\u{301}.app",
                     root + "/MyLibrary/Library/笔记", root + "/node_modules_notes"] {
            #expect(FileScanner.allows(path, in: scope), "\(path)")
        }
        for path in [root + "2/越界", "relative", root + "/../x", root + "/./x", root + "/x\0y",
                     root + "/排除", root + "/排除/x", root + "/.git/config", root + "/.DS_Store",
                     root + "/Library/Preferences", root + "/demo/Caches/x", root + "/node_modules/abc",
                     root + "/__pycache__/abc", root + "/DerivedData/products", root + "/a.APP/Contents",
                     root + "/资料.pages/内部", root + "/相册.photoslibrary/内部", root + "/a.bundle/b"] {
            #expect(!FileScanner.allows(path, in: scope), "\(path)")
        }
        let library = NSHomeDirectory() + "/Library"
        #expect(!FileScanner.allows(library + "/x", in: Scope(roots: [library], applications: false)))
        #expect(!FileScanner.allows("/Applications/飞寻.app", in: scope))
        let apps = Scope(roots: [], applications: true)
        for appRoot in Scope.appRoots {
            #expect(FileScanner.allows(appRoot + "/工具/飞寻.app", in: apps))
            #expect(!FileScanner.allows(appRoot + "/工具/飞寻.app/Contents", in: apps))
        }
    }

    @Test func testEmptyRootsNeverAuthorizePathsAndExclusionsCoverAllDescendants() throws {
        let path = try file("普通文件")
        let invalid = Scope(roots: ["", "/", "relative"], applications: false)
        #expect(!FileScanner.allows(path, in: invalid))
        #expect(FileScanner.scan(invalid, under: [path]).entries.isEmpty)
        let scope = Scope(roots: [root], exclusions: [root + "/Café"], applications: false)
        #expect(!FileScanner.allows(root + "/library/caches.txt", in: scope))
        #expect(!FileScanner.allows(root + "/CAFE\u{301}/\u{301}note", in: scope))
        #expect(FileScanner.allows(root + "/\u{301}note", in: scope))
    }

    @Test func testMissingConfiguredRootReportsOnlyOnFullScan() {
        let path = root + "/不存在"
        let scope = Scope(roots: [path], applications: false)
        #expect(FileScanner.scan(scope).issues == [path])
        #expect(FileScanner.scan(scope, under: [path]).issues.isEmpty)
    }

    @Test func testFullScanPreservesUnicodeMetadataAndTreatsPackagesAsLeaves() throws {
        let path = try file("同步 空间/候选名片 Café🗂.xlsx")
        let timestamp = Date(timeIntervalSince1970: 1_700_000_123.25)
        try fm.setAttributes([.modificationDate: timestamp], ofItemAtPath: path)
        try file("工具.APP/Contents/内部")
        try file("资料.pages/index.xml")
        try file("说明.app")
        try file("文稿/Library/留存")
        let result = FileScanner.scan(scope)
        #expect(result.issues.isEmpty)
        let kinds = Dictionary(uniqueKeysWithValues: result.entries.map { ($0.path, $0.kind) })
        #expect(kinds == [root + "/同步 空间": .folder, path: .file, root + "/工具.APP": .app,
                               root + "/资料.pages": .file, root + "/说明.app": .file,
                               root + "/文稿": .folder, root + "/文稿/Library": .folder,
                               root + "/文稿/Library/留存": .file])
        let item = try #require(result.entries.first { $0.path == path })
        #expect(abs(item.modified.timeIntervalSince(timestamp)) < 0.001)
        #expect(item.inode != 0)
        #expect(result.entries.allSatisfy { FileScanner.valid($0, in: scope) })
    }

    @Test func testFullAndIncrementalScanSkipExcludedHiddenAndSpecialItems() throws {
        let visible = try file("保留")
        let blocked = ["排除/x", "Library/数据", ".隐藏/x", "node_modules/x", "__MACOSX/metadata",
                       "Icon\r", "__pycache__/x", ".DS_Store", "缓存/x", "隐藏文件"]
        let blockedPaths = try blocked.map(file)
        #expect(chflags(root + "/缓存", UInt32(UF_HIDDEN)) == 0)
        #expect(chflags(root + "/隐藏文件", UInt32(UF_HIDDEN)) == 0)
        #expect(mkfifo(root + "/pipe", 0o600) == 0)
        let scope = Scope(roots: [root, root + "/排除"], exclusions: [root + "/排除"], applications: false)
        #expect(FileScanner.scan(scope).entries.map(\.path) == [visible])
        #expect(FileScanner.scan(scope, under: blockedPaths + [root + "/pipe"]).entries.isEmpty)
    }

    @Test func testIncrementalScanIsExactAndDeduplicatesOverlappingSubtrees() throws {
        let leaf = try file("中文/子目录/明细")
        let sibling = try file("中文/同级")
        let other = try file("其他")
        let parent = root + "/中文"
        let child = parent + "/子目录"
        let scope = Scope(roots: [child, root, root], applications: false)
        #expect(FileScanner.scan(scope).entries.count == 5)
        #expect(FileScanner.scan(scope, under: [child]).entries.map(\.path).sorted() == [child, leaf].sorted())
        let result = FileScanner.scan(scope, under: [leaf, parent, child, parent + "/", sibling])
        #expect(result.entries.map(\.path).sorted() == [parent, child, leaf, sibling].sorted())
        #expect(FileScanner.scan(scope, under: [other]).entries.map(\.path) == [other])
        #expect(FileScanner.scan(scope, under: []).entries.isEmpty)
        let missing = FileScanner.scan(scope, under: [root + "/missing"])
        #expect(missing.entries.isEmpty)
        #expect(missing.issues.isEmpty)
    }

    @Test func testIncrementalCaseRenameKeepsOnlyActualNameAndRetainsHardLinks() throws {
        let old = try file("Report")
        let current = root + "/report"
        let other = root + "/Copy"
        let original = try #require(FileScanner.scan(scope).entries.first)
        let resolved = try #require(realpath(old, nil))
        defer { free(resolved) }
        try #require(String(cString: resolved) == old)
        try #require(rename(old, current) == 0)
        try #require(link(current, other) == 0)
        try file("unrelated/leaf")

        let result = FileScanner.scan(scope, under: [old, current, other])
        #expect(result.issues.isEmpty)
        #expect(result.entries.map(\.path).sorted() == [current, other].sorted())
        #expect(Set(result.entries.map(\.inode)).count == 1)
        #expect(!FileScanner.valid(original, in: scope))
        #expect(result.entries.allSatisfy { FileScanner.valid($0, in: scope) })
        #expect(FileScanner.currentPath(other, in: scope) == other)
        #expect(FileScanner.scan(scope, under: [other]).entries.map(\.path) == [other])
        if fm.fileExists(atPath: old) { // A case-insensitive volume resolves both spellings.
            #expect(FileScanner.scan(scope, under: [old]).entries.map(\.path) == [current])
            #expect(FileScanner.currentPath(old, in: scope) == current)
        } else { // On a case-sensitive volume these can even be two real hard links.
            try #require(link(current, old) == 0)
            let both = FileScanner.scan(scope, under: [old, current])
            #expect(both.entries.map(\.path).sorted() == [old, current].sorted())
        }
    }

    @Test func testIncrementalCaseRenameCorrectsParentBeforeCollapsingOverlaps() throws {
        let child = try file("projects/记录.xlsx")
        let actual = root + "/projects"
        let stale = root + "/Projects"
        let oldChild = stale + "/记录.xlsx"
        try file("unrelated/leaf")
        let result = FileScanner.scan(scope, under: [stale, actual, oldChild, child])
        #expect(result.issues.isEmpty)
        #expect(result.entries.map(\.path).sorted() == [actual, child].sorted())
        let item = try #require(result.entries.first { $0.path == child })
        let oldItem = Entry(path: oldChild, device: item.device, inode: item.inode)
        #expect(!FileScanner.valid(oldItem, in: scope))
        if fm.fileExists(atPath: oldChild) {
            #expect(FileScanner.scan(scope, under: [oldChild]).entries.map(\.path) == [child])
            #expect(FileScanner.currentPath(oldChild, in: scope) == child)
        }
    }

    @Test func testCurrentPathRequiresAnAccessibleItemWithinScope() throws {
        let folder = root + "/Folder"
        let child = try file("Folder/Café📑")
        let hidden = try file("Folder/hidden")
        try #require(chflags(hidden, UInt32(UF_HIDDEN)) == 0)
        let excluded = try file("Folder/private/file")
        let other = try file("outside")
        let alias = folder + "/alias"
        try fm.createSymbolicLink(atPath: alias, withDestinationPath: folder)
        let scope = Scope(roots: [folder], exclusions: [folder + "/private"], applications: false)
        #expect(FileScanner.currentPath(folder + "/", in: scope) == folder)
        #expect(FileScanner.currentPath(child, in: scope) == child)
        for path in [other, hidden, excluded, alias, alias + "/Café📑", folder + "/missing", folder + "/../outside"] {
            #expect(FileScanner.currentPath(path, in: scope) == nil)
        }
    }

    @Test func testSymlinkTargetsNeverEnterScansOrPassValidationEvenWithSameIdentity() throws {
        let path = try file("源/子目录/文件")
        let folder = root + "/源"
        let alias = root + "/别名"
        let aliasPath = alias + "/子目录/文件"
        let link = root + "/链接"
        try fm.createSymbolicLink(atPath: alias, withDestinationPath: folder)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: path)
        try fm.createSymbolicLink(atPath: folder + "/循环", withDestinationPath: root)
        let result = FileScanner.scan(scope)
        #expect(result.entries.count == 3)
        #expect(FileScanner.scan(scope, under: [alias, aliasPath, link]).entries.isEmpty)
        let nested = Scope(roots: [alias + "/子目录"], applications: false)
        #expect(FileScanner.scan(nested).entries.isEmpty)
        let source = try #require(result.entries.first { $0.path == path })
        for redirected in [link, aliasPath] {
            let entry = Entry(path: redirected, device: source.device, inode: source.inode)
            #expect(!FileScanner.valid(entry, in: scope))
        }
    }

    @Test func testDeniedDirectoryReportsCoverageAndRecoversWithoutLosingSibling() throws {
        let leaf = try file("受限/index")
        let sibling = try file("可访问")
        let dir = root + "/受限"
        #expect(chmod(dir, 0) == 0)
        defer { _ = chmod(dir, 0o700) }
        let result = FileScanner.scan(scope)
        #expect(result.issues.contains(dir))
        #expect(result.entries.map(\.path) == [sibling])
        #expect(chmod(dir, 0o700) == 0)
        let recovered = FileScanner.scan(scope, under: [dir])
        #expect(recovered.issues.isEmpty)
        #expect(Set(recovered.entries.map(\.path)) == [dir, leaf])
    }

    @Test func testActionRechecksScopeKindAccessAndIdentityButAllowsInPlaceChanges() throws {
        let path = try file("原件")
        let entry = try #require(FileScanner.scan(scope).entries.first)
        #expect(FileScanner.valid(entry, in: scope))
        let excluded = Scope(roots: [root], exclusions: [path], applications: false)
        #expect(!FileScanner.valid(entry, in: excluded))
        #expect(!FileScanner.valid(Entry(path: path, kind: .folder, device: entry.device, inode: entry.inode), in: scope))
        #expect(!FileScanner.valid(Entry(path: path, device: entry.device &+ 1, inode: entry.inode), in: scope))
        #expect(chmod(path, 0) == 0)
        #expect(!FileScanner.valid(entry, in: scope))
        #expect(chmod(path, 0o600) == 0)
        try fm.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: path)
        #expect(FileScanner.valid(entry, in: scope))
        let replacement = try file("替身")
        #expect(rename(replacement, path) == 0)
        #expect(!FileScanner.valid(entry, in: scope))
    }

    @Test func testReportsProgressAndCanCancelWithinOneLargeDirectory() throws {
        for index in 0..<1100 { try file("条目-\(index)") }
        var updates = [Int]()
        let result = FileScanner.scan(scope, progress: { updates.append($0) })
        #expect(result.entries.count == 1100)
        #expect(updates.last == 1100)
        #expect(updates.count > 1)
        #expect(updates == updates.sorted())
        var checks = 0
        let partial = FileScanner.scan(scope, cancelled: { checks += 1; return checks > 20 })
        #expect(partial.entries.count < 1100)
        #expect(FileScanner.scan(scope, cancelled: { true }).entries.isEmpty)
    }
}
