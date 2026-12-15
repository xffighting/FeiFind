// macOS 14+: swift scripts/picker-host.swift --self-test | --same | --cross | --save
// Self-test checks presentation/cancellation only. Manual modes require a person
// to observe FeiFind; this process never queries another app or opens a file.
import AppKit
import Darwin

enum Mode: String {
    case selfTest = "--self-test", same = "--same", cross = "--cross", save = "--save"
}

enum Evidence {
    case waiting, visible, preselected, failed
}

#if TEST_PICKER_HOST_RULES
// No GUI or AX: swift -DTEST_PICKER_HOST_RULES scripts/picker-host.swift --self-test
guard Array(CommandLine.arguments.dropFirst()) == [Mode.selfTest.rawValue] else { exit(2) }
let a = URL(fileURLWithPath: "/private/tmp/A/项目报价.xlsx", isDirectory: false)
let b = URL(fileURLWithPath: "/private/tmp/B/项目报价.xlsx", isDirectory: false)
let selectionChecks = [
    selectionEvidence([], target: b, visible: true) == .visible,
    selectionEvidence([a], target: b, visible: true) == .failed,
    selectionEvidence([a, b], target: b, visible: true) == .failed,
    selectionEvidence([b], target: b, visible: false) == .failed,
    selectionEvidence([b], target: b, visible: true) == .preselected
]
let completionChecks = [Mode.selfTest, .same, .cross, .save].allSatisfy { mode in
    let expected: Evidence = mode == .same || mode == .cross ? .preselected : .visible
    let automatic = mode != .save
    return accepts(mode, expected, .cancel, byHost: automatic)
        && !accepts(mode, expected, .cancel, byHost: !automatic)
        && !accepts(mode, expected, .OK, byHost: automatic)
        && !accepts(mode, .waiting, .cancel, byHost: automatic)
        && !accepts(mode, .failed, .cancel, byHost: automatic)
        && (expected == .visible || !accepts(mode, .visible, .cancel, byHost: automatic))
}
guard selectionChecks.allSatisfy({ $0 }) && completionChecks else {
    print("FAIL: panel selection or completion rules")
    exit(1)
}
print("PASS: panel selection and completion rules (no GUI)")
let sample = Fixture(mode: .selfTest)
let valid = sample.install() && sample.intact && sample.a != sample.b
    && sample.target.deletingLastPathComponent() == sample.b
    && sample.target.lastPathComponent == "项目报价.xlsx"
guard sample.cleanup(), valid, !FileManager.default.fileExists(atPath: sample.root.path) else {
    print("FAIL: private A/B fixture lifecycle")
    exit(1)
}
print("PASS: private A/B fixture lifecycle (no GUI)")
#endif

func selectionEvidence(_ urls: [URL], target: URL, visible: Bool) -> Evidence {
    guard visible else { return .failed }
    if urls.isEmpty { return .visible }
    return urls == [target] ? .preselected : .failed
}

func accepts(_ mode: Mode, _ evidence: Evidence, _ response: NSApplication.ModalResponse, byHost: Bool) -> Bool {
    guard response == .cancel, byHost == (mode != .save) else { return false }
    switch mode {
    case .selfTest, .save: return evidence == .visible
    case .same, .cross: return evidence == .preselected
    }
}

final class Fixture {
    let token = UUID().uuidString
    let root: URL
    var a: URL { root.appendingPathComponent("A", isDirectory: true) }
    var b: URL { root.appendingPathComponent("B", isDirectory: true) }
    var target: URL { b.appendingPathComponent("项目报价.xlsx", isDirectory: false) }

    init(mode: Mode) {
        // Default FeiFind scope includes non-hidden files in the user's home.
        let base = mode == .selfTest ? "/private/tmp" : NSHomeDirectory()
        root = URL(fileURLWithPath: base, isDirectory: true)
            .appendingPathComponent("FeiFind-Picker-" + token, isDirectory: true)
    }

    // Pin each ancestor until cleanup. Only remove what this invocation created;
    // never traverse siblings or recursively remove an unexpected directory entry.
    private struct Item {
        let parent: Int32
        let fd: Int32
        let url: URL
        let directory: Bool

        var intact: Bool {
            var actual = stat(), original = stat()
            guard let path = realpath(url.path, nil) else { return false }
            defer { free(path) }
            guard String(cString: path) == url.path,
                  fstat(fd, &original) == 0,
                  fstatat(parent, url.lastPathComponent, &actual, AT_SYMLINK_NOFOLLOW) == 0,
                  actual.st_dev == original.st_dev, actual.st_ino == original.st_ino,
                  actual.st_uid == geteuid(), actual.st_mode & 0o7777 == (directory ? 0o700 : 0o600)
            else { return false }
            return directory ? actual.st_mode & S_IFMT == S_IFDIR
                : actual.st_mode & S_IFMT == S_IFREG && actual.st_nlink == 1 && actual.st_size == 0
        }
    }

    private var baseFD: Int32 = -1
    private var items: [Item] = []

    private func create(_ url: URL, in parent: Int32, directory: Bool = true) -> Int32? {
        let name = url.lastPathComponent
        if directory && mkdirat(parent, name, 0o700) != 0 { return nil }
        let flags = O_NOFOLLOW | O_CLOEXEC | (directory ? O_RDONLY | O_DIRECTORY : O_CREAT | O_EXCL | O_WRONLY)
        let fd = openat(parent, name, flags, 0o600)
        guard fd >= 0 else { return nil }
        let item = Item(parent: parent, fd: fd, url: url, directory: directory)
        items.append(item)
        return item.intact ? fd : nil
    }

    func install() -> Bool {
        baseFD = open(root.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard baseFD >= 0, let rootFD = create(root, in: baseFD),
              create(a, in: rootFD) != nil, let bFD = create(b, in: rootFD),
              create(target, in: bFD, directory: false) != nil else { return false }
        return intact
    }

    var intact: Bool { items.count == 4 && items.allSatisfy(\.intact) }

    func cleanup() -> Bool {
        defer {
            for item in items { close(item.fd) }
            if baseFD >= 0 { close(baseFD) }
        }
        guard items.allSatisfy(\.intact) else { return false }
        for item in items.reversed() {
            guard item.intact,
                  unlinkat(item.parent, item.url.lastPathComponent, item.directory ? AT_REMOVEDIR : 0) == 0
            else { return false }
        }
        return true
    }
}

#if !TEST_PICKER_HOST_RULES
@MainActor final class Probe: NSObject, NSOpenSavePanelDelegate {
    let mode: Mode
    let fixture: Fixture
    private var response: NSApplication.ModalResponse?
    private var evidence = Evidence.waiting
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let saveName = "FeiFind-NoSave"

    init(_ mode: Mode, _ fixture: Fixture) {
        self.mode = mode
        self.fixture = fixture
    }

    // Catch even a short-lived wrong selection between polling ticks. Never
    // resolve, stat or log a URL supplied by the panel.
    func panelSelectionDidChange(_ sender: Any?) {
        guard mode == .same || mode == .cross, let panel = sender as? NSOpenPanel,
              panel.isVisible, response == nil else { return }
        if selectionEvidence(panel.urls, target: fixture.target, visible: true) == .failed {
            evidence = .failed
        }
    }

    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) {
        if mode == .save, evidence == .visible, response == nil, url != fixture.a {
            evidence = .failed
        }
    }

    func run(from start: URL, save: Bool) async -> Bool {
        let panel: NSSavePanel
        if save {
            panel = NSSavePanel()
            panel.nameFieldStringValue = saveName
        } else {
            let open = NSOpenPanel()
            open.canChooseFiles = true
            open.canChooseDirectories = false
            open.allowsMultipleSelection = false
            open.resolvesAliases = false
            panel = open
        }
        panel.canCreateDirectories = false
        panel.directoryURL = start
        panel.delegate = self
        let label = (save ? "save" : "open") + "-" + start.lastPathComponent
        if mode == .save {
            panel.message = "确认飞寻没有弹出后，请点「取消」。不要保存。"
        } else if mode != .selfTest {
            let query = "\(fixture.token.prefix(8)) xmbj"
            panel.message = "请只用飞寻搜索：\(query)。不要手选文件或点击「打开」。"
            print("\(label) query=\(query) target=B/项目报价.xlsx")
        }

        let deadline = now + (mode == .selfTest ? 8 : 120)
        panel.begin { self.response = $0 }
        var shown: TimeInterval?
        var selectedSince: TimeInterval?
        poll: while response == nil {
            if now >= deadline || evidence == .failed {
                evidence = .failed
                print("\(label) \(now >= deadline ? "timeout" : "invalid selection or panel state")")
                break
            }
            if panel.isVisible {
                if shown == nil {
                    shown = now
                    evidence = .visible
                    if mode != .selfTest && (panel.directoryURL != start || (panel as? NSOpenPanel)?.urls.isEmpty == false) {
                        evidence = .failed
                        continue
                    }
                }
                switch mode {
                case .selfTest:
                    if let shown, now - shown >= 0.5 { break poll }
                case .save:
                    // Only the human observer can tell whether FeiFind appeared.
                    if panel.directoryURL != start || panel.nameFieldStringValue != saveName {
                        evidence = .failed
                    }
                case .same, .cross:
                    guard let open = panel as? NSOpenPanel else { return false }
                    let state = selectionEvidence(open.urls, target: fixture.target, visible: open.isVisible)
                    if state == .preselected {
                        if selectedSince == nil { selectedSince = now }
                        // Allow the caller to finish its own readback before cancelling.
                        if let selectedSince, now - selectedSince >= 0.75 {
                            evidence = fixture.intact && open.isVisible && open.urls == [fixture.target]
                                ? .preselected : .failed
                            break poll
                        }
                    } else if state == .failed || selectedSince != nil {
                        evidence = .failed
                    }
                }
            } else if shown != nil && mode != .save {
                evidence = .failed
            }
            try? await Task.sleep(for: .milliseconds(80))
        }

        let byHost = response == nil
        if byHost {
            panel.cancel(nil)
            let end = now + 3
            while response == nil && now < end { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard let response else { print("\(label) no completion"); return false }
        print("\(label) observed=\(evidence) cancelled=\(response == .cancel) OK=\(response == .OK)")
        return accepts(mode, evidence, response, byHost: byHost)
    }
}

@MainActor func run(_ mode: Mode) async -> Bool {
    let fixture = Fixture(mode: mode)
    let installed = fixture.install()
    var passed = installed
    if installed {
        let cases: [(URL, Bool)] = mode == .selfTest
            ? [(fixture.a, false), (fixture.b, false), (fixture.a, true)]
            : [(mode == .same ? fixture.b : fixture.a, mode == .save)]
        for (start, save) in cases {
            guard await Probe(mode, fixture).run(from: start, save: save) else {
                passed = false
                break
            }
        }
    } else { print("Private fixture unavailable") }
    guard fixture.cleanup() else {
        print("Cleanup refused or incomplete: \(fixture.root.lastPathComponent)")
        return false
    }
    return passed
}

guard CommandLine.arguments.count == 2, let mode = Mode(rawValue: CommandLine.arguments[1]) else {
    print("Usage: swift scripts/picker-host.swift --self-test | --same | --cross | --save")
    exit(2)
}
// Bound even a stalled AppKit service; ordinary timeouts cancel and clean up above.
alarm(mode == .selfTest ? 40 : 135)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
    if #available(macOS 14, *) { app.activate() }
    let passed = await run(mode)
    print("\(mode.rawValue) host=\(passed ? "PASS" : "FAIL")")
    exit(passed ? 0 : 1)
}
app.run()
#endif
