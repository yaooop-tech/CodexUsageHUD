# Build and troubleshoot Codex Usage HUD

[Quick install](../README.md#install) · [中文](#中文) · [Upgrade from 1.8.x](RELEASE_NOTES_v2.0.2.md#upgrade)

## Build locally

You need macOS 14 or later, a macOS SDK and Swift 6. Apple’s free Command Line Tools or Xcode can build the app. No third-party package manager, signing certificate or API key is required to compile it.

1. Run `xcrun swift --version`. If the developer tools are missing, run `xcode-select --install`, finish the installation and check the version again.
2. Check out the release and build it.

```bash
git clone --depth 1 --branch v2.0.2 https://github.com/yaooop-tech/CodexUsageHUD.git
cd CodexUsageHUD
./script/build_and_run.sh --no-run
open -R "dist/Codex Usage HUD.app"
```

3. Copy the selected app to Applications and open it. If you cannot write to the system folder, you can use the Applications folder in your home directory.

For a command-line install, run `./script/build_and_run.sh --install` from the project root and then `open "/Applications/Codex Usage HUD.app"`. This stops the previous process and replaces the installed copy. Review the [upgrade notes](RELEASE_NOTES_v2.0.2.md#upgrade) first.

### Build details

Full Xcode uses Swift Package Manager. Xcode with Icon Composer compiles the layered icon. The standalone Command Line Tools path uses `swiftc` and the included multi-size icon. Use the project script for either path. With full Xcode selected, run `swift test` for the test suite and `./script/build_and_run.sh --package release` to create and verify a ZIP for the build machine’s architecture.

## Data sources

- **No quota yet?** Sign in to Codex on this Mac, click the HUD, then refresh. The HUD looks for the CLI bundled with ChatGPT or Codex and the standalone locations `/opt/homebrew/bin/codex`, `/usr/local/bin/codex` and `/usr/bin/codex`. A command available only in your interactive shell may be invisible to the HUD.
- **No chart?** Charts require daily token history from the local app server. The fallback usage request supplies no daily history.
- **Missing activity?** Task detection uses recent events in `~/.codex/sessions`. A custom Codex home can make activity or fallback usage unavailable. Returning to the desktop app acknowledges unread results. Switching to a terminal alone doesn’t clear the badge.
- **Reset count?** It shows banked resets only. Manage eligible resets in [ChatGPT Desktop](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex). A quota reset time is separate from subscription renewal.
- **macOS alerts?** Follow [Apple’s first-launch guidance](https://support.apple.com/en-us/102445). Managed Macs may restrict exceptions. Never disable system-wide protections to install the HUD.

## 中文

[下载安装](../README.zh-CN.md#安装) · [从 1.8.x 升级](RELEASE_NOTES_v2.0.2.md#升级)

### 本机构建

准备 macOS 14 及以上版本、macOS SDK 和 Swift 6。可用免费的 Apple 命令行工具或 Xcode。编译时无需准备第三方包管理器、签名证书或 API 密钥。

1. 运行 `xcrun swift --version`。如果没有安装开发工具，执行 `xcode-select --install`，按系统引导完成安装后再核对版本。
2. 获取发行版源码并构建。

```bash
git clone --depth 1 --branch v2.0.2 https://github.com/yaooop-tech/CodexUsageHUD.git
cd CodexUsageHUD
./script/build_and_run.sh --no-run
open -R "dist/Codex Usage HUD.app"
```

3. 将访达选中的应用拖入「应用程序」并打开。如果没有写入系统目录的权限，可以放到个人主目录下的「应用程序」。

也可以在项目根目录运行 `./script/build_and_run.sh --install`，再执行 `open "/Applications/Codex Usage HUD.app"`。该命令会退出并替换旧版，更新前请看[升级说明](RELEASE_NOTES_v2.0.2.md#升级)。

完整 Xcode 使用 Swift Package Manager，配有 Icon Composer 时会编译分层图标。独立命令行工具使用 `swiftc` 和同款多尺寸图标。两种环境均建议用项目脚本构建。选择完整 Xcode 后可运行 `swift test`，或通过 `./script/build_and_run.sh --package release` 生成并校验适用于构建机器架构的 ZIP。

### 数据来源

<p align="center">
  <img src="../Screenshots/v2.0.2/zh-dark-signin.png" width="348" alt="未登录时的提示">
  <img src="../Screenshots/v2.0.2/zh-dark-account.png" width="348" alt="展开账户后显示演示邮箱">
</p>


- **看不到额度**时，先确认已在本机登录 Codex，然后展开 HUD 刷新。支持 ChatGPT 或 Codex 内置的 CLI，以及 `/opt/homebrew/bin/codex`、`/usr/local/bin/codex`、`/usr/bin/codex`。只有交互式终端能找到的命令，HUD 可能无法识别。
- **看不到图表**时，检查本地服务能否提供每日 Token 历史。备用额度查询不包含每日历史。
- **任务状态缺失**时，检查是否使用了自定义 Codex 目录。HUD 从 `~/.codex/sessions` 读取近期事件。回到桌面应用会确认已读，单独切回终端不会清除角标。
- **额外重置次数**只供查看。请在 [ChatGPT 桌面应用](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex)中管理重置。额度时间与订阅续期日期相互独立。
- **首次启动被拦截**时，参阅 [Apple 安装指南](https://support.apple.com/zh-cn/102445)。单位管理的电脑可能限制单独放行。无需关闭系统安全保护。
