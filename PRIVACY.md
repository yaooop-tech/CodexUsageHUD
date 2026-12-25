# Privacy

Codex Usage HUD is a local macOS utility for Codex. The release archive contains the executable, its icon, bundle metadata and code signature. It contains no account data, usage history or personal settings.

## What it reads

- The local Codex app server supplies quota windows, reset credits, account information and token history. The HUD checks the signature of the bundled Codex executable locally. Standalone CLI installations in standard locations can also be used. If quota retrieval fails, the existing Codex OAuth session in `~/.codex/auth.json` can be used for read-only usage requests to ChatGPT.
- The activity monitor reads recent local Codex session events to identify running tasks, results, confirmation requests and errors. It groups child tasks with their parent. Session text and prompts are never uploaded by the HUD.
- The local app activation monitor clears unread activity when returning to Codex. When needed, a temporary mouse-down listener checks for an interaction with the foreground Codex app. The HUD does not record clicks or text.

## What it stores

HUD preferences include theme, language, refresh interval, login preference, screen edge, position and the last single-window layout. Live quota and task data are held in memory. When available, the account email, plan, user and workspace identifiers help isolate the current session’s cached data. These values are kept in memory. Upgrading removes a legacy preference named `subscription.apple.review` that stored a local billing note in version 2.0.0.

## What it opens

The task card can switch to the installed desktop app. Reset balances are read-only. The HUD never submits a reset, requests App Store billing details, reads the App Store window or changes a subscription. It does not request Accessibility permission for these features.

There is no project-operated backend, analytics SDK or auto-update service. Remove account details, tokens and private screenshots before submitting a support request.

## 中文

HUD 从本机 Codex 服务取得额度、可用重置次数、账户资料和 Token 历史。额度查询失败时，可使用 `~/.codex/auth.json` 中已有的登录信息直接向 ChatGPT 发送只读用量请求。项目没有自建后端、分析 SDK 或自动更新服务。

任务状态来自 `~/.codex/sessions` 中近期会话事件。HUD 不上传提示词或会话文本。切回 Codex 时会确认已完成任务。必要时使用临时鼠标事件监听来识别与前台 Codex 的交互，不记录点击内容和键入文字。

本机偏好包含外观、语言、刷新、登录启动、屏幕位置和上次额度布局。用量、任务及用于区分账户和工作区的标识只保留在内存中。升级会移除 2.0.0 的本地续期备注。HUD 不读取 App Store 窗口，不变更订阅，也不会执行重置。

反馈问题时，请先遮盖账户、凭据、会话内容和其他隐私信息。
