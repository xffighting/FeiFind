# 更新日志 · Changelog

[中文首页](README.md) · [English guide](README.en.md) · [路线图 / Roadmap](ROADMAP.md) · [发布与回退 / Release guide](docs/RELEASING.md)

采用语义化版本：修复问题递增补丁号，兼容的新功能递增次版本号，不兼容的变更递增主版本号。未来设想单列在路线图，正式发布日期以 GitHub Releases 为准。

Stable versions follow SemVer: patches for fixes, minor versions for compatible features and major versions for breaking changes. See GitHub Releases for publication dates and the roadmap for proposals.

## 1.1.0 · 试用中，未发布 / Unreleased trial

- 可选的「打开」窗口搜索和单文件预选。默认关闭，仅此功能需要辅助功能权限。旧设置保留；普通搜索的回车行为不变。不能验证预选时请手动核对。真实跨进程和微信联动尚未验证。
- Optional search and single-file preselection for compatible Open panels. Off by default; only this feature needs Accessibility. Existing settings and normal Return behavior are preserved. Verify manually if selection cannot be confirmed. Cross-process and WeChat integration remain unverified.

## [1.0.0](https://github.com/xffighting/FeiFind/releases/tag/v1.0.0) · 首个版本 / Initial version

- **检索 / Search** — 本地索引覆盖可访问的主目录项目和可选的应用目录。支持中文、拼音首字母、全拼、路径片段与多词匹配。Local search for files, folders and apps by name, pinyin, initials, path fragments and multiple terms.
- **操作 / Actions** — 快捷键唤出，按类型、目录和修改时间筛选。可打开、在访达定位、预览、复制、拖出、收藏和手动共享。A global shortcut, type, folder and date filters, open, reveal, Quick Look, copy, drag, favorites and explicit system sharing.
- **索引 / Index** — 后台跟踪变化，支持排除目录、查看未覆盖位置和手动重建。Background updates, exclusions, coverage reporting and manual rebuilds.
- **限制 / Limits** — 仅 Apple 芯片、macOS 14 及以上，中文界面。临时签名，未经 Apple 公证。不搜索正文。Apple Silicon, macOS 14+, Chinese UI, ad-hoc signed and not notarized. No full-text search.
- **打包 / Packaging** — 公开构建脚本修正了已有产物时的退出状态；应用源码和原版 ZIP 不变。The public packaging script reports an error when output exists. The app source and original ZIP are unchanged.
