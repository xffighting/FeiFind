import AppKit

// Only the foreground application is a lookup root. A system panel may expose
// descendants hosted by another process; never search all processes/windows.
protocol PickerIO {
    associatedtype Element: Equatable
    func application(_ pid: pid_t) -> Element
    func read(_ element: Element, _ key: String) -> Any?
    func writable(_ element: Element, _ key: String) -> Bool
    func set(_ element: Element, _ key: String, _ value: Any) -> Bool
}

final class NativePickerIO: PickerIO {
    private let deadline: ContinuousClock.Instant
    private let live: () -> Bool
    private var remaining = 2400
    private var failed = false

    init(timeout: Duration, live: @escaping () -> Bool) {
        deadline = .now + timeout
        self.live = live
    }

    var available: Bool { !failed && .now < deadline && live() }
    func application(_ pid: pid_t) -> AXUIElement { AXUIElementCreateApplication(pid) }

    private func prepare(_ element: AXUIElement) -> Bool {
        remaining -= 1
        guard remaining >= 0, available, AXUIElementSetMessagingTimeout(element, 0.08) == .success else {
            failed = true
            return false
        }
        return true
    }

    func read(_ element: AXUIElement, _ key: String) -> Any? {
        guard prepare(element) else { return nil }
        let error: AXError
        if ["AXChildren", "AXSheets", "AXRows", "AXSelectedRows", "AXSelectedChildren"].contains(key) {
            // Never materialize an entire folder of arbitrary size, or use a
            // truncated collection as evidence of a unique selection.
            var values: CFArray?
            let limit = key == "AXRows" || key == "AXChildren" ? 256 : 8
            error = AXUIElementCopyAttributeValues(element, key as CFString, 0, limit + 1, &values)
            if error == .success, let values {
                let items = values as [AnyObject]
                guard items.count <= limit, items.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else {
                    failed = true
                    return nil
                }
                return items
            }
        } else {
            var value: CFTypeRef?
            error = AXUIElementCopyAttributeValue(element, key as CFString, &value)
            if error == .success, let value {
                if ["AXFocusedWindow", "AXParent", "AXDefaultButton", "AXCancelButton"].contains(key),
                   CFGetTypeID(value) != AXUIElementGetTypeID() { failed = true; return nil }
                return value
            }
        }
        if error != .attributeUnsupported && error != .noValue { failed = true }
        return nil
    }

    func writable(_ element: AXUIElement, _ key: String) -> Bool {
        var flag: DarwinBoolean = false
        return prepare(element) && AXUIElementIsAttributeSettable(element, key as CFString, &flag) == .success && flag.boolValue
    }

    func set(_ element: AXUIElement, _ key: String, _ value: Any) -> Bool {
        guard ["AXDocument", "AXSelectedRows", "AXSelectedChildren"].contains(key),
              prepare(element), AXIsProcessTrusted(), available else { return false }
        return AXUIElementSetAttributeValue(element, key as CFString, value as CFTypeRef) == .success
    }
}

struct PickerAX<IO: PickerIO> {
    typealias Element = IO.Element
    typealias ID = PickerIdentity<Element>
    let io: IO
    let host: pid_t
    let live: () -> Bool

    private func role(_ element: Element) -> String { io.read(element, "AXRole") as? String ?? "" }
    private func identifier(_ element: Element) -> String { io.read(element, "AXIdentifier") as? String ?? "" }
    private func children(_ element: Element, _ key: String = "AXChildren") -> [Element] {
        io.read(element, key) as? [Element] ?? []
    }

    private func focused() -> ID? {
        guard live(), let window = io.read(io.application(host), "AXFocusedWindow") as? Element else { return nil }
        if role(window) == "AXSheet" {
            guard let parent = io.read(window, "AXParent") as? Element, role(parent) == "AXWindow",
                  children(parent, "AXSheets") == [window] else { return nil }
            return ID(host: host, parent: parent, panel: window)
        }
        guard role(window) == "AXWindow" else { return nil }
        let sheets = children(window, "AXSheets")
        if sheets.isEmpty { return ID(host: host, parent: window, panel: window) }
        guard sheets.count == 1, let sheet = sheets.first, role(sheet) == "AXSheet",
              io.read(sheet, "AXParent") as? Element == window else { return nil }
        return ID(host: host, parent: window, panel: sheet)
    }

    // Follow structural containers only. Never read text fields, window titles,
    // row labels or sidebar items. A file browser can initially be empty.
    private func browser(_ panel: Element) -> Element? {
        var result: Element?
        var budget = 96
        func walk(_ node: Element, depth: Int, fileArea: Bool) -> Bool {
            budget -= 1
            guard budget >= 0, depth <= 12 else { return false }
            let kind = role(node)
            if ["AXSheet", "AXDialog", "AXWindow"].contains(kind) { return false }
            guard ["AXGroup", "AXSplitGroup", "AXScrollArea", "AXBrowser", "AXOutline", "AXTable",
                   "AXList", "AXGrid", "AXLayoutArea", "AXUnknown"].contains(kind) else { return true }
            let id = identifier(node).lowercased()
            if id.contains("sidebar") || io.read(node, "AXSubrole") as? String == "AXSourceList" { return true }
            // Neither a split-view position nor a substring (e.g. "profile")
            // identifies a file view. Reject multiple plausible views up front.
            let area = fileArea || kind == "AXBrowser" ||
                ["files", "filelist", "file-list", "filebrowser", "file-browser", "fileview", "file-view", "iconview"].contains(id)
            if ["AXOutline", "AXTable", "AXList", "AXGrid"].contains(kind) {
                if area {
                    guard result == nil else { return false }
                    result = node
                }
                return true
            }
            for child in children(node) where !walk(child, depth: depth + 1, fileArea: area) { return false }
            return true
        }
        for child in children(panel) where !walk(child, depth: 1, fileArea: false) { return nil }
        return result
    }

    func detect() -> ID? {
        guard let id = focused(), identifier(id.panel) == "open-panel",
              children(id.panel, "AXSheets").isEmpty,
              let button = io.read(id.panel, "AXDefaultButton") as? Element, role(button) == "AXButton",
              let cancel = io.read(id.panel, "AXCancelButton") as? Element, role(cancel) == "AXButton", button != cancel,
              let action = io.read(button, "AXTitle") as? String,
              PickerPolicy.admits(role: role(id.panel), identifier: identifier(id.panel), action: action,
                                  browser: browser(id.panel) != nil, nested: false,
                                  directoriesOnly: io.read(id.panel, "AXCanChooseFiles") as? Bool == false),
              focused() == id, live() else { return nil }
        return id
    }

    private func localURL(_ value: Any?) -> URL? {
        let url = value as? URL ?? (value as? String).flatMap { URL(string: $0) }
        guard let url, url.isFileURL, url.baseURL == nil, url.host?.isEmpty != false,
              url.query == nil, url.fragment == nil, url.path.hasPrefix("/") else { return nil }
        return url
    }

    private enum Evidence: Equatable { case absent, local(URL), invalid }

    private func rowURL(_ row: Element) -> Evidence {
        // An URL may be on the row, the name cell, or both. None may disagree.
        var result: URL?
        for node in [row] + children(row) {
            guard let raw = io.read(node, "AXURL") else { continue }
            guard let url = localURL(raw), result == nil || result == url else { return .invalid }
            result = url
        }
        return result.map(Evidence.local) ?? .absent
    }

    private func selectable(_ row: Element) -> Bool {
        ["AXRow", "AXCell", "AXImage", "AXButton", "AXGroup"].contains(role(row)) &&
            io.read(row, "AXEnabled") as? Bool == true
    }

    private struct Match: Equatable {
        let list: Element
        let row: Element
        let selection: String
    }

    private func match(_ target: URL, _ panel: Element) -> Match? {
        guard let list = browser(panel) else { return nil }
        var match: Match?
        let rows = io.read(list, "AXRows") as? [Element]
        let selection = rows == nil ? "AXSelectedChildren" : "AXSelectedRows"
        for row in rows ?? children(list) {
            let evidence = rowURL(row)
            guard evidence != .invalid else { return nil }
            guard evidence == .local(target) else { continue }
            guard match == nil, selectable(row),
                  io.read(list, selection) as? [Element] != nil, io.writable(list, selection) else { return nil }
            match = Match(list: list, row: row, selection: selection)
        }
        return match
    }

    func pick(_ target: URL, in id: ID, valid: () -> Bool) -> Bool {
        var found: Match?
        var originalDirectory = Evidence.absent
        var fileDirectory = Evidence.absent
        func current() -> Bool { detect() == id && live() }
        func directory() -> Evidence {
            guard let document = io.read(id.panel, "AXDocument") else { return .absent }
            guard document is String, let url = localURL(document), url.hasDirectoryPath else { return .invalid }
            return .local(url)
        }
        return PickerHandoff.run(target, current: current, valid: valid, locate: { url in
            let parent = url.deletingLastPathComponent()
            fileDirectory = directory()
            guard fileDirectory != .invalid else { return .unavailable }
            if case .local(let dir) = fileDirectory, dir != parent {
                guard io.writable(id.panel, "AXDocument") else { return .unavailable }
                originalDirectory = fileDirectory
                return .navigate(parent)
            }
            found = match(url, id.panel)
            return found == nil ? .unavailable : .file(url)
        }, navigate: { dir in
            guard valid(), current(), io.writable(id.panel, "AXDocument"),
                  directory() == originalDirectory, focused() == id, live(),
                  io.set(id.panel, "AXDocument", dir.absoluteString) else { return false }
            return directory() == .local(dir)
        }, select: { url in
            // A full scan can outlive the first match. Recheck both the file
            // and the exact row just before writing; AX is not transactional.
            guard let found, valid(), current(), match(url, id.panel) == found,
                  valid(), selectable(found.row), rowURL(found.row) == .local(url),
                  directory() == fileDirectory, focused() == id, live() else { return false }
            return io.set(found.list, found.selection, [found.row])
        }, readback: {
            guard let found, match(target, id.panel) == found else { return [] }
            let selected = children(found.list, found.selection)
            guard selected == [found.row], let row = selected.first, selectable(row),
                  case .local(let actual) = rowURL(row), actual == target, directory() == fileDirectory,
                  children(found.list, found.selection) == selected, live() else { return [] }
            return [actual]
        })
    }
}
