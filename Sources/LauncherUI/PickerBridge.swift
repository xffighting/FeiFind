import AppKit
import FinderCore

final class PickerTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var active: Bool { lock.withLock { !cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

// Owned by the main actor. A user request supersedes a pending poll, but a
// timer tick must never supersede a selection or enqueue more polls behind it.
final class PickerWork {
    private var pending: (host: pid_t, picking: Bool, ticket: PickerTicket)?

    private var pauses = Set<Notification.Name>()
    var paused: Bool { !pauses.isEmpty }

    func observe(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification:
            pauses.insert(name)
            keepOnly(host: nil)
        case NSWorkspace.screensDidWakeNotification:
            pauses.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification:
            pauses.remove(NSWorkspace.sessionDidResignActiveNotification)
        default: break
        }
    }

    func start(host: pid_t, picking: Bool) -> PickerTicket? {
        guard !paused else { return nil }
        if let pending {
            guard picking && !pending.picking else { return nil }
            pending.ticket.cancel()
        }
        let ticket = PickerTicket()
        pending = (host, picking, ticket)
        return ticket
    }

    func keepOnly(host: pid_t?) {
        guard let pending, pending.host != host else { return }
        pending.ticket.cancel()
        self.pending = nil
    }

    func finish(_ ticket: PickerTicket) -> Bool {
        guard pending?.ticket === ticket else { return false }
        pending = nil
        return ticket.active
    }
}

enum PickerPolicy {
    static func probe(enabled: Bool, trusted: Bool, host: pid_t, own: pid_t) -> Bool {
        enabled && trusted && host > 0 && host != own
    }

    static func admits(role: String, identifier: String, action: String, browser: Bool,
                       nested: Bool, directoriesOnly: Bool) -> Bool {
        ["AXWindow", "AXSheet"].contains(role) && identifier == "open-panel" && browser &&
        !nested && !directoriesOnly && ["打开", "開啟", "打開", "上传", "上傳", "Open", "Upload"].contains(action)
    }
}

struct PickerIdentity<Element: Equatable>: Equatable {
    let host: pid_t
    let parent: Element
    let panel: Element
}

struct PickerSessions<Element: Equatable> {
    typealias ID = PickerIdentity<Element>
    private(set) var active: ID?
    private var dismissed: [ID] = []

    mutating func begin(_ id: ID) -> Bool {
        guard active == nil, !dismissed.contains(id) else { return false }
        active = id
        return true
    }

    mutating func end() {
        guard let active else { return }
        dismissed.append(active)
        if dismissed.count > 32 { dismissed.removeFirst() }
        self.active = nil
    }
}

enum PickerHandoff {
    enum Destination { case file(URL), navigate(URL), unavailable }

    // Deliberately no open, key event, clipboard or submit operation. Lookup and
    // navigation may take time, so prior checks do not authorize a later write.
    static func run(_ target: URL, current: () -> Bool, valid: () -> Bool,
                    locate: (URL) -> Destination, navigate: (URL) -> Bool,
                    select: (URL) -> Bool, readback: () -> [URL]) -> Bool {
        guard target.isFileURL, current(), valid() else { return false }
        var destination = locate(target)
        if case .navigate(let parent) = destination {
            guard parent == target.deletingLastPathComponent(), valid(), current(),
                  navigate(parent), current(), valid() else { return false }
            destination = locate(target)
        }
        guard case .file(let url) = destination, url == target, valid(), current(),
              select(target), current(), valid(), readback() == [target] else { return false }
        return valid() && current()
    }
}

@MainActor public final class PickerBridge {
    private let queue = DispatchQueue(label: "FeiFind.picker", qos: .userInitiated)
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var work = PickerWork()
    private var sessions = PickerSessions<AXUIElement>()
    private let panel = PickerPanel()
    private var preferences = Preferences()
    private var snapshot = Search([])

    public init() {
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.onPick = { [weak self] in self?.pick($0) }
    }

    public func update(snapshot: Search, preferences: Preferences) {
        guard preferences.pickerEnabled == true else { stop(); return }
        if self.preferences.scope != preferences.scope { dismiss() }
        self.preferences = preferences
        self.snapshot = snapshot
        if timer != nil {
            panel.refresh(snapshot: snapshot, preferences: preferences)
            return
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didDeactivateApplicationNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.work.observe(name)
                    if self.work.paused || name == NSWorkspace.didDeactivateApplicationNotification { self.dismiss() }
                }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer?.tolerance = 0.06
    }

    public func dismiss() {
        work.keepOnly(host: nil)
        guard sessions.active != nil else { return }
        sessions.end()
        panel.hide()
    }

    public func stop() {
        dismiss()
        timer?.invalidate(); timer = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        work = PickerWork()
        sessions = PickerSessions()
        snapshot = Search([])
        preferences = Preferences()
    }

    private func foreground() -> NSRunningApplication? {
        guard timer != nil, !work.paused, NSApp.modalWindow == nil, AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication,
              PickerPolicy.probe(enabled: preferences.pickerEnabled == true, trusted: true,
                                 host: app.processIdentifier, own: getpid()) else { return nil }
        return app
    }

    private nonisolated static func adapter(_ host: pid_t, ticket: PickerTicket,
                                             timeout: Duration) -> PickerAX<NativePickerIO> {
        let io = NativePickerIO(timeout: timeout) {
            ticket.active && NSWorkspace.shared.frontmostApplication?.processIdentifier == host
        }
        return PickerAX(io: io, host: host, live: { io.available && AXIsProcessTrusted() })
    }

    private func poll() {
        guard let host = foreground()?.processIdentifier else { dismiss(); return }
        if let active = sessions.active, active.host != host { dismiss() }
        work.keepOnly(host: host)
        guard let ticket = work.start(host: host, picking: false) else { return }
        queue.async { [weak self] in
            let id = Self.adapter(host, ticket: ticket, timeout: .milliseconds(280)).detect()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.work.finish(ticket) else { return }
                guard let id, let app = self.foreground(), app.processIdentifier == host else {
                    self.dismiss(); return
                }
                if self.sessions.active != id { self.dismiss() }
                guard !self.panel.isVisible, self.sessions.begin(id) else { return }
                self.panel.show(host: app.localizedName ?? "当前应用", snapshot: self.snapshot,
                                preferences: self.preferences)
            }
        }
    }

    private func pick(_ entry: Entry) {
        guard let id = sessions.active, foreground()?.processIdentifier == id.host,
              let ticket = work.start(host: id.host, picking: true) else { dismiss(); return }
        let scope = preferences.scope
        queue.async { [weak self] in
            let adapter = Self.adapter(id.host, ticket: ticket, timeout: .milliseconds(1500))
            let outcome = PickerOutcome.run(pick: { adapter.pick(entry.url, in: id, valid: $0) },
                                            valid: { FileScanner.validForPicker(entry, in: scope) }) {
                // The write adapter may have exhausted its budget. Probe only; never retry the write.
                let probe = Self.adapter(id.host, ticket: ticket, timeout: .milliseconds(280))
                return probe.detect() == id && probe.live()
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.work.finish(ticket), self.sessions.active == id else { return }
                guard case .failed(let reason) = outcome, self.foreground()?.processIdentifier == id.host else {
                    self.dismiss(); return
                }
                self.panel.failed(reason)
            }
        }
    }
}

enum PickerOutcome: Equatable, Sendable {
    enum Failure: Equatable, Sendable { case invalidOriginal, unconfirmed }
    case selected, expired, failed(Failure)

    static func run(pick: (() -> Bool) -> Bool, valid: @escaping () -> Bool, current: () -> Bool) -> Self {
        // A later successful check cannot undo an earlier rejection of the original.
        var rejected = false
        let selected = pick {
            if !valid() { rejected = true }
            return !rejected
        }
        if selected && !rejected { return .selected }
        guard current() else { return .expired }
        return .failed(!rejected && valid() ? .unconfirmed : .invalidOriginal)
    }
}
