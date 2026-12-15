# 飞寻的下一步 · Roadmap

[中文首页](README.md) · [English guide](README.en.md) · [更新日志 / Changelog](CHANGELOG.md)

**1.0.0 是起点。** 先让更多人装得上、找得准，再改界面和语言。以下是候选里程碑，不是已上线的功能或发布日期。遇到数据安全、漏搜或打不开的问题，优先处理。

## 1.0.x · 先解决「装不上、找不到」

- 用虚构目录复现权限变化、文件改名、同名文件和索引重建问题。每个已修复的漏搜问题都补一个回归测试。
- 在不同系统版本上验证首次启动和升级回退。评估 Developer ID 签名和 Apple 公证；具备凭据并通过干净系统验证前，继续明确标注未公证。
- 用固定样本跟踪首次建索引时间、唤出耗时、查询 P95 和内存，不以真实用户的文件做公开基准。

## 1.1 · 选文件联动试用与同名文件辨认

- 先在独立宿主验证「打开」面板同目录与跨目录预选，检查保存窗口不触发、撤权即停、取消不提交。微信需另行实测。不支持的窗口保留手动操作。
- 改进长路径的展示，让同名结果中不同的目录更容易辨认。试验关键词高亮和紧凑列表。
- 让「还在扫描」「没有匹配」「没有访问权限」分别给出下一步。检查浅色、深色和高对比度下的可读性。
- 验收：只用键盘完成搜索、筛选、预览和定位；用 VoiceOver 核对焦点、行名和操作提示。

## 1.2 · 中文和英文界面

- 把菜单、筛选、快捷键提示、权限说明、错误提示和日期移入本地化资源，先支持简体中文和英语，再根据反馈考虑繁体中文等语言。
- 验收：两种语言均无截断或遗留文本；切换语言后收藏、路径、偏好和拼音搜索结果不变。其他语言需有使用者校对。

## 仍在评估

打开或保存对话框中的目录快切、外接磁盘与网络卷、插件和脚本、可选全文索引、跨设备同步都未纳入 1.0。涉及扩大访问范围、读取正文或传输数据的功能，需先说明权限、退出和数据清理方式，再决定是否做。

**你的例子可以改变优先级。** 请在 [Issues](https://github.com/xffighting/FeiFind/issues) 写出「我输入了什么、想看到什么、实际看到什么」，用虚构路径替代真实文件。想要新语言，也欢迎写出语言和最常用的操作。

## English summary

These are proposals, not release dates or shipped features. Data safety, missing results and launch failures take priority.

| Candidate | Goal | How to check it |
| --- | --- | --- |
| **1.0.x** | More reliable installation and search | Reproduce access and rename problems with synthetic fixtures, add regression tests, check rollback and measure startup, query latency and memory. Evaluate Developer ID signing and notarization on a clean Mac. |
| **1.1** | Trial Open-panel search and distinguish similar files | Test same- and cross-directory preselection, cancellation, permission loss and Save rejection in isolation. Verify WeChat separately. Improve paths and status, then test keyboard navigation, VoiceOver, contrast and both appearances. |
| **1.2** | Simplified Chinese and English UI | Localize menus, filters, dates, help and errors. Check for clipping and ensure language changes preserve paths, preferences, favorites and pinyin results. Consider other languages after user review. |

Open/Save dialog switching, external and network volumes, scripts, plugins, content indexing and sync are exploratory only. Before expanding access, document consent, opt-out and data removal. [Share a fictional search example or request a language](https://github.com/xffighting/FeiFind/issues).
