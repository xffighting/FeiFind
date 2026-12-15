import Foundation
import Darwin

public struct Preferences: Codable, Equatable, Sendable {
    public var scope = Scope()
    public var alternateKey = false
    /// Only an explicit true enables the picker; older preferences omit this key.
    public var pickerEnabled: Bool?
    public var favorites: Set<String> = []
    public struct Visit: Codable, Equatable, Sendable {
        let count: Int
        let last: Date
    }
    public var history: [String: Visit] = [:]
    public init() {}
    public mutating func record(_ path: String) {
        history[path] = Visit(count: min(10000, history[path]?.count ?? 0) + 1, last: Date())
        if history.count > 500, let oldest = history.min(by: { $0.value.last < $1.value.last }) {
            history[oldest.key] = nil
        }
    }
}

package enum PickerSetting {
    // Revocation takes effect even if the write fails. Never skip an equal-value
    // retry: the persisted setting may still be on. Opt-in requires a saved choice.
    package static func setEnabled(_ enabled: Bool, current: Preferences, apply: (Preferences) -> Void,
                                   save: (Preferences) throws -> Void) throws {
        var next = current
        next.pickerEnabled = enabled
        if !enabled { apply(next) }
        try save(next)
        if enabled { apply(next) }
    }

    package static let retryTitle = "重试保存关闭设置"
    package static let disableWarning = """
    本次已关闭联动，但设置未保存。重启飞寻后联动可能恢复。

    请检查磁盘空间和写入权限，然后在飞寻菜单栏中选择「\(retryTitle)」。也可在「系统设置 → 隐私与安全性 → 辅助功能」中关闭飞寻，撤销权限。
    """

    package static func searchHint(registered: Bool, keyName: String) -> String {
        registered ? "按 \(keyName) 搜索" : "从菜单栏的飞寻图标选择「打开飞寻」进行搜索"
    }
}

// One immutable row per path. Native byte searches avoid converting strings on each keystroke.
private struct Row: Sendable {
    let item: Entry
    let data: [UInt8] // folded path, then optional NUL-delimited pinyin keys
    let nameStart: Int
    let pathEnd: Int
    let mask: UInt64

    init(_ item: Entry, full: inout [UInt8], initials: inout [UInt8]) {
        self.item = item
        var bytes = Array(item.path.lowercased().precomposedStringWithCanonicalMapping.utf8)
        let start = (bytes.lastIndex(of: 47) ?? -1) + 1
        nameStart = start; pathEnd = bytes.count
        let converted = bytes.withUnsafeBufferPointer {
            Pinyin.shared.keys(for: UnsafeBufferPointer(rebasing: $0[start...]), full: &full, initials: &initials)
        }
        if converted {
            bytes.append(0); bytes.append(contentsOf: full)
            bytes.append(0); bytes.append(contentsOf: initials)
        }
        data = bytes
        mask = Self.fingerprint(bytes)
    }

    // False positives are fine: a missing bit proves a token cannot occur.
    static func fingerprint(_ bytes: [UInt8]) -> UInt64 {
        var bits: UInt64 = 0
        for byte in bytes { bits |= 1 &<< UInt64(byte) }
        return bits
    }

    func score(_ words: [[UInt8]], literal: [UInt8]) -> Int? {
        data.withUnsafeBufferPointer { raw -> Int? in
            guard let base = raw.baseAddress else { return nil }
            let name = base + nameStart, size = pathEnd - nameStart
            if size == literal.count && !literal.isEmpty && memcmp(name, literal, size) == 0 { return 100_000_000 }
            var value = 0
            for word in words {
                let n = word.count
                if let pos = memmem(name, size, word, n) {
                    value += pos == UnsafeMutableRawPointer(mutating: name) ? 600 : 500
                } else if raw.count > pathEnd && memmem(base + pathEnd, raw.count - pathEnd, word, n) != nil {
                    value += 300
                } else if memmem(base, pathEnd, word, n) != nil {
                    value += 100
                } else { return nil }
            }
            return value
        }
    }
}

// Swift Character can combine a slash with a leading combining mark in the
// next component. Compare the bytes first, retaining canonical equivalence.
private func starts(_ path: String, with prefix: String) -> Bool {
    if path.utf8.starts(with: prefix.utf8) { return true }
    // All prefixes end in '/'. Match the canonical folder first, then the
    // separator byte, which need not be a standalone Character.
    let folder = prefix.dropLast()
    return path.hasPrefix(folder) && path.dropFirst(folder.count).utf8.first == 47
}

struct PathBatch {
    private let exact: Set<String>
    private var prefixes = [String]()
    init(_ paths: Set<String>) {
        exact = paths
        for prefix in paths.map({ $0 + "/" }).sorted() {
            if let last = prefixes.last, starts(prefix, with: last) { continue }
            prefixes.append(prefix)
        }
    }
    func contains(_ path: String) -> Bool {
        if exact.contains(path) { return true }
        var lo = 0, hi = prefixes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if prefixes[mid] <= path { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 && starts(path, with: prefixes[lo - 1])
    }
}

public struct Search: Sendable {
    private var rows: [Row] = []
    public var count: Int { rows.count }
    public var entries: [Entry] { rows.map(\.item) }
    public init(_ entries: [Entry], cancelled: () -> Bool = { false }) {
        if !append(entries, cancelled: cancelled) { rows = [] }
    }
    private mutating func append(_ items: [Entry], cancelled: () -> Bool) -> Bool {
        rows.reserveCapacity(rows.count + items.count)
        var full = [UInt8](), initials = [UInt8]()
        for (i, item) in items.enumerated() {
            if i % 512 == 0 && cancelled() { return false }
            rows.append(Row(item, full: &full, initials: &initials))
        }
        return true
    }

    @discardableResult
    public mutating func replace(_ paths: [String], with items: [Entry], in scope: Scope? = nil,
                                 cancelled: () -> Bool = { false }) -> Bool {
        reconcile(paths, with: items, in: scope, cancelled: cancelled) != nil
    }

    mutating func reconcile(_ paths: [String], with items: [Entry], in scope: Scope?,
                            cancelled: () -> Bool) -> PathBatch? {
        var changed = Set(paths)
        if let scope, !items.isEmpty {
            // APFS can send just one spelling of a case-only rename. Include
            // the resolved starts, then look for the old entry, not every link.
            for path in paths {
                if cancelled() { return nil }
                if let actual = FileScanner.currentPath(path, in: scope) { changed.insert(actual) }
            }
            var roots = [UInt64: Entry]()
            for (i, item) in items.enumerated() {
                if i % 512 == 0 && cancelled() { return nil }
                if changed.contains(item.path) { roots[item.inode] = item }
            }
            if !roots.isEmpty {
                for (i, row) in rows.enumerated() {
                    if i % 512 == 0 && cancelled() { return nil }
                    let old = row.item
                    if let fresh = roots[old.inode], old.device == fresh.device, old.path != fresh.path,
                       !changed.contains(old.path), !FileScanner.valid(old, in: scope) {
                        changed.insert(old.path)
                    }
                }
            }
        }
        let batch = PathBatch(changed)
        var next = Search([])
        next.rows.reserveCapacity(rows.count + items.count)
        for (i, row) in rows.enumerated() {
            if i % 512 == 0 && cancelled() { return nil }
            if !batch.contains(row.item.path) { next.rows.append(row) }
        }
        guard next.append(items, cancelled: cancelled), !cancelled() else { return nil }
        self = next
        return batch
    }

    private struct Hit {
        let entry: Entry
        let score: Int
        let recency: Date
        static func better(_ a: Hit, _ b: Hit) -> Bool {
            if a.score != b.score { return a.score > b.score }
            if a.recency != b.recency { return a.recency > b.recency }
            return a.entry.path < b.entry.path
        }
    }

    public func results(_ query: Query, _ prefs: Preferences = Preferences(), limit: Int = 150,
                        cancelled: () -> Bool = { false }) -> [Entry] {
        guard limit > 0 else { return [] }
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().precomposedStringWithCanonicalMapping
        guard !text.utf8.contains(0), text.utf8.count <= 4096 else { return [] }
        let words = text.split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
        let literal = Array(text.utf8)
        let mask = words.reduce(UInt64(0)) { $0 | Row.fingerprint($1) }
        let idle = words.isEmpty && query.kind == nil && query.since == nil && query.folder == nil
        if idle && prefs.history.isEmpty && prefs.favorites.isEmpty { return [] }
        let folder = query.folder.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var best = [Hit]()
        for (i, row) in rows.enumerated() {
            if i % 512 == 0 && cancelled() { return [] }
            guard row.mask & mask == mask else { continue }
            let item = row.item
            if let kind = query.kind, item.kind != kind { continue }
            if let since = query.since, item.modified < since { continue }
            if let folder, !starts(item.path, with: folder) { continue }
            guard let match = row.score(words, literal: literal) else { continue }
            let favorite = !prefs.favorites.isEmpty && prefs.favorites.contains(item.path)
            let visit = prefs.history.isEmpty ? nil : prefs.history[item.path]
            if idle && !favorite && visit == nil { continue }
            let score = match + (favorite ? 60 : 0) + min(visit?.count ?? 0, 35)
            let hit = Hit(entry: item, score: score, recency: visit?.last ?? item.modified)
            if best.count >= limit && !Hit.better(hit, best[limit - 1]) { continue }
            best.append(hit)
            if best.count == limit || best.count - limit >= 256 {
                best.sort(by: Hit.better); best.removeLast(best.count - limit)
            }
        }
        return best.sorted(by: Hit.better).prefix(limit).map(\.entry)
    }
}
