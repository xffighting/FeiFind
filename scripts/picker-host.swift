// macOS 14+: swift scripts/picker-host.swift <mode> (see docs/RELEASING.md)
// Self-test checks presentation/cancellation only. Manual modes require a person
// to observe FeiFind; this process never queries another app or opens a file.
import AppKit
import Darwin

enum Mode: String {
    case selfTest = "--self-test", same = "--same", cross = "--cross", save = "--save"
    case escape = "--escape", focus = "--focus", disable = "--disable", revoke = "--revoke"

    var expectsSelection: Bool { self == .same || self == .cross }
    var hostCancels: Bool { self == .selfTest || expectsSelection }

    var interruption: String? {
        switch self {
        case .escape: return "在飞寻中按一次 Esc"
        case .focus: return "切到其他应用后返回"
        case .disable: return "从飞寻菜单关闭联动后返回"
        case .revoke: return "自行撤销飞寻辅助功能权限后返回"
        case .same, .cross, .save, .selfTest: return nil
        }
    }
}

enum Evidence {
    case waiting, visible, preselected, wrongSelection, changedDirectory, failed

    var rejected: Bool { self == .wrongSelection || self == .changedDirectory || self == .failed }
}

enum TrialResult: String {
    case pass = "PASS", fail = "FAIL", unverified = "UNVERIFIED"
}

func verdict(_ mode: Mode, panel: TrialResult, manual: TrialResult = .unverified) -> TrialResult {
    guard panel == .pass else { return panel }
    return mode == .selfTest ? .pass : manual
}

// Wait longer than PickerBridge's 1.5s preselection budget, from first selection.
func stableForReadback(_ seconds: TimeInterval) -> Bool { seconds >= 2 }

#if TEST_PICKER_HOST_RULES
// No GUI or AX: swift -DTEST_PICKER_HOST_RULES scripts/picker-host.swift --self-test
guard Array(CommandLine.arguments.dropFirst()) == [Mode.selfTest.rawValue] else { exit(2) }
let a = URL(fileURLWithPath: "/private/tmp/A/项目报价.xlsx", isDirectory: false)
let b = URL(fileURLWithPath: "/private/tmp/B/项目报价.xlsx", isDirectory: false)
let selectionChecks = [
    selectionEvidence([], target: b, visible: true) == .visible,
    selectionEvidence([a], target: b, visible: true) == .wrongSelection,
    selectionEvidence([a, b], target: b, visible: true) == .wrongSelection,
    selectionEvidence([b], target: nil, visible: true) == .wrongSelection,
    selectionEvidence([], target: nil, visible: true) == .visible,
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
let interruptions = ["--escape", "--focus", "--disable", "--revoke"]
guard interruptions.allSatisfy({ option in
    guard let mode = Mode(rawValue: option) else { return false }
    return mode.interruption != nil && accepts(mode, .visible, .cancel, byHost: false)
        && !accepts(mode, .visible, .cancel, byHost: true)
        && !accepts(mode, .visible, .OK, byHost: false)
        && !accepts(mode, .preselected, .cancel, byHost: false)
        && !accepts(mode, .wrongSelection, .cancel, byHost: false)
        && !accepts(mode, .changedDirectory, .cancel, byHost: false)
        && !accepts(mode, .failed, .cancel, byHost: false)
}) else {
    print("FAIL: no separate Open interruption path for an unchanged panel and manual cancellation")
    exit(1)
}
guard !stableForReadback(0.75), !stableForReadback(1.5), stableForReadback(2) else {
    print("FAIL: host cancellation can precede the 1.5s preselection budget")
    exit(1)
}
print("PASS: Open interruptions, wrong selection and readback window (no GUI)")
guard verdict(.selfTest, panel: .pass) == .pass,
      [Mode.same, .cross, .save, .escape, .focus, .disable, .revoke].allSatisfy({ mode in
          verdict(mode, panel: .pass) == .unverified
              && verdict(mode, panel: .pass, manual: .fail) == .fail
              && verdict(mode, panel: .pass, manual: .pass) == .pass
              && verdict(mode, panel: .fail, manual: .pass) == .fail
              && verdict(mode, panel: .unverified, manual: .pass) == .unverified
      }) else {
    print("FAIL: panel observations alone cannot establish manual picker evidence")
    exit(1)
}
print("PASS: missing manual evidence cannot pass (no GUI)")
guard panelResult(.escape, .visible, .cancel, byHost: false, seconds: 2) == .unverified,
      panelResult(.save, .visible, .cancel, byHost: false, seconds: 3) == .pass,
      panelResult(.cross, .visible, .cancel, byHost: false, seconds: 4) == .unverified,
      panelResult(.escape, .wrongSelection, .cancel, byHost: false, seconds: 1) == .fail,
      panelResult(.escape, .visible, .OK, byHost: false, seconds: 1) == .fail else {
    print("FAIL: incomplete evidence must not mask a violation or pass as verified")
    exit(1)
}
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

func selectionEvidence(_ urls: [URL], target: URL?, visible: Bool) -> Evidence {
    guard visible else { return .failed }
    if urls.isEmpty { return .visible }
    guard let target, urls == [target] else { return .wrongSelection }
    return .preselected
}

func accepts(_ mode: Mode, _ evidence: Evidence, _ response: NSApplication.ModalResponse, byHost: Bool) -> Bool {
    guard response == .cancel, byHost == mode.hostCancels else { return false }
    switch mode {
    case .selfTest, .save, .escape, .focus, .disable, .revoke: return evidence == .visible
    case .same, .cross: return evidence == .preselected
    }
}

func panelResult(_ mode: Mode, _ evidence: Evidence, _ response: NSApplication.ModalResponse,
                 byHost: Bool, seconds: TimeInterval) -> TrialResult {
    // A manual cancellation before any positive result, or too little time for
    // a negative check, cannot establish that the picker was exercised.
    if response == .cancel, !byHost, evidence == .visible, mode.expectsSelection || seconds < 3 {
        return .unverified
    }
    return accepts(mode, evidence, response, byHost: byHost) ? .pass : .fail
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
    private var selectedSince: TimeInterval?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let saveName = "FeiFind-NoSave"

    init(_ mode: Mode, _ fixture: Fixture) {
        self.mode = mode
        self.fixture = fixture
    }

    // Poll and listen for changes between ticks. Never resolve, stat or log
    // a URL supplied by the panel. Even the right target is wrong in a negative case.
    func panelSelectionDidChange(_ sender: Any?) {
        guard mode != .selfTest, let panel = sender as? NSOpenPanel,
              panel.isVisible, response == nil else { return }
        observeSelection(panel)
    }

    private func observeSelection(_ panel: NSOpenPanel) {
        let target = mode.expectsSelection && evidence != .waiting ? fixture.target : nil
        let state = selectionEvidence(panel.urls, target: target, visible: panel.isVisible)
        if state == .wrongSelection { evidence = .wrongSelection }
        guard evidence == .visible else { return }
        if state == .preselected {
            if selectedSince == nil { selectedSince = now }
        } else if state == .failed || selectedSince != nil { evidence = .failed }
    }

    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) {
        if !mode.hostCancels, evidence == .visible, response == nil,
           (sender as? NSSavePanel)?.isVisible == true, url != fixture.a {
            evidence = .changedDirectory
        }
    }

    func run(from start: URL, save: Bool) async -> TrialResult {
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
            panel.message = "观察至少 3 秒，核对飞寻是否弹出，然后点「取消」。不要保存。"
        } else if let action = mode.interruption {
            panel.message = "先确认飞寻已弹出并聚焦，再\(action)。不要回车或选文件。观察 3 秒后点「取消」。"
        } else if mode.expectsSelection {
            let query = "\(fixture.token.prefix(8)) xmbj"
            panel.message = "请只用飞寻搜索：\(query)。不要手选文件或点击「打开」。"
            print("\(label) query=\(query) target=B/项目报价.xlsx")
        }

        let deadline = now + (mode == .selfTest ? 8 : 120)
        panel.begin { self.response = $0 }
        var shown: TimeInterval?
        var observedFor: TimeInterval = 0
        poll: while response == nil {
            if evidence.rejected { break }
            if now >= deadline {
                evidence = .failed
                print("\(label) timeout")
                break
            }
            if panel.isVisible {
                if shown == nil {
                    shown = now
                    if mode != .selfTest {
                        if let open = panel as? NSOpenPanel { observeSelection(open) }
                        if evidence.rejected { break }
                        if panel.directoryURL != start { evidence = .changedDirectory; break }
                    }
                    evidence = .visible
                }
                // Do not count polling or completion latency after cancellation.
                if let shown { observedFor = now - shown }
                if mode == .selfTest {
                    if observedFor >= 0.5 { break poll }
                } else {
                    if let open = panel as? NSOpenPanel {
                        observeSelection(open)
                        if evidence.rejected { break }
                        if let selectedSince, stableForReadback(now - selectedSince) {
                            evidence = fixture.intact && open.isVisible && open.urls == [fixture.target]
                                ? .preselected : .failed
                            break poll
                        }
                    }
                    if !mode.hostCancels && panel.directoryURL != start { evidence = .changedDirectory }
                    if mode == .save && panel.nameFieldStringValue != saveName { evidence = .failed }
                }
            } else if shown != nil && mode.hostCancels {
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
        guard let response else { print("\(label) no completion"); return .fail }
        print("\(label) observed=\(evidence) cancelled=\(response == .cancel) OK=\(response == .OK) byHost=\(byHost)")
        return panelResult(mode, evidence, response, byHost: byHost, seconds: observedFor)
    }
}

@MainActor func run(_ mode: Mode) async -> TrialResult {
    let fixture = Fixture(mode: mode)
    var result = TrialResult.fail
    if fixture.install() {
        let cases: [(URL, Bool)] = mode == .selfTest
            ? [(fixture.a, false), (fixture.b, false), (fixture.a, true)]
            : [(mode == .same ? fixture.b : fixture.a, mode == .save)]
        for (start, save) in cases {
            result = await Probe(mode, fixture).run(from: start, save: save)
            if result != .pass { break }
        }
    } else { print("Private fixture unavailable") }
    guard fixture.cleanup() else {
        print("Cleanup refused or incomplete: \(fixture.root.lastPathComponent)")
        return .fail
    }
    return result
}

// Only ask after the panel has finished and the private fixture is cleaned up.
// A prompt during the exercise would itself change focus.
@MainActor func confirm(_ mode: Mode) -> TrialResult {
    let alert = NSAlert()
    alert.messageText = "\(mode.rawValue) 宿主面板检查符合，仍需人工核对飞寻"
    if let action = mode.interruption {
        alert.informativeText = "先亲眼确认飞寻联动并聚焦，在任何写入前\(action)。原窗保持在 A、空选、未提交；此后至少 3 秒无重弹、旧操作未生效，最后亲自点了「取消」。未触发请选择「未验证」。"
    } else if mode == .save {
        alert.informativeText = "联动已开启且有权限。保存面板观察至少 3 秒，全程未弹出飞寻，最后亲自点了「取消」。"
    } else {
        alert.informativeText = "只用飞寻选中本次 B 目录的目标文件；飞寻先收起，原面板仍在，未提交。"
    }
    alert.addButton(withTitle: "未验证").keyEquivalent = "\r"
    alert.addButton(withTitle: "不符合")
    alert.addButton(withTitle: "全部符合")
    switch alert.runModal() {
    case .alertThirdButtonReturn: return .pass
    case .alertSecondButtonReturn: return .fail
    default: return .unverified
    }
}

guard CommandLine.arguments.count == 2, let mode = Mode(rawValue: CommandLine.arguments[1]) else {
    print("Usage: swift scripts/picker-host.swift --self-test | --same | --cross | --escape | --focus | --disable | --revoke | --save")
    exit(2)
}
// Bound even a stalled AppKit service; ordinary timeouts cancel and clean up above.
alarm(mode == .selfTest ? 40 : 135)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
    if #available(macOS 14, *) { app.activate() }
    let panel = await run(mode)
    print("\(mode.rawValue) panel=\(panel.rawValue)")
    var manual = TrialResult.unverified
    if mode != .selfTest, panel == .pass {
        alarm(60)
        manual = confirm(mode)
        print("\(mode.rawValue) manual=\(manual.rawValue)")
    }
    let result = verdict(mode, panel: panel, manual: manual)
    print("\(mode.rawValue) host=\(result.rawValue)")
    exit(result == .pass ? 0 : (result == .unverified ? 3 : 1))
}
app.run()
#endif
