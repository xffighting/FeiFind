# FeiFind File Picker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Offer a fast local file search when a compatible Open panel appears, leaving the final decision with its user.

**Architecture:** Keep the normal launcher unchanged. Bind an independent nonactivating AppKit panel and query runner to a fresh, foreground-only Accessibility session. Verify a regular file and the original panel on both sides of a single selection, with no submit operation in the adapter.

**Tech Stack:** macOS 14+, SwiftPM, AppKit, ApplicationServices, Darwin, Swift Testing and the existing packaging scripts.

---

File map: `Sources/FinderCore/{Scanner,Search}.swift` owns eligibility and preferences; `Sources/LauncherUI/PickerPanel.swift` owns input and display; `Sources/LauncherUI/{PickerBridge,PickerAX}.swift` owns session policy and native IO; `Sources/FeiFind/main.swift` owns opt-in, index and shutdown. Tests live in `Tests/FinderCoreTests/PickerFileTests.swift`, `Tests/LauncherUITests/{PickerPanelTests,PickerBridgeTests}.swift` and standalone `scripts/picker-host.swift`. Update `Resources/Info.plist`, `scripts/source-archive.py`, `README.md`, `README.en.md`, `ROADMAP.md`, `CHANGELOG.md` and `docs/RELEASING.md` for the trial.

### 1. Preferences and file identity

- [x] In PickerFileTests decode a preferences fixture with exclusions, favorites and a visit but no picker field; expect `#expect(prefs.pickerEnabled != true)`. Scan a private fixture and compare `FileScanner.validForPicker(entry, in: scope)` before and after changing its mtime. Test deletion, replacement, package and link rejection plus `xmbj` matching `项目报价.xlsx` in a path with spaces.
- [x] Run `bash scripts/test.sh --filter PickerFileTests`; check opt-in and stale-file rejection.
- [x] Add `public var pickerEnabled: Bool?` and share the existing descriptor-relative validation. Only for picker requests require a single link and a non-alias in addition to:

```swift
let t = info.st_mtimespec
let modified = Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9)
return entry.kind == .file && (info.st_mode & S_IFMT) == S_IFREG && entry.modified == modified
```

- [x] Repeat the filtered test; expect no failures. Commit `feat(picker): validate original regular files`.

### 2. Nonactivating search

- [x] In PickerPanelTests assert no submit for marked text, repeats, pending results, stale responses and multiple unselected rows. After a deliberate choice, reorder results and expect the same `Entry`; change inode or mtime and expect no selection. Run `bash scripts/test.sh --filter PickerPanelTests`.
- [x] Build a `.nonactivatingPanel` with `canBecomeKey` true, host label, editable search, path, date, and status. Use `Query(text: text, kind: .file)` in a dedicated runner. Clear on empty input and cancellation. Bind a fresh request to the text generation and use this rule only on its current response:

```swift
if userEdit, entries.count == 1, let only = entries.first {
    choice = Choice(entry: only, explicit: false)
} else if let previous, previous.explicit || entries.count == 1, entries.contains(previous.entry) {
    choice = previous
}
```

- [x] Route mouse and unmodified Return to one preselect callback. Do not dismiss on a held Return; wait for key release. Escape cancels only this search. Provide explicit manual recovery, never automatic paste or an open action. Repeat the filtered test; expect no failures. Commit `feat(picker): isolate search and selection input`.

### 3. Session and native handoff

- [x] Add PickerBridgeTests with a synthetic open panel, a save panel, a second parent, loss of permission and a readback mismatch. Assert `#expect(!result)` and zero writes on a changed parent; assert one directory navigation, one selection and no completion on a successful A-to-B transaction. Run `bash scripts/test.sh --filter PickerBridgeTests`.
- [x] Require enabled, trusted, non-self foreground host; identify a focused open panel/sheet, its parent and file browser. Reject known directory-only, save and nested confirmation UI. Probe on a serial queue with per-call and total bounds. Remember dismissed panel identity without retaining queries. Revoke pending work on focus, scope or permission change.
- [x] Restrict AX writes to verified directory navigation and file selection. Read back a unique original file, not a button state. Test the transaction with closures for `current`, `valid`, `select` and `readback`:

```swift
guard current(), valid(), select(), current(), valid() else { return false }
return readback() == [entry.url] && current() && valid()
```

- [x] Connect the opt-in via `preferences.pickerEnabled == true`, request access only after a separate explanation, check `AXIsProcessTrusted()` again, stop on shutdown. Run `bash scripts/test.sh --filter PickerBridgeTests` and `bash scripts/test.sh`; expect no failures. Commit `feat(picker): bind preselection to the open panel`.

### 4. Isolated native fixture

- [x] Create `scripts/picker-host.swift` with a private A/B fixture, expected `项目报价.xlsx`, and a negative save case. Require `panel.urls == [target] && panel.isVisible` for selection success before cancellation; the completion must not be `.OK`. Never submit, touch an account or fetch user files.
- [x] Run `swift scripts/picker-host.swift --self-test` for presentation and cancellation only. Commit `test(picker): isolate native panel acceptance`.
- [ ] Separately test same-directory and cross-directory selection and the negative save case with an explicitly authorized trial; record missing permission or unreadable state as unverified, not pass.

### 5. Trial and review

- [x] Set version `1.1.0`, build `2`; add only the two dated design and plan paths and `scripts/picker-host.swift` to `ALLOWED`. Document opt-in, unsupported applications, manual alternatives, selection callbacks, cancellation and rollback in both languages. Commit `docs(picker): prepare 1.1.0 trial`.
- [x] Check the package locally with the documented isolated shortcut after both standard shortcuts reported conflicts. This does not verify standard shortcut availability.
- [ ] Run `bash scripts/package.sh --check-only` with normal shortcuts in a clean environment.
- [ ] Review conformance then quality independently for dialog/privacy, UI and test coverage. Reproduce findings with failing regressions, fix, rerun and request re-review. Check `git diff --check 158d883..HEAD` and the full public diff for private data.
- [ ] Run `bash scripts/test.sh`, `bash scripts/package.sh`, `bash scripts/check-app.sh dist/飞寻.app`, `bash scripts/check-release.sh v1.1.0` and `python3 scripts/source-archive.py HEAD dist/source` with fresh outputs. Verify both checksums and report the limits of isolated recovery.
- [ ] After approval push only `HEAD:refs/heads/feature/file-picker` to the verified public origin, create a PR to `main`, compare remote and local HEAD and read CI. No merge, tag, release, installation, permission change or live message.
