import Testing
import Foundation
import Darwin
@testable import FinderCore

struct IndexTests {
    private static func canonical(_ url: URL) -> String? {
        guard let path = realpath(url.path, nil) else { return nil }
        defer { free(path) }; return String(cString: path)
    }
    class Fixture {
        let dir = URL(fileURLWithPath: "/private/tmp/FeiFind-index-" + UUID().uuidString, isDirectory: true)
        var files: URL { dir.appendingPathComponent("文稿") }
        var scope: Scope { Scope(roots: [files.path], applications: false) }
        var store: Storage { Storage(dir.appendingPathComponent("data")) }
        init() throws { try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true) }
        deinit {
            if dir.path.hasPrefix("/private/tmp/FeiFind-index-"), IndexTests.canonical(dir) == dir.path {
                try? FileManager.default.removeItem(at: dir)
            }
        }
    }

    @Test func privateCacheAndCorruption() throws {
        let f = try Fixture(), s = f.store
        var p = Preferences(); p.scope = f.scope; p.record("sample"); p.favorites = ["sample"]
        try s.save(p); #expect(try s.preferences() == p)
        let item = Entry(path: f.files.path + "/候选", modified: Date(timeIntervalSince1970: 100))
        try s.cache([item], scope: f.scope)
        #expect(try s.cached(f.scope) == [item]); #expect(try s.cached(Scope()) == nil)
        for (url, mode) in [(s.directory, 0o700), (s.config, 0o600), (s.index, 0o600)] {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attrs[.posixPermissions] as? Int == mode)
        }
        try Data("broken".utf8).write(to: s.index)
        #expect(throws: (any Error).self) { try s.cached(f.scope) }
        try s.cache([], scope: f.scope); #expect(try s.cached(f.scope) == [])
        let link = f.dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.files)
        #expect(throws: (any Error).self) { try Storage(link).save(p) }
    }

    @Test func subtreeAndScopeUpdates() {
        let a = Entry(path: "/r/a", kind: .folder), samePrefix = Entry(path: "/r/aa/x")
        var search = Search([a, Entry(path: "/r/a/x"), samePrefix])
        search.replace([a.path], with: [])
        #expect(search.entries == [samePrefix])
        search.replace(["/r"], with: [])
        #expect(search.count == 0)
    }

    @Test func combiningMarkAtComponentStart() {
        let child = Entry(path: "/r/a/\u{301}note"), neighbor = Entry(path: "/r/aa/other")
        var search = Search([child, neighbor])
        #expect(search.results(Query(folder: "/r/a")) == [child])
        search.replace(["/r/a"], with: [])
        #expect(search.entries == [neighbor])
    }

    @Test func canonicalFolderWithLeadingMark() {
        let child = Entry(path: "/r/e\u{301}/\u{301}note")
        var search = Search([child])
        #expect(search.results(Query(folder: "/r/é")) == [child])
        search.replace(["/r/é"], with: [])
        #expect(search.count == 0)
    }

    @Test func transientCancellationDuringAppend() {
        let original = Entry(path: "/r/a")
        var search = Search([original]), checks = 0
        let published = search.replace([original.path], with: [Entry(path: "/r/b")], cancelled: {
            checks += 1; return checks == 2
        })
        #expect(!published)
        #expect(search.entries == [original])
    }

    @Test func oneSidedCaseRenamePreservesHardLinks() throws {
        let f = try Fixture(), old = f.files.appendingPathComponent("Report"), new = f.files.appendingPathComponent("report")
        let link = f.files.appendingPathComponent("Copy")
        try Data().write(to: old)
        try FileManager.default.linkItem(at: old, to: link)
        let before = FileScanner.scan(f.scope).entries
        try #require(Self.canonical(old) == f.files.path + "/Report")
        try #require(new.path == f.files.path + "/report" && Self.canonical(f.files) == f.files.path)
        try #require(rename(old.path, new.path) == 0)
        var search = Search(before)
        let fresh = FileScanner.scan(f.scope, under: [new.path]).entries
        search.replace([new.path], with: fresh, in: f.scope)
        #expect(search.entries.map(\.name).sorted() == ["Copy", "report"])
        if FileScanner.currentPath(old.path, in: f.scope) == new.path {
            search.replace([old.path], with: FileScanner.scan(f.scope, under: [old.path]).entries, in: f.scope)
            #expect(search.entries.map(\.name).sorted() == ["Copy", "report"])
        }
    }

    @Test func cancelledBatchLeavesSnapshotIntact() {
        let entries = (0..<2100).map { Entry(path: "/r/a/\($0)") }
        var search = Search(entries), checks = 0
        search.replace(["/r/a"], with: [], cancelled: { checks += 1; return checks >= 2 })
        #expect(checks >= 2)
        #expect(search.count == entries.count)
    }

    @MainActor @Test func continuousIndexAndRestart() async throws {
        let f = try Fixture(), store = f.store
        let index = FileIndex(storage: store)
        defer { index.stop() }
        func waitFor(_ predicate: () -> Bool) async throws {
            let end = Date().addingTimeInterval(10)
            while !predicate() && Date() < end { try await Task.sleep(for: .milliseconds(40)) }
            try #require(predicate())
        }
        try Data("bad".utf8).write(to: f.files.appendingPathComponent("前期"))
        try store.cache([], scope: f.scope); try Data([0]).write(to: store.index)
        index.start(f.scope); try await waitFor { index.ready && index.snapshot.count == 1 }
        #expect(index.watching)
        let one = f.files.appendingPathComponent("A.txt"), two = f.files.appendingPathComponent("B.txt")
        let sub = f.files.appendingPathComponent("子目录"), moved = sub.appendingPathComponent("B.txt")
        try Data().write(to: one)
        try await waitFor { index.snapshot.entries.contains { $0.path == one.path } }
        let old = try #require(index.snapshot.entries.first { $0.path == one.path })
        try #require(Self.canonical(one) == f.files.path + "/A.txt")
        try FileManager.default.moveItem(at: one, to: two)
        #expect(!FileScanner.valid(old, in: f.scope))
        try await waitFor { index.snapshot.count == 2 && index.snapshot.entries.contains { $0.path == two.path } }
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try #require(Self.canonical(two) == f.files.path + "/B.txt")
        try FileManager.default.moveItem(at: two, to: moved)
        try await waitFor { index.snapshot.count == 3 && index.snapshot.entries.contains { $0.path == moved.path } }
        try #require(Self.canonical(moved) == f.files.path + "/子目录/B.txt")
        try FileManager.default.removeItem(at: moved)
        try await waitFor { index.snapshot.count == 2 && !index.snapshot.entries.contains { $0.name == "B.txt" } }
        index.start(f.scope, rebuild: true)
        try await waitFor { index.ready && index.snapshot.count == 2 }
        index.stop()
        let restored = FileIndex(storage: store); defer { restored.stop() }
        restored.start(f.scope); try await waitFor { restored.ready && restored.snapshot.count == 2 }
        restored.start(Scope(roots: [], applications: false)); #expect(restored.snapshot.count == 0)
        try await waitFor { restored.ready }
    }

    @MainActor @Test func latestQueryWins() async throws {
        let query = QueryRunner(), search = Search([Entry(path: "/a"), Entry(path: "/b")])
        var calls = [String]()
        for letter in ["a", "b"] {
            query.run(Query(text: letter), in: search, preferences: Preferences()) { hits in calls += hits.map(\.name) }
        }
        let end = Date().addingTimeInterval(3)
        while calls.isEmpty && Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(calls == ["b"])
    }
}
