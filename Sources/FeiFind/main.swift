import AppKit
import FinderCore
import LauncherUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let key = GlobalKey()
    let launcher = Launcher()
    let index: FileIndex
    private let storage: Storage
    private let smoke: Smoke?
    private let runner = QueryRunner()
    private var picker: PickerBridge?
    private var pickerDisablePending = false
    private var preferences = Preferences()
    private var query = Query()
    private var statusItem: NSStatusItem?
    private(set) var lastHits = [Entry]()
    private var keyName: String { preferences.alternateKey ? "⌃⌥ 空格" : "⌥ 空格" }
    private var otherKeyName: String { preferences.alternateKey ? "⌥ 空格" : "⌃⌥ 空格" }

    init(smoke: Smoke?) {
        self.smoke = smoke
        storage = smoke?.storage ?? Storage()
        index = FileIndex(storage: storage)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { preferences = try storage.preferences() }
        catch {
            if smoke != nil { exit(1) }
            inform("无法读取飞寻设置", "为避免忽略排除项，未开始扫描。请检查个人资源库内 Application Support/FeiFind 的权限与 preferences.json，备份后修复，再启动飞寻。")
            NSApp.terminate(nil); return
        }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "folder.badge.magnifyingglass", accessibilityDescription: "飞寻")
        if status.button?.image == nil { status.button?.title = "飞寻" }
        status.menu = NSMenu(); status.menu?.delegate = self
        statusItem = status
        key.pressed = { [weak self] in
            guard let self, NSApp.modalWindow == nil else { return }
            if self.launcher.isVisible && NSApp.isActive { self.launcher.hide() } else { self.show() }
        }
        registerShortcut()
        launcher.onSettings = { [weak self] in self?.statusItem?.button?.performClick(nil) }
        launcher.onQuery = { [weak self] q in self?.query = q; self?.search() }
        launcher.onValidate = { [weak self] entry in
            guard let self else { return false }
            if FileScanner.valid(entry, in: self.preferences.scope) { return true }
            self.index.refresh([entry.path]); return false
        }
        launcher.onFavorite = { [weak self] entry in
            self?.change { p in if !p.favorites.insert(entry.path).inserted { p.favorites.remove(entry.path) } }
        }
        launcher.onOpen = { [weak self] entry in self?.change { $0.record(entry.path) } }
        index.onUpdate = { [weak self] in
            guard let self else { return }
            if self.launcher.isVisible { self.search() }
            self.picker?.update(snapshot: self.index.snapshot, preferences: self.preferences)
        }
        index.onStatus = { [weak self] in self?.updateStatus() }
        index.start(preferences.scope)
        if let smoke {
            Task { @MainActor in
                let success = await smoke.run(self)
                self.stop(); smoke.cleanup(); exit(success ? 0 : 1)
            }
        } else {
            if !key.registered { conflictNotice() }
            show()
            configurePicker()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if statusItem != nil, NSApp.modalWindow == nil { show() }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { stop() }
    private func stop() { picker?.stop(); picker = nil; runner.cancel(); key.stop(); index.stop(); launcher.hide() }
    @objc private func show() { picker?.dismiss(); updateStatus(); launcher.show() }
    private func search() {
        let total = index.snapshot.count
        runner.run(query, in: index.snapshot, preferences: preferences) { [weak self] hits in
            guard let self else { return }
            self.lastHits = hits
            self.launcher.display(hits, favorites: self.preferences.favorites, total: total)
        }
    }
    private func updateStatus() {
        var text = index.status
        if !index.issues.isEmpty { text += " · \(index.issues.count) 处未覆盖" }
        if index.cacheFailure { text += " · 缓存写入失败" }
        if key.registered {
            text += usedFallback ? " · \(otherKeyName) 不可用，已改用 \(keyName)" : " · \(keyName) 唤出"
        } else { text += " · 快捷键不可用，请用菜单栏" }
        statusItem?.button?.toolTip = "飞寻 · \(text)"
        launcher.setStatus(text)
    }

    private func savePreferences(_ next: Preferences) throws {
        try storage.save(next)
        pickerDisablePending = false // Every successful write includes the picker setting.
    }

    @discardableResult private func change(_ edit: (inout Preferences) -> Void) -> Bool {
        var next = preferences; edit(&next)
        guard next != preferences else { return true }
        do { try savePreferences(next) } catch {
            inform("未保存更改", "请检查飞寻数据目录的写入权限和剩余空间。")
            return false
        }
        let changedScope = preferences.scope != next.scope
        preferences = next
        if changedScope {
            picker?.dismiss()
            runner.cancel(); lastHits = []; launcher.hide(); index.start(next.scope, rebuild: true)
        } else if launcher.isVisible { search() }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult func add(_ title: String, _ action: Selector? = nil, to target: NSMenu? = nil) -> NSMenuItem {
            let item = (target ?? menu).addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }
        add("打开飞寻　\(key.registered ? keyName : "快捷键不可用")", #selector(show))
        add("\(index.status) · \(index.snapshot.count.formatted()) 项")
        if index.cacheFailure { add("缓存写入失败 · 请检查磁盘和权限") }
        if !index.issues.isEmpty { add("查看未覆盖的 \(index.issues.count) 处…", #selector(issues)) }
        add("重新扫描并重建索引", #selector(rebuild))
        menu.addItem(.separator())
        for (exclude, title, paths) in [(false, "搜索目录", preferences.scope.roots), (true, "排除目录", preferences.scope.exclusions)] {
            let submenu = NSMenu()
            add(title).submenu = submenu
            add(exclude ? "添加排除目录…" : "添加搜索目录…", #selector(addFolder(_:)), to: submenu).tag = exclude ? 1 : 0
            if !paths.isEmpty { submenu.addItem(.separator()); add("单击从此列表移除，不删除文件", to: submenu) }
            for path in paths {
                let label = path == NSHomeDirectory() ? "个人主目录（~）" : (path as NSString).abbreviatingWithTildeInPath
                let item = add(label, #selector(removeFolder(_:)), to: submenu)
                item.representedObject = path; item.tag = exclude ? 1 : 0; item.toolTip = path
            }
        }
        add("收录系统与公共应用", #selector(toggleApps)).state = preferences.scope.applications ? .on : .off
        let enabled = preferences.pickerEnabled == true
        add("选文件时自动弹出（试用）", #selector(togglePicker)).state = enabled ? .on : .off
        if pickerDisablePending { add(PickerSetting.retryTitle, #selector(retryPickerDisable)) }
        if enabled && !AXIsProcessTrusted() { add("等待辅助功能权限 · 查看说明…", #selector(pickerHelp)) }
        add("改用 \(otherKeyName)", #selector(changeKey))
        if !key.registered { add("重试注册 \(keyName)", #selector(retryKey)) }
        add("清除最近打开记录…", #selector(clearHistory))
        menu.addItem(.separator())
        add("使用帮助与隐私…", #selector(help))
        add("退出飞寻", #selector(quit)).keyEquivalent = "q"
    }

    @objc private func addFolder(_ sender: NSMenuItem) {
        let dialog = NSOpenPanel()
        dialog.canCreateDirectories = false; dialog.canChooseFiles = false; dialog.canChooseDirectories = true
        dialog.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        dialog.message = "选取主目录中的本地文件夹。隐藏项、资源库、缓存和符号链接不纳入搜索。"
        dialog.prompt = sender.tag == 1 ? "排除" : "收录"
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        let path = url.path
        guard FileScanner.allows(path, in: Scope(applications: false)),
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else {
            inform("无法选取这个位置", "请选取个人主目录或其中可收录的本地文件夹。")
            return
        }
        change { p in
            if sender.tag == 1 {
                if !p.scope.exclusions.contains(path) { p.scope.exclusions.append(path) }
            } else if !p.scope.roots.contains(path) { p.scope.roots.append(path) }
        }
    }
    @objc private func removeFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        change { p in
            if sender.tag == 1 { p.scope.exclusions.removeAll { $0 == path } }
            else { p.scope.roots.removeAll { $0 == path } }
        }
    }
    @objc private func toggleApps() { change { $0.scope.applications.toggle() } }
    private func configurePicker() {
        guard smoke == nil, preferences.pickerEnabled == true else { picker?.stop(); picker = nil; return }
        if picker == nil { picker = PickerBridge() }
        picker?.update(snapshot: index.snapshot, preferences: preferences)
    }

    @discardableResult private func setPickerEnabled(_ enabled: Bool) -> Bool {
        do {
            try PickerSetting.setEnabled(enabled, current: preferences, apply: { next in
                preferences = next
                configurePicker()
            }, save: savePreferences)
            return true
        } catch {
            if enabled {
                inform("未开启联动", "无法保存设置，请检查飞寻数据目录的写入权限和剩余空间。")
            } else {
                pickerDisablePending = true
                inform("未保存关闭设置", PickerSetting.disableWarning)
            }
            return false
        }
    }

    @objc private func retryPickerDisable() {
        if pickerDisablePending { setPickerEnabled(false) }
    }

    @objc private func togglePicker() {
        if preferences.pickerEnabled == true { setPickerEnabled(false); return }
        let alert = NSAlert()
        alert.messageText = "在系统「打开」窗口中使用飞寻？"
        alert.informativeText = "普通搜索不需要辅助功能权限。此权限可让应用查看和操作其他应用的界面。开启后，飞寻检查前台窗口结构，在兼容的打开面板中尝试预选文件，不读取聊天记录或自动提交。\n\n选中变化可能通知对方应用。请核对后自行确认；无法预选时请手动拖入。可在菜单栏关闭联动，在系统设置中撤销权限。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "开启联动")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn,
              setPickerEnabled(true), !AXIsProcessTrusted() else { return }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private var searchHint: String { PickerSetting.searchHint(registered: key.registered, keyName: keyName) }
    @objc private func pickerHelp() {
        inform("尚未获得辅助功能权限", "如需联动，请在系统设置 → 隐私与安全性 → 辅助功能中允许飞寻，必要时重新启动飞寻。否则可关闭联动，仍可\(searchHint)，然后手动拖入「打开」窗口。")
    }
    private var usedFallback = false
    private func registerShortcut(switchKey: Bool = false) {
        let preferred = switchKey ? !preferences.alternateKey : preferences.alternateKey
        usedFallback = !key.register(alternate: preferred)
        let selected = usedFallback ? !preferred : preferred
        if usedFallback && !key.register(alternate: selected) { usedFallback = false; updateStatus(); return }
        if selected != preferences.alternateKey && !change({ $0.alternateKey = selected }) {
            // Keep the registered key usable for this session even if the settings disk is full.
            preferences.alternateKey = selected
        }
        updateStatus()
    }
    @objc func changeKey() {
        registerShortcut(switchKey: true)
        if !key.registered { conflictNotice() }
        else if usedFallback { inform("\(otherKeyName) 不可用", "已保留 \(keyName)，不影响其他应用的快捷键。") }
    }
    @objc private func retryKey() {
        registerShortcut()
        if !key.registered { conflictNotice() }
    }
    private func conflictNotice() {
        inform("\(keyName) 注册失败", "可能已有其他应用使用这个快捷键。请点击菜单栏的飞寻图标打开搜索，或选「改用 \(otherKeyName)」。")
    }
    @objc private func issues() {
        let paths = index.issues.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "这些位置未能收录"
        alert.informativeText = "可能已移动或没有访问权限。可在系统设置 → 隐私与安全性 → 文件与文件夹中允许所需目录，然后重新扫描。"
        let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 155))
        view.hasVerticalScroller = true
        let list = NSTextView(frame: view.bounds)
        list.isEditable = false; list.string = paths; list.font = .systemFont(ofSize: 12)
        view.documentView = list; alert.accessoryView = view
        alert.addButton(withTitle: "关闭"); alert.addButton(withTitle: "重新扫描")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { rebuild() }
    }
    @objc private func clearHistory() {
        let alert = NSAlert(); alert.messageText = "清除飞寻的打开记录？"
        alert.informativeText = "清除最近打开列表和常用排序，不影响收藏或原文件。"
        alert.addButton(withTitle: "清除"); alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { change { $0.history.removeAll() } }
    }
    @objc private func rebuild() { index.start(preferences.scope, rebuild: true) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func help() {
        inform("飞寻 · 本地文件搜索", "\(searchHint)。可用文件名、路径片段、拼音或首字母，空格组合多个条件。默认搜索个人主目录，跳过隐藏项、资源库、缓存、链接和未下载文件。\n\n↑ ↓ 选择，回车打开，⌘ 回车定位，⌘ Y 预览，⌘ C 复制文件，⌥⌘ C 复制路径。右键收藏或共享，Esc 收起。\n\n不索引正文或保存搜索词。路径、收藏、打开记录与索引仅存于个人资源库的 Application Support/FeiFind。退出后停止监听。")
    }
    private func inform(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: "好"); alert.runModal()
    }
}

try MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let smoke = try CommandLine.arguments.contains("--smoke-test") ? Smoke() : nil
    let delegate = AppDelegate(smoke: smoke)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
