<p align="center">
  <img src="Screenshots/v2.0.2/app-icon.png" width="104" alt="Codex Usage HUD 应用图标">
</p>
<h1 align="center">Codex Usage HUD</h1>
<p align="center">在 Mac 屏幕边缘看 Codex 还剩多少额度、何时重置、哪些任务已经完成。</p>
<p align="center">
  <strong><a href="https://github.com/yaooop-tech/CodexUsageHUD/releases/download/v2.0.2/CodexUsageHUD-v2.0.2-macos-arm64.zip">下载 Apple 芯片版 ↗</a></strong>
  · <a href="#安装">安装</a>
  · <a href="#用量趋势">用量趋势</a>
  · <a href="#从源码构建">从源码构建</a>
  · <a href="README.md">English</a>
</p>
<p align="center">
  macOS 14 及以上 &nbsp; · &nbsp; v2.0.2 &nbsp; · &nbsp; <a href="LICENSE">MIT 许可</a> &nbsp; · &nbsp; <a href="https://github.com/yaooop-tech/CodexUsageHUD/releases">所有版本</a>
</p>

<p align="center">
  <img src="Screenshots/v2.0.2/zh-dark-dual-mixed-bottom.png" width="404" alt="深色悬浮窗，5 小时额度剩余 64%，周额度剩余 37%，有两项已完成">
  <img src="Screenshots/v2.0.2/zh-light-weekly-bottom.png" width="259" alt="浅色悬浮窗，仅显示周额度，剩余 58%">
</p>

> **首次打开** · 这是一个免费开源项目。安装包采用本地临时签名，未经 Apple 公证，macOS 可能阻止首次打开。[查看首次打开说明](#首次打开)。

## 安装

**从旧版升级**时，请先看[升级说明](docs/RELEASE_NOTES_v2.0.2.md#升级)。若曾在 1.8.x 启用 Claude 监控，请先在旧版中关闭，再退出旧版 HUD。

1. 在这台 Mac 的桌面应用或 Codex CLI 中登录 Codex。HUD 会沿用本机的登录状态。
2. 下载 [Apple 芯片版 ZIP](https://github.com/yaooop-tech/CodexUsageHUD/releases/download/v2.0.2/CodexUsageHUD-v2.0.2-macos-arm64.zip)。直接使用安装包无需安装 Xcode。
3. 解压 ZIP。如果 Safari 已自动解压，直接将 **Codex Usage HUD.app** 拖到「应用程序」，从那里打开。首次启动时看屏幕右侧，HUD 不占用程序坞图标。

### 首次打开

请确认下载来自[本项目的发行页](https://github.com/yaooop-tech/CodexUsageHUD/releases/tag/v2.0.2)。若 macOS 提示无法验证开发者，且你信任这份文件，先尝试打开一次，再到「系统设置 → 隐私与安全性」查找「仍要打开」，仅为此应用确认。若系统提示应用已损坏或含恶意软件，请停止安装。参阅 [Apple 安全打开应用指南](https://support.apple.com/zh-cn/102445)。

<details>
<summary>如何校验下载的 ZIP</summary>

将[校验文件](https://github.com/yaooop-tech/CodexUsageHUD/releases/download/v2.0.2/CodexUsageHUD-v2.0.2-macos-arm64.zip.sha256)与原 ZIP 放在「下载」目录。在终端中运行

```bash
cd ~/Downloads
shasum -a 256 -c CodexUsageHUD-v2.0.2-macos-arm64.zip.sha256
```

出现 `OK` 代表文件与发布的校验值一致。若校验失败，请丢弃该安装包。文件校验和 Apple 公证是两项独立检查。

</details>

## 看懂悬浮窗

**拖到屏幕任一边缘即可吸附。** 横向吸附时，HUD 会停在菜单栏下方或程序坞上方。点额度区域展开详情，点图钉固定，按 Esc 收起。

<p align="center">
  <img src="Screenshots/v2.0.2/zh-dark-dual-mixed-detail.png" width="352" alt="深色详情页，有一项任务运行中，两项已完成待查看">
  <img src="Screenshots/v2.0.2/zh-light-weekly-detail.png" width="352" alt="浅色详情页，仅显示周额度、重置时间和可用次数">
</p>

| 画面 | 含义 |
| --- | --- |
| **5 小时**和**周额度** | 百分比表示剩余额度，时间表示这项额度何时重置。只有周额度时自动显示一组。 |
| 蓝色转环和绿色对勾角标 | 有任务仍在运行。角标只统计已完成、待查看的任务。 |
| 绿色实心圆 | 任务全部结束，圆心数字是待查看的完成数。 |
| 问号或感叹号 | 有任务需要确认或遇到错误。 |
| 点状圆环 | 数据可能过期。打开详情即可查看上次同步时间或重试。 |
| 回转箭头和数字 | 可用的额外重置次数，只供查看。0 代表没有可用次数，横线表示暂未读到。 |

<details>
<summary>查看侧边吸附、等待确认、完成和数据过期示例</summary>

<p align="center">
  <img src="Screenshots/v2.0.2/en-dark-dual-mixed-right.png" width="58" alt="运行中，已有两个结果待查看">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-dark-dual-confirm-right.png" width="58" alt="等待确认">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-light-dual-completed-right.png" width="58" alt="任务全部完成">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-dark-stale-left.png" width="58" alt="点状过期圆环">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/zh-light-weekly-right.png" width="58" alt="只显示周额度">
</p>

从左至右为运行中、等待确认、全部完成、数据过期和仅周额度。

</details>

## 用量趋势

在详情中点开 **Token 使用量**，查看选定时段的总量、日均值、单日峰值和历史累计。可以切换时间范围、拖动平移、双指缩放，或用左右方向键逐日查看。Codex 提供每日历史数据时会显示这一区域。

<p align="center">
  <img src="Screenshots/v2.0.2/zh-dark-dual-mixed-tokens.png" width="352" alt="深色双额度详情，已展开 7 日 Token 用量曲线和四项统计">
  <img src="Screenshots/v2.0.2/zh-light-weekly-tokens.png" width="352" alt="浅色周额度详情，已展开 7 日 Token 曲线和四项统计">
</p>

以上截图均使用演示数据。深浅色和语言可以独立切换，额度类型取决于账户。

## 日常使用

- 展开详情后按 ⌘R 可**刷新**，默认每两分钟自动刷新。
- 点「…」可调整主题、语言、刷新间隔和登录启动。默认启用登录启动。
- 右键悬浮窗并选择**「退出」**。卸载前先关闭登录启动，退出后从「应用程序」中移除即可。
- **数据不全时**，先确认已登录，再检查 [CLI 位置和数据来源](docs/INSTALL.md#数据来源)。任务状态来自本机 Codex 会话事件，返回桌面应用后会确认已读。

## 从源码构建

准备好 Swift 6 和 macOS SDK。可以使用免费的 Apple 命令行工具或 Xcode，无需购买开发者会员。在源码目录中执行

```bash
./script/build_and_run.sh --no-run
open -R "dist/Codex Usage HUD.app"
```

访达会选中构建好的应用，将它拖入「应用程序」并打开。[完整构建步骤和常见问题](docs/INSTALL.md#中文)。

## 隐私与反馈

HUD 复用本机 Codex 会话，读取近期任务事件。本地服务无法返回额度时，可能使用已有登录状态直接向 ChatGPT 查询用量。项目没有自建后端或分析服务。详见[隐私说明](PRIVACY.md#中文)。

[提交问题](https://github.com/yaooop-tech/CodexUsageHUD/issues/new/choose) · [参与开发](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [版本说明](docs/RELEASE_NOTES_v2.0.2.md)

本项目由 [yaooop-tech](https://github.com/yaooop-tech) 独立开发，未获 OpenAI 赞助或背书。早期调研参考了 CodexBar 公开的额度识别方法。
