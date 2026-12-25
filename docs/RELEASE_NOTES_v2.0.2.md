# Codex Usage HUD 2.0.2 · Build 32

[English guide](../README.md) · [中文指南](../README.zh-CN.md) · [Build locally](INSTALL.md)

## What changed

- The new Mac icon shows two liquid levels in an edge panel. The two gauges represent your five-hour and weekly quotas.
- Fallback usage requests no longer use shared HTTP caches or cookies. Release builds leave task states and counts out of the system log.
- The build script supports standalone Apple Command Line Tools as well as Xcode. The local build does not require a paid developer membership.
- The [screenshot guide](../README.md#reading-the-hud) shows light and dark themes, both quota layouts, and expanded token history.

<p align="center">
  <img src="../Screenshots/v2.0.2/en-light-dual-completed-bottom.png" width="404" alt="Completed task with both quota windows in light mode">
  <img src="../Screenshots/v2.0.2/en-dark-weekly-bottom.png" width="259" alt="Weekly only in dark mode">
</p>

### Coming from 1.8.4

Version 2 focuses on Codex. Drag the HUD to any screen edge. The blue ring indicates work in progress. The green check counts unread completions. Click the percentages to open the details and expand **Token usage** to see the chart. Reset counts are read-only. Subscription billing dates are not shown.

## Upgrade

1. If you enabled Claude monitoring in 1.8.x, turn it off in the old app under **Settings → Monitoring → Claude monitoring** before quitting. The new version doesn’t change another application’s settings.
2. Right-click the compact HUD and choose **Quit**. Replace the old app in Applications and open the new copy. Your theme, language and refresh interval are retained.
3. The Apple silicon ZIP requires macOS 14 or later. It is ad hoc signed and has no Apple notarization. [First-launch instructions](../README.md#first-launch).

<details>
<summary>Already upgraded with the old helper enabled?</summary>

Only if you previously enabled this integration, check the `statusLine` entry in `~/.claude/settings.json`. Back up the file. Remove that entry only if its command exclusively launches the old `~/Library/Application Support/Codex Usage HUD/ClaudeUsageBridge` helper. Preserve any custom commands. Once the helper is detached, you can remove its executable and the `claude-usage.json`, `claude-activity.json` and `claude-activities` caches in the same HUD directory.

</details>

## 本次变化

- 新图标沿用悬浮窗的吸附轮廓，两条高低不同的液位分别代表 5 小时和周额度。
- 备用用量请求不再使用共享网络缓存或 Cookie。正式版不再将任务状态和数量写入系统日志。
- 构建脚本支持免费 Apple 命令行工具和完整 Xcode。个人本机构建无需购买开发者会员。
- [界面图解](../README.zh-CN.md#看懂悬浮窗)包含深浅主题、双额度、仅周额度以及展开的 Token 曲线。

<p align="center">
  <img src="../Screenshots/v2.0.2/zh-light-dual-completed-top.png" width="404" alt="浅色双额度，顶部吸附，已完成一项任务">
</p>

从 1.8.4 更新后，HUD 只监控 Codex，支持四边吸附。蓝环表示运行中，绿色对勾角标统计待查看的完成数。点额度打开详情，再点「Token 使用量」查看历史。重置次数只读，界面不显示订阅续费日期。

## 升级

1. 如果以前用过 Claude 监控，请在 1.8.x 旧版中进入「设置 → 监控来源」，关闭「Claude 用量监控」。新版不会修改其他应用的设置。
2. 右键悬浮窗选择「退出」，替换「应用程序」中的旧版后重新打开。主题、语言和刷新间隔会保留。
3. 下载包适用于 macOS 14 及以上的 Apple 芯片 Mac。采用临时签名，未经 Apple 公证。[首次打开说明](../README.zh-CN.md#首次打开)。

<details>
<summary>如已升级且旧助手仍在运行</summary>

只有曾启用旧监控的用户需要检查 `~/.claude/settings.json` 中的 `statusLine`。先备份文件，仅在该项的命令只启动旧助手 `~/Library/Application Support/Codex Usage HUD/ClaudeUsageBridge` 时才移除该项。保留任何自定义命令。解除关联后可移除助手及同一 HUD 目录下的 `claude-usage.json`、`claude-activity.json` 和 `claude-activities` 缓存。

</details>
