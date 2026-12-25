<p align="center">
  <img src="Screenshots/v2.0.2/app-icon.png" width="104" alt="Codex Usage HUD app icon">
</p>
<h1 align="center">Codex Usage HUD</h1>
<p align="center">
  See how much Codex quota you have left and when tasks finish, right at the edge of your Mac screen.
</p>
<p align="center">
  <strong><a href="https://github.com/yaooop-tech/CodexUsageHUD/releases/download/v2.0.2/CodexUsageHUD-v2.0.2-macos-arm64.zip">Download for Apple silicon ↗</a></strong>
  · <a href="#install">Install</a>
  · <a href="#token-usage">Token usage</a>
  · <a href="#build-from-source">Build from source</a>
  · <a href="README.zh-CN.md">简体中文</a>
</p>
<p align="center">
  macOS 14+ &nbsp; · &nbsp; v2.0.2 &nbsp; · &nbsp; <a href="LICENSE">MIT license</a> &nbsp; · &nbsp; <a href="https://github.com/yaooop-tech/CodexUsageHUD/releases">All releases</a>
</p>

<p align="center">
  <img src="Screenshots/v2.0.2/en-dark-dual-mixed-bottom.png" width="404" alt="Dark HUD with 64% of the five-hour limit and 37% of the weekly limit remaining">
  <img src="Screenshots/v2.0.2/en-light-weekly-bottom.png" width="259" alt="Light HUD with a single weekly limit and 58% remaining">
</p>

> **First launch** · This free, independent project uses an ad hoc signature. The download has no Apple notarization, so macOS may block it. [Read the first-launch steps](#first-launch) before opening the app.

## Install

**Upgrading?** [Read the upgrade notes](docs/RELEASE_NOTES_v2.0.2.md#upgrade) before replacing the old app. If you enabled Claude monitoring in 1.8.x, turn it off in the old app first. Then quit the HUD.

1. Sign in to Codex on your Mac with the desktop app or Codex CLI. The HUD uses your existing session.
2. Download the [Apple silicon ZIP](https://github.com/yaooop-tech/CodexUsageHUD/releases/download/v2.0.2/CodexUsageHUD-v2.0.2-macos-arm64.zip). The download includes the app. You don’t need Xcode to run it.
3. Unzip the file if Safari hasn’t done so already. Drag **Codex Usage HUD.app** into **Applications** and open it there. On first launch, look at the right edge of your screen. The HUD runs without a Dock icon.

### First launch

Confirm the file came from [this project’s release](https://github.com/yaooop-tech/CodexUsageHUD/releases/tag/v2.0.2). If macOS can’t verify the developer and you trust the download, try opening it once, then use **System Settings → Privacy & Security → Open Anyway** if available. Approve only this app. If macOS reports damage or malware, stop. [Apple’s guidance](https://support.apple.com/en-us/102445)

<details>
<summary>Verify the ZIP with SHA-256</summary>

Download the [checksum file](https://github.com/yaooop-tech/CodexUsageHUD/releases/download/v2.0.2/CodexUsageHUD-v2.0.2-macos-arm64.zip.sha256) and keep it next to the original ZIP in Downloads. In Terminal, run

```bash
cd ~/Downloads
shasum -a 256 -c CodexUsageHUD-v2.0.2-macos-arm64.zip.sha256
```

Look for `OK`. If the checksum fails, discard the download. This checks the file against the published checksum. Apple notarization is a separate review.

</details>

## Reading the HUD

**Drag to any screen edge.** The HUD sits above the Dock or below the menu bar when attached horizontally. Click the quota to see details. Pin the panel to keep it open or press Esc to collapse it.

<p align="center">
  <img src="Screenshots/v2.0.2/en-dark-dual-mixed-detail.png" width="352" alt="Task details with one running and two completed tasks, plus five-hour and weekly limits">
  <img src="Screenshots/v2.0.2/en-light-weekly-detail.png" width="352" alt="Weekly-only account with a reset time, reset credits and no active tasks">
</p>

| What you see | What it means |
| --- | --- |
| **5h** and **Weekly** | Percentages show the remaining allowance. The times show when each limit resets. A weekly-only account gets one ring. |
| Blue ring with a green check badge | Work continues. The badge counts finished tasks waiting for review. |
| Green filled circle | All tasks have finished. The number counts unread completions. |
| Question mark or exclamation mark | A task needs your input or has failed. |
| Dotted ring | The last reading is out of date. Open details to check the last sync and retry. |
| Reset arrow and count | Read-only balance of banked resets. Zero means none are available. A dash means the count is unknown. |

<details>
<summary>Compare the side views and task states</summary>

<p align="center">
  <img src="Screenshots/v2.0.2/en-dark-dual-mixed-right.png" width="58" alt="Running with two unread completions">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-dark-dual-confirm-right.png" width="58" alt="Waiting for confirmation">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-light-dual-completed-right.png" width="58" alt="Completed">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-dark-stale-left.png" width="58" alt="Cached data with dotted rings">
  &nbsp; &nbsp;
  <img src="Screenshots/v2.0.2/en-light-weekly-right.png" width="58" alt="Weekly only">
</p>

From left to right, the examples show work in progress, a confirmation request, completion, cached data and a weekly-only account.

</details>

## Token usage

Click **Token usage** in the details panel to see totals, daily averages, peak days and lifetime usage. Choose a range, drag to pan, pinch to zoom or use the arrow keys to inspect a day. The chart appears when Codex provides daily history.

<p align="center">
  <img src="Screenshots/v2.0.2/en-dark-dual-mixed-tokens.png" width="352" alt="Expanded seven-day token chart and four metrics below both quota windows">
  <img src="Screenshots/v2.0.2/en-light-weekly-tokens.png" width="352" alt="Expanded weekly-only view with the same token trend in light mode">
</p>

All screenshots use demo data. Language and theme are independent of the quotas on your account.

## Everyday use

- **Refresh** with ⌘R while details are active. The default interval is two minutes.
- **Customize** the theme, language, refresh interval and launch at login from the **…** menu. Launch at login is enabled by default.
- **Quit** by right-clicking the compact HUD and choosing **Quit**. To uninstall, turn off launch at login, quit and remove the app from Applications.
- **Missing data?** Check the local sign-in and the [supported CLI locations](docs/INSTALL.md#data-sources). Task status is inferred from local Codex events. Returning to the desktop app acknowledges unread results.

## Build from source

Use a Mac with Swift 6 and a macOS SDK. Apple’s free Command Line Tools or Xcode are sufficient. A paid developer account is unnecessary for a local build. From the source directory, run

```bash
./script/build_and_run.sh --no-run
open -R "dist/Codex Usage HUD.app"
```

Finder selects the built app. Drag it to Applications and open it. See the [build and troubleshooting guide](docs/INSTALL.md) for a tagged checkout, command-line installation and tests.

## Privacy and contributions

The HUD uses your local Codex session and reads recent task events. If the local service can’t supply quota data, it can request usage directly from ChatGPT with the existing session. There’s no project-operated backend or analytics. [Read the privacy details](PRIVACY.md).

[Report a problem](https://github.com/yaooop-tech/CodexUsageHUD/issues/new/choose) · [Contribute](CONTRIBUTING.md) · [Security](SECURITY.md) · [Release notes](docs/RELEASE_NOTES_v2.0.2.md)

An independent project by [yaooop-tech](https://github.com/yaooop-tech). OpenAI does not sponsor or endorse it. CodexBar’s public work on quota discovery informed the original research.
