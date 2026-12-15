import AppKit
import Carbon.HIToolbox
import FinderCore

/// Run only when explicitly requested. Never search the user's home, post keys
/// to other apps, use the general pasteboard, or open a document in this mode.
@MainActor final class Smoke {
    let root = URL(fileURLWithPath: "/private/tmp/FeiFind-Smoke-" + UUID().uuidString, isDirectory: true)
    var storage: Storage { Storage(root.appendingPathComponent("Data")) }
    var files: URL { root.appendingPathComponent("Fixtures") }
    var sample: URL { files.appendingPathComponent("候选名片.txt") }
    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: false)
        try Data("FeiFind".utf8).write(to: sample)
        var p = Preferences(); p.scope = Scope(roots: [files.path], applications: false)
        try storage.save(p)
    }
    func cleanup() {
        guard let actual = realpath(root.path, nil) else { return }
        defer { free(actual) }
        if root.path.hasPrefix("/private/tmp/FeiFind-Smoke-"), String(cString: actual) == root.path {
            try? FileManager.default.removeItem(at: root)
        }
    }
    private func dispatch() -> Bool {
        var event: EventRef?
        guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(), 0, &event) == noErr,
              let event else { return false }
        defer { ReleaseEvent(event) }
        var id = GlobalKey.identifier
        return SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                 MemoryLayout<EventHotKeyID>.size, &id) == noErr &&
            SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr
    }
    func run(_ app: AppDelegate) async -> Bool {
        func until(_ check: () -> Bool) async -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + 8
            while !check() && ProcessInfo.processInfo.systemUptime < end { try? await Task.sleep(for: .milliseconds(5)) }
            return check()
        }
        guard await until({ app.index.ready }), app.index.snapshot.count == 1, app.index.watching else { print("fixture_index_failed"); return false }
        guard let saved = try? storage.preferences() else { print("fixture_settings_failed"); return false }
        let primary = !saved.alternateKey
        let isolated = !app.key.registered
        if isolated {
            guard ProcessInfo.processInfo.environment["FEIFIND_SMOKE_ISOLATED_KEYS"] == "1",
                  !app.key.register(alternate: false), app.key.conflict,
                  !app.key.register(alternate: true), app.key.conflict,
                  app.key.register(alternate: false, isolated: true) else { print("automatic_hotkey_failed"); return false }
            print("standard_hotkeys=occupied smoke_only=ctrl_option_shift_cmd_F18")
        } else { print("option_space=\(primary)") }
        let conflict = GlobalKey()
        let blocked = !conflict.register(alternate: !primary, isolated: isolated) && conflict.conflict
        conflict.stop()
        print("duplicate_blocked=\(blocked)")
        let start = ProcessInfo.processInfo.systemUptime
        guard dispatch(), await until({ app.launcher.isReady }) else { print("focus_failed"); return false }
        print(String(format: "carbon_dispatch_to_focus_ms=%.2f", (ProcessInfo.processInfo.systemUptime - start) * 1000))
        app.launcher.submit("hxmp")
        guard await until({ app.lastHits.first?.path == self.sample.path }), let entry = app.lastHits.first,
              app.launcher.onValidate?(entry) == true else { print("query_failed"); return false }
        app.launcher.onFavorite?(entry)
        guard (try? storage.preferences().favorites.contains(sample.path)) == true,
              dispatch(), !app.launcher.isVisible else { print("favorite_or_hide_failed"); return false }
        var warm = [Double]()
        for _ in 0..<5 {
            let start = ProcessInfo.processInfo.systemUptime
            guard dispatch(), await until({ app.launcher.isReady }) else { print("warm_focus_failed"); return false }
            warm.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            guard dispatch(), !app.launcher.isVisible else { print("warm_hide_failed"); return false }
        }
        print(String(format: "warm_focus_median_ms=%.2f", warm.sorted()[2]))
        app.key.stop()
        let released = conflict.register(alternate: !primary, isolated: isolated)
        conflict.stop()
        print("pinyin_hit=true private_favorite=true hidden=true released=\(released)")
        return blocked && released
    }
}
