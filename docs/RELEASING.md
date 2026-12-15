# Releasing 飞寻 (FeiFind)

This is a manual procedure, not permission to publish. CI only tests and checks a local package. Stop on any failure or change to the reviewed commit or files.

## 1. Prepare a candidate offline

- Use stable SemVer: major for breaking changes, minor for compatible features, patch for fixes. Set `CFBundleShortVersionString` in `Resources/Info.plist` (trial: `1.1.0`), increment `CFBundleVersion` for new builds, and update the changelog, requirements and release notes. A local version check does not create a tag.
- For the first release, start with a clean, reviewed public copy; do not import private Git history. Review every tracked file, prior public commit, author/committer and tagger identity. Use approved public names and a GitHub no-reply email. Exclude private paths, data, tokens, logs, build outputs and personal screenshots. Check licenses, notices (including OilFind), dependencies and the pinned checkout action.
- From a fresh checkout of the candidate commit on Apple Silicon with Swift, command-line tools and Python 3, run the following from the repository root. Confirm `git status --porcelain` is empty. Use a new output directory; never clear or overwrite an existing build to make a check pass.

```bash
git status --porcelain
git rev-parse HEAD
bash scripts/test.sh
bash scripts/package.sh
bash scripts/check-release.sh v1.1.0
python3 scripts/source-archive.py HEAD dist/source
(cd dist/source && shasum -a 256 -c FeiFind-1.1.0-source.zip.sha256)
```

Record the full commit ID, toolchain versions and both SHA-256 values. Inspect both archives, including the executable, for private data. Confirm the source ZIP builds and tests in a separate clean directory. The release check compares the ZIP with the built app, checks the plist, architecture, signature, dependencies and license, then rehearses first install, repeat conflicts, absent state, edited files and restoration of synthetic settings and permissions in a temporary directory. It does not launch the app or test a real migration. Use an isolated GUI session and synthetic files for smoke tests. Before changes to the UI, permissions or data format ship, also test those changes and rollback in a disposable account.

**v1.0.0 provenance:** Ship the preserved original app ZIP and its original checksum, not the validation rebuild. Expected ZIP SHA-256: `29a4c86a333f22cf6bdcf10d9ec5d2fecb3174790ddeacaf1eeaa6e435fa741b`. Check that hash independently, extract into a new directory, compare the bundle with the preserved app and run `bash scripts/check-app.sh /path/to/飞寻.app`. The public packaging script fixes the failure status when output already exists; it does not change the app source. Source ZIPs are deterministic for the same tree. Independently built app ZIPs can differ.

For local development only, if both shortcuts are occupied, `FEIFIND_SMOKE_ISOLATED_KEYS=1 bash scripts/package.sh --check-only` allows a temporary Control-Option-Shift-Command-F18 registration after confirming both conflicts. This tests exclusivity, in-process dispatch, search and release, **not** availability of the normal shortcuts. Leave the variable unset in CI and for release acceptance.

### Picker trial

Keep three kinds of evidence separate:

- `bash scripts/test.sh` without arguments includes `swift -DTEST_PICKER_HOST_RULES scripts/picker-host.swift --self-test` (rules and fixture only, **no GUI**). Neither this nor synthetic AX tests establish native preselection.
- `swift scripts/picker-host.swift --self-test` **without** the define presents real panels and cancels them. It tests only presentation and cancellation, not FeiFind.
- The following **manual** cases require a person to observe FeiFind. `AXDocument` is not a guaranteed navigation API and was not advertised as writable in a local probe. Never simulate keystrokes, paste paths, manually select files or press Open or Save.

Run the trial separately in a disposable account. Start each case with the picker enabled and Accessibility granted **only by the tester's choice**. If unavailable, mark unverified. Run one command at a time. Each creates a fresh `~/FeiFind-Picker-…` folder with empty A and a synthetic file under B; use the default search scope and allow indexing. If interrupted, inspect the exact fixture folder before any cleanup.

```bash
swift scripts/picker-host.swift --same
swift scripts/picker-host.swift --cross
swift scripts/picker-host.swift --escape
swift scripts/picker-host.swift --focus
swift scripts/picker-host.swift --save
swift scripts/picker-host.swift --disable
swift scripts/picker-host.swift --revoke
```

**Open, positive.** Start in B (`--same`) or A (`--cross`), nothing selected. Verify that FeiFind appeared for this host with search focused. Type the displayed query ending in `xmbj`, check the full path, then press Return **only in FeiFind**. Record separately (1) host observed exactly B/项目报价.xlsx in the visible panel for at least 2 seconds, then cancelled without `.OK`; (2) you saw **FeiFind dismiss first while the original panel remained open**. The observation window exceeds the 1.5-second preselection budget but starts at a different time. `.cancel` is not proof of AX readback, dismissal or the absence of selection callbacks.

**Open, interruptions.** Start in A, nothing selected. First personally verify that FeiFind appeared for this host and search has focus. If not, click Cancel and mark **unverified**, never pass. Before any write, without Return or double-click, perform only the specified action:

| Case | Action |
| --- | --- |
| `--escape` | Press Esc once **in FeiFind**. |
| `--focus` | Switch to another app, then return to the same panel. |
| `--disable` | Turn the picker off in FeiFind's menu, then return. Re-enable only by choice before another case. |
| `--revoke` | Only with separate authorization, personally revoke Accessibility for FeiFind and return. Otherwise skip as unverified. |

After dismissal or return, watch the same panel for **at least 3 seconds**: no reappearance, no stale operation, still in A, nothing selected, no submission. Finally **click Cancel yourself**. The host observes directory, selection and completion, not the trigger, focus, timing since interruption or popup. Any selection, even of the intended file, is a separate failure (`wrongSelection`); unexpected navigation (`changedDirectory`), reappearance, early closure or `.OK` also fail.

**Save.** With the picker enabled and authorized, observe for at least 3 seconds, verify personally that FeiFind never appears, then click Cancel yourself. An unchanged directory and name do not establish the absence of a popup.

Record the host's `observed`, `OK`, `byHost` and `panel` separately from the human result. Only after a successful panel check and cleanup, the host asks for confirmation. Choose `全部符合` only for a fully witnessed case, `不符合` for a violation, or `未验证` (default) for missing evidence. `host=PASS` requires both checks in manual modes; `UNVERIFIED` (exit 3) and `FAIL` (exit 1) never count as passes. Record unsupported views, manual fallback, timeouts and unknown results separately. Test restoration of the old app separately. Do not infer WeChat support or test a live account.

## 2. Publish only after explicit approval

The tag and filenames below illustrate **1.0.0**, not authorization to publish the trial. Never recreate an existing tag or replace an existing asset.

1. Confirm the destination, visibility, commit, release notes, tag and four assets with the owner **before making anything public**. Push only the approved `main` history. Require green macOS checks on that exact commit.
2. Create an annotated tag `v1.0.0` on the approved commit and push only that tag. Verify `git rev-parse 'v1.0.0^{commit}'` matches the recorded ID. Wait for the tag workflow to pass on that same commit. CI has read-only repository access, retains no checkout credentials and publishes nothing.
3. Draft a GitHub Release against the existing tag. Include the commit ID, changes, known limitations, both hashes and installation/rollback instructions. State **macOS 14+, Apple Silicon, ad-hoc signed, not Developer ID signed or notarized**. Do not advise bypassing Gatekeeper. Attach only these four reviewed files, in addition to GitHub's automatic source links:

   - `FeiFind-1.0.0-macOS-arm64.zip`
   - `FeiFind-1.0.0-macOS-arm64.zip.sha256`
   - `FeiFind-1.0.0-source.zip`
   - `FeiFind-1.0.0-source.zip.sha256`

4. Check the draft and approvals, then publish manually. Download all four assets into a new folder, compare the hashes to the independently saved values, and run both checks there. Recheck the extracted app with `bash scripts/check-app.sh /path/to/飞寻.app` from the reviewed source tree. Checksums detect corruption, not publisher identity.

```bash
shasum -a 256 -c FeiFind-1.0.0-macOS-arm64.zip.sha256
shasum -a 256 -c FeiFind-1.0.0-source.zip.sha256
```

## 3. Roll back without merging apps or erasing data

Before upgrading, quit 飞寻, keep a verified copy of the previous app and privately back up `~/Library/Application Support/FeiFind` if present. It can contain personal paths. Never upload it. Move the old app aside before installing the candidate; do not merge bundles.

If an upgrade fails, quit the candidate, move it aside and restore the verified previous bundle to its original location. Preserve the current preferences and index. If data formats changed, keep both snapshots and obtain consent before restoring compatible settings; never overwrite newer edits. For a first install with no previous build, leave the app uninstalled and retain user data. Warn users about a faulty release, stop distribution as appropriate and issue a new patch version after review. Never move a published tag or silently replace its assets.
