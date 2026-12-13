import Foundation

private final class Ticket: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func cancel() { lock.withLock { stopped = true } }
    func cancelled() -> Bool { lock.withLock { stopped } }
}

@MainActor public final class QueryRunner {
    private let queue = DispatchQueue(label: "local.feifind.search", qos: .userInitiated)
    private var previous = Ticket()
    public init() {}
    public func cancel() { previous.cancel() }
    public func run(_ query: Query, in snapshot: Search, preferences: Preferences,
                    completion: @escaping @MainActor ([Entry]) -> Void) {
        cancel()
        let current = Ticket(); previous = current
        queue.async {
            guard !current.cancelled() else { return }
            let rows = snapshot.results(query, preferences, cancelled: current.cancelled)
            DispatchQueue.main.async { if !current.cancelled() { completion(rows) } }
        }
    }
}

@MainActor public final class FileIndex {
    private let storage: Storage
    private let worker = DispatchQueue(label: "local.feifind.scan", qos: .utility)
    private let watcher = Watcher()
    private var ticket = Ticket()
    private var scope = Scope()
    private var pending: Set<String> = []
    private var rescan = false, busy = false, dirty = false
    private var delayed: DispatchWorkItem?
    private var flush: DispatchWorkItem?
    public private(set) var snapshot = Search([])
    public private(set) var issues = [String]()
    public private(set) var ready = false, watching = false
    public private(set) var status = "准备索引"
    public private(set) var cacheFailure = false
    public var onUpdate: (() -> Void)?
    public var onStatus: (() -> Void)?
    public init(storage: Storage) { self.storage = storage }

    public func start(_ scope: Scope, rebuild: Bool = false) {
        stop()
        let t = Ticket(); ticket = t
        self.scope = scope
        snapshot = Search([]); issues = []; cacheFailure = false
        let roots = scope.roots + (scope.applications ? Scope.appRoots : [])
        watching = watcher.start(roots.filter { FileScanner.allows($0, in: scope) }) { [weak self] paths in
            guard let self, !t.cancelled() else { return }
            guard let paths else { self.rescan = true; self.schedule(); return }
            self.worker.async {
                guard !t.cancelled() else { return }
                let allowed = paths.filter { FileScanner.allows($0, in: scope) }
                guard !allowed.isEmpty else { return }
                DispatchQueue.main.async { if !t.cancelled() { self.refresh(allowed) } }
            }
        }
        busy = true; status = rebuild ? "正在重建" : "正在读取索引"; onUpdate?(); onStatus?()
        let store = storage
        worker.async { [weak self] in
            if !rebuild && !t.cancelled() {
                do {
                    if let entries = try store.cached(scope), !t.cancelled() {
                        let cached = Search(entries, cancelled: t.cancelled)
                        DispatchQueue.main.async { [weak self] in
                            guard let self, !t.cancelled() else { return }
                            self.snapshot = cached; self.status = "缓存可搜 · 正在核对"; self.onStatus?(); self.onUpdate?()
                        }
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        if !t.cancelled() { self?.status = "缓存不可用 · 自动重建"; self?.onStatus?() }
                    }
                }
            }
        }
        scan(nil)
    }
    public func stop() {
        ticket.cancel(); watcher.stop(); delayed?.cancel(); flush?.cancel()
        delayed = nil; flush = nil; pending.removeAll(); rescan = false; dirty = false
        ready = false; busy = false; watching = false
    }
    public func refresh(_ paths: [String]) {
        guard !ticket.cancelled() else { return }
        pending.formUnion(paths); schedule()
    }
    private func schedule() {
        guard !busy, delayed == nil, rescan || !pending.isEmpty else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.delayed = nil
            let full = self.rescan || self.pending.count > 2000
            let batch = Array(self.pending); self.pending.removeAll(); self.rescan = false
            if full { self.start(self.scope, rebuild: true) } else { self.scan(batch) }
        }
        delayed = item; DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }
    private func scan(_ paths: [String]?) {
        busy = true
        let t = ticket, scope = self.scope, base = snapshot, previousIssues = issues
        worker.async { [weak self] in
            guard !t.cancelled() else { return }
            let result = FileScanner.scan(scope, under: paths, progress: { n in
                guard paths == nil && n.isMultiple(of: 4096) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, !t.cancelled() else { return }
                    self.status = "正在核对 · \(n) 项"; self.onStatus?()
                }
            }, cancelled: t.cancelled)
            guard !t.cancelled() else { return }
            let updated: Search, issues: [String]
            if let paths {
                var copy = base
                guard let batch = copy.reconcile(paths, with: result.entries, in: scope, cancelled: t.cancelled) else { return }
                updated = copy
                issues = previousIssues.filter { !batch.contains($0) } + result.issues
            } else {
                updated = Search(result.entries, cancelled: t.cancelled); issues = result.issues
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !t.cancelled() else { return }
                self.snapshot = updated; self.issues = issues; self.ready = true; self.busy = false
                self.status = self.watching ? "实时更新" : "未监听 · 请手动重扫"
                self.onStatus?(); self.onUpdate?(); self.schedule()
                self.persist(initial: paths == nil)
            }
        }
    }
    // Batch disk writes; a short session may leave an older snapshot, always reconciled on launch.
    private func persist(initial: Bool) {
        dirty = true
        guard flush == nil else { return }
        let t = ticket, store = storage, scope = self.scope
        let item = DispatchWorkItem { [weak self] in
            guard let self, !t.cancelled() else { return }
            self.flush = nil
            guard self.dirty else { return }
            self.dirty = false
            let state = self.snapshot
            self.worker.async { [weak self] in
                guard !t.cancelled() else { return }
                let success = (try? store.cache(state.entries, scope: scope)) != nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, !t.cancelled() else { return }
                    self.cacheFailure = !success; self.onStatus?()
                }
            }
        }
        flush = item; DispatchQueue.main.asyncAfter(deadline: .now() + (initial ? 0 : 60), execute: item)
    }
}
