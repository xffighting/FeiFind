import Foundation
import FinderCore
import Darwin

// Opt-in acceptance probe. Only counts and ranks go to stdout; never print user paths.
let env = ProcessInfo.processInfo.environment
guard let target = env["FEIFIND_TARGET"], let sync = env["FEIFIND_SYNC"],
      let shortcut = env["FEIFIND_ALIAS"], let terms = env["FEIFIND_TERMS"], !terms.isEmpty,
      [target, sync, shortcut].allSatisfy({ $0.hasPrefix(NSHomeDirectory() + "/") }) else {
    print("Set FEIFIND_TARGET, FEIFIND_SYNC, FEIFIND_ALIAS under home, and FEIFIND_TERMS separated by |."); exit(2)
}
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func ms(_ start: Double) -> String { String(format: "%.1f", (now() - start) * 1000) }
let scope = Scope()
let start = now()
let scanned = FileScanner.scan(scope)
print("scan_ms=\(ms(start)) entries=\(scanned.entries.count) issues=\(scanned.issues.count)")
let build = now()
let search = Search(scanned.entries)
print("keys_ms=\(ms(build)) total_ms=\(ms(start)) apps=\(scanned.entries.lazy.filter { $0.kind == .app }.count)")
let synced = scanned.entries.filter { $0.path.hasPrefix(sync + "/") && $0.kind == .file }
let alias = shortcut + "/"
let aliases = scanned.entries.lazy.filter { $0.path.hasPrefix(alias) }.count
var found = 0
for i in 0..<min(3, synced.count) {
    let item = synced[i * synced.count / 3]
    if search.results(Query(text: item.name, folder: sync)).contains(item) && FileScanner.valid(item, in: scope) { found += 1 }
}
print("sync_files=\(synced.count) sync_checked=\(found)/3 duplicate_alias_entries=\(aliases)")
let name = (target as NSString).lastPathComponent
let queries = [name] + terms.split(separator: "|").map(String.init)
let ranks = queries.map { q in (search.results(Query(text: q)).firstIndex { $0.path == target } ?? -1) + 1 }
let valid = scanned.entries.first { $0.path == target }.map { FileScanner.valid($0, in: scope) } ?? false
print("target_ranks=\(ranks) valid=\(valid)")
var times = [Double](), checksum = 0
for _ in 0..<6 {
    for q in queries + ["xlsx", "报", "pdf", "a", "2026", "sj", "合同", "docx", "报价 xlsx", "jpg", "png", "efghijk", "下载"] {
        let t = now(); checksum += search.results(Query(text: q)).count; times.append((now() - t) * 1000)
    }
}
times.sort()
print(String(format: "queries=%d hits=%d p50_ms=%.2f p95_ms=%.2f max_ms=%.2f", times.count, checksum, times[times.count / 2], times[times.count * 95 / 100 - 1], times.last!))
var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
print("search_peak_mib=\(usage.ru_maxrss / 1048576)")
if !valid || ranks.contains(0) || aliases != 0 || found != 3 { exit(1) }

func verifyChanges() -> Bool {
    for path in [target, (target as NSString).deletingLastPathComponent] {
        let t = now()
        var copy = search
        let changes = FileScanner.scan(scope, under: [path])
        guard changes.issues.isEmpty, copy.replace([path], with: changes.entries, in: scope) else { return false }
        print("refresh_items=\(changes.entries.count) refresh_ms=\(ms(t))")
        guard copy.results(Query(text: name)).filter({ $0.path == target }).count == 1 else { return false }
    }
    return true
}

func verifyRestart() throws -> Bool {
    let dir = URL(fileURLWithPath: "/private/tmp/FeiFind-Probe-" + UUID().uuidString, isDirectory: true)
    guard mkdir(dir.path, 0o700) == 0 else { return false }
    defer {
        if let actual = realpath(dir.path, nil) {
            defer { free(actual) }
            if dir.path.hasPrefix("/private/tmp/FeiFind-Probe-"), String(cString: actual) == dir.path {
                try? FileManager.default.removeItem(at: dir)
            }
        }
    }
    let store = Storage(dir), write = now()
    try store.cache(search.entries, scope: scope)
    let bytes = try dir.appendingPathComponent("index.v1").resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    print("cache_write_ms=\(ms(write)) cache_mib=\(bytes / 1048576)")
    let reload = now()
    guard let items = try store.cached(scope) else { return false }
    let restored = Search(items)
    print("cache_to_ready_ms=\(ms(reload)) recovered_count=\(restored.count)")
    return restored.count == search.count && restored.results(Query(text: name)).contains { $0.path == target }
}
if !verifyChanges() || (try? verifyRestart()) != true { print("refresh_or_reload_failed"); exit(1) }
