<p align="center"><img src="docs/images/icon.png" width="84" height="84" alt="FeiFind icon"></p>
<h1 align="center">FeiFind 飞寻</h1>
<p align="center"><strong>Remember the name? Forget the folder.</strong></p>
<p align="center">Find files, folders and apps on your Mac by name, pinyin or part of a path.</p>
<p align="center"><a href="https://github.com/xffighting/FeiFind/releases/tag/v1.0.0"><strong>Download v1.0.0</strong></a> · <a href="README.md">中文</a> · <a href="ROADMAP.md">Roadmap</a> · <a href="https://github.com/xffighting/FeiFind/issues">Feedback</a></p>

**Apple Silicon · macOS 14 or later · Chinese UI only**. This build has an ad-hoc signature, not a Developer ID signature. Apple has not notarized it. macOS may block it from opening.

You remember the spreadsheet was called 项目报价 (project quote), but not where you saved it. Press `Option Space` and type `xmbj`, the initials of *xiàng mù bào jià*. Select **项目报价.xlsx** and press `⌘ Return` to reveal it in Finder.

FeiFind builds its own local index, independent of Spotlight. It searches names and paths, not document contents. Normal search requires no account, subscription, Full Disk Access or Accessibility permission. Grant folder access as needed. Only 共享… (Share) opens the macOS share picker. FeiFind is a standalone menu bar app, unaffiliated with Listary or Oil Find.

<p align="center"><img src="docs/images/search.png" width="760" alt="Six real matches for xmbj in a fictional collection. The favorited spreadsheet 项目报价.xlsx is first."></p>

*Real results from fictional files. 项目笔记 (project notes) also has the initials `xmbj`. If you remember the 春日展览 folder, try `春日 报价 xlsx` to narrow these six matches to the first one.*

## Get started

1. Under **Assets** on the [v1.0.0 release page](https://github.com/xffighting/FeiFind/releases/tag/v1.0.0), download `FeiFind-1.0.0-macOS-arm64.zip` and its matching `.sha256` file. Keep both names intact. Open Terminal in that folder and run:

   ```bash
   shasum -a 256 -c FeiFind-1.0.0-macOS-arm64.zip.sha256
   ```

   `OK` confirms the file matches the checksum, not the publisher's identity. Stop if verification fails or you don't trust the source.
2. Unzip, drag 飞寻 to Applications and open it. Don't overwrite an existing copy. If macOS blocks the app, leave security settings in place. Review and build the source yourself or wait for a notarized release.
3. On first launch, allow access to Desktop, Documents or Downloads as needed. Watch the item count (已收录) as the index builds. An empty query shows favorites and recently opened items, so a blank list is normal at first.
4. Type part of a familiar filename. To bring the panel back, press `Option Space`. If taken, FeiFind tries `Control Option Space`. Check the shortcut next to 打开飞寻 (Open FeiFind) in the menu bar. The menu works even if neither shortcut is available.

## Search with what you remember

| What you remember | Try | How it works |
| --- | --- | --- |
| How 项目报价 sounds | `xmbj` or `xiangmubaojia` | Match the initials or full pinyin of the item's name. |
| A quote in the 春日展览 folder | `春日 报价 xlsx` | Combine a folder fragment, name and extension. |
| Part of a reference number | `A-042` | Type the consecutive characters without wildcards. |
| Several files have the same name | `报价`, then select a folder and 近 7 天修改 (modified in the last 7 days) | Narrow existing results by location and modification time. |

Space-separated terms must all match, in any order. Pinyin applies to the item's name, not its parent path. For rare characters or alternate readings, try the Chinese characters. Name matches take priority. Favorites and opens from FeiFind also affect ranking. The panel shows up to 150 results. Filter by file, folder or app to narrow the list.

## Act on a result

| Keys | Action |
| --- | --- |
| `↑` `↓` / `Return` | Select / open |
| `⌘ Return` | Reveal in Finder to tell identically named files apart |
| `⌘ Y` | Preview with Quick Look |
| `⌘ C` / `⌥⌘ C` | Copy the item / copy its full path. Selected query text takes priority for `⌘ C`. |
| `Esc` | Hide the panel while indexing continues |

Drag a result into an app that accepts files, or right-click to manage favorites or share. Check the name and parent folder before sharing.

## Find a file in an Open panel (1.1.0 trial, off by default)

The stable 1.0.0 download above does not include this feature. Quit and keep the old app separately. Both versions share settings, so back them up privately first. **Cross-process preselection and WeChat compatibility are unverified.** Start with synthetic files in the [isolated test host](docs/RELEASING.md#picker-trial).

1. Choose 选文件时自动弹出（试用） in the menu bar. Accessibility allows reading and controlling other apps’ interfaces. FeiFind uses it to check the frontmost window structure, buttons, file list and selection, and to try to navigate and preselect. Read the explanation and decide whether to grant access. Normal search still works without it.
2. When a compatible system Open panel appears, check the app label and focus in FeiFind before typing `xmbj` for 项目报价.xlsx. Check the path and modification time. Press Return for a single fresh match. For multiple matches, use the arrow keys or click before Return, or double-click a result. Tap Escape once to dismiss this search. Holding it may also cancel the original panel.
3. **Return in the picker requests preselection only. Return in the regular launcher still opens files.** FeiFind does not click Open or send anything. The other app may be notified as soon as the selection changes. Verify the original panel yourself before confirming.
4. Save panels and custom pickers are unsupported. Directory switching, file URLs or writable selection may be unavailable. Recognition also depends on the panel, view, file type and directory size. Check the original panel even after failure: its state may have changed. Manually drag into the Open panel (not a chat), or copy the path with `⌥⌘ C` in normal search. The picker never changes the clipboard automatically.

If the app reuses a previous panel, FeiFind may not appear again. Use normal search instead. Rechecking the file when starting a drag may cause a brief pause on slow disks. Toggle the menu item off to stop. If saving fails, the picker stops for this session; retry saving or revoke access before restarting. Turning it off does not revoke system permission. You can do that separately in System Settings → Privacy & Security → Accessibility. To [roll back](docs/RELEASING.md), quit the trial and launch the preserved stable version without merging app bundles.

## Missing a file?

1. **Check the query and filters.** Clear the filters and try a short, exact fragment. There is no typo correction or full-text search. Updates can take a moment. If the panel says 未监听 (not watching) or a new file stays missing, choose 重新扫描并重建索引 (Rescan and rebuild) in the menu bar.
2. **Check the actual location.** By default, FeiFind searches accessible items in your home folder plus apps in `/Applications` and `/System/Applications`. It skips `~/Library` and any `Library` folder directly under a search root. It also skips hidden items, common caches and development dependencies, symbolic links, cloud-only placeholders and the contents of recognized packages. Look for the original folder. Download cloud-only files to an included location first.
3. **Check scope and access.** The panel's folder filter cannot add locations. Use 搜索目录 (Search folders) and 排除目录 (Excluded folders) in the menu bar to manage local folders in your home directory. Exclusions win. To limit scope, add folders before removing the home entry from the list. This doesn't delete files. Check 查看未覆盖的 … 处… for access problems. Adjust System Settings → Privacy & Security → Files and Folders as needed, then rescan. Intentional skips aren't listed as access errors.

## What stays on your Mac?

- The index uses metadata such as names, paths, types, modification times and file identities. Search works offline. FeiFind doesn't upload the index, save queries, monitor the clipboard or change Spotlight settings. Opening, previewing, dragging or sharing a file lets macOS or the receiving app handle it.
- `~/Library/Application Support/FeiFind` has **no additional encryption**. Directory permissions are `0700`; data files use `0600`. `index.v1` is a rebuildable cache. `preferences.json` stores scope, exclusions, hotkey choice, picker opt-in, favorites and up to 500 paths opened through FeiFind with counts and timestamps. Preselection does not count as an open. Clearing recent opens leaves favorites and files intact.
- A damaged cache triggers a rebuild. If FeiFind cannot read its settings, it stops rather than ignoring your exclusions. Make a private backup before checking permissions or restoring known-good settings. Never post this directory in an issue.

**Uninstall:** Choose 退出飞寻 (Quit) in the menu bar, then move the app to the Trash. To also remove its data, press `⇧⌘ G` in Finder, enter `~/Library/Application Support/FeiFind` and verify the location. Remove only that directory, not its parent or any search folders.

## Build from source

Use an Apple Silicon Mac with a Swift 6 toolchain that includes Swift Testing and the macOS SDK. Review the source, then run in a fresh source directory:

```bash
bash scripts/test.sh
bash scripts/package.sh
bash scripts/check-release.sh v1.1.0
```

The app and ZIP appear in `dist/`. The script refuses to overwrite existing outputs. A locally rebuilt ZIP may have a different checksum. FeiFind uses semantic versioning, automated checks and manual releases. See the [changelog](CHANGELOG.md) and [release and rollback guide](docs/RELEASING.md).

## What would make your next search easier?

If FeiFind saved you a trip through nested folders, consider giving it a **Star** on [GitHub](https://github.com/xffighting/FeiFind). If a search missed a file, [open an issue](https://github.com/xffighting/FeiFind/issues/new) with your macOS and FeiFind versions, a fictional filename, your sample query and the expected result. Omit real paths, documents and unredacted screenshots.

The [roadmap](ROADMAP.md) prioritizes installation and search reliability, followed by interface improvements, accessibility and localization. The English guide is available today; the app itself is in Chinese only.

## Credits and licensing

[Listary](https://www.listary.com/) inspired the keyboard-first workflow. The [pinyin implementation](Sources/FinderCore/Pinyin.swift) comes from [Oil Find v1.8.2](https://github.com/oil-oil/oil-find/tree/0c26e6f87c7006141d93eddc254b2975079c170d) and retains its [MIT notice](ThirdParty/OilFind/LICENSE). That license applies only to the corresponding third-party code. No open-source license has been granted for FeiFind's original work.
