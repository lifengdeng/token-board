# Token Board

macOS 菜单栏用量工具。账号管理按产品分组，显示各产品的账号数量和每条账号的套餐。界面使用白底和中性灰，跟随系统切换浅色和深色。

## 运行

在装有 Xcode 或 Command Line Tools 的 Mac 上运行：

~~~sh
./Scripts/build.sh
open "dist/Token Board.app"
~~~

首次打开为空。点菜单栏的仪表图标，然后添加账号或查看演示。也可直接启动演示：

~~~sh
open -n -a "$PWD/dist/Token Board.app" --args --demo
~~~

演示读数保存在内存中。可以显示多个同服务同类型账号，独立编辑套餐、续费记录、菜单栏显示和置顶状态。账号管理列表右键可在同一分组内调整顺序。移除仅影响 Token Board 的本机记录。

在「刷新与提醒」中可以启用系统通知。续费日期和自动续费状态用于本地记录和提醒，修改账单时以服务的官方账单页为准。

## 接入

| 服务 | 设置方式 |
|---|---|
| ChatGPT | 安装 Codex 或 ChatGPT 桌面应用。添加时选择 ChatGPT 并打开 OpenAI 登录。登录成功后自动读取账号及可用的套餐和工作区信息。每条记录用独立的 Codex 配置目录。续费日期可在账号创建后填写。 |
| Gemini | 首次安装 Token Board 同步扩展。点「连接 Gemini」，用目标 Google 账号登录打开的 [Gemini 用量页](https://gemini.google.com/usage)。扩展会自动导入账号、套餐及可见的额度。要同步 AI 积分，在同一个 Chrome 个人资料打开 [Google One 积分活动](https://one.google.com/ai/activity)，用相同的 Google 账号点击扩展里的「同步当前用量」。 |
| DeepSeek API | 输入 API Key，点「验证并添加」。首次余额查询成功后自动添加，密钥保存在 macOS 钥匙串。 |
| Claude | 安装 Claude Code，点「使用 Claude 登录」，完成官方浏览器登录后自动添加。账号列表中的「打开」会启动该账号的 Claude Code。官方状态栏在会话收到响应后同步可用额度。 |
| WorkBuddy | 使用和 Gemini 同一个 Chrome 扩展。点「连接 WorkBuddy」并在打开的标签页登录，进入「个人中心 → 套餐与用量」，应用会自动导入账号和积分。 |
| Cursor | 选择 Cursor 订阅或 X 订阅，打开对应的 Spending 或 Usage 页面。首次打开 Token Board 扩展，点「授权并同步」。应用读取页面提供的额度、重置日期和金额。 |

在 Gemini 账号的「编辑 → 额度来源」选择「Antigravity · Gemini 模型」，可以读取同一个 Google 账号在 Antigravity 桌面端的额度。首次使用需在 macOS「隐私与安全性 → 辅助功能」中允许 Token Board，并保持 Antigravity 的 Settings → Models 页面打开。Token Board 在刷新时读取该页显示的 Gemini 模型剩余额度和重置倒计时。Google One 积分仍从浏览器同步。

也可以选择「Antigravity CLI · 本机登录」，用本机 `agy` 当前登录的账号读取 Gemini 模型额度。此来源只用于一条记录，桌面应用和用量页可以关闭。Token Board 启动时刷新一次，默认每 15 分钟刷新，也可以从详情页手动刷新。睡眠唤醒后是否刷新可在「刷新与提醒」设置。读取失败时保留上次成功读数。

完成配对后可以关掉用量页。Chrome 运行时，扩展每 15 分钟临时打开已配对的页面，在账号标识一致时同步读数，然后关掉临时标签页。同服务如果共用同一个用量网址，使用不同的 Chrome 个人资料来区分账号。浏览器关闭或校验失败，会保留上一次读数。套餐显示可手动补充，额度重置时间和金额来自读数来源。

Cursor 支持从 Token Board 面板立即发起刷新。Chrome 扩展会在已配对的个人资料中后台读取用量。失败时，账号详情会显示原因和上次成功读数。

本机数据目录为 ~/Library/Application Support/Token Board。浏览器扩展使用 Chrome Native Messaging 传送已核验的结构化用量，登录由各服务完成。如果移动 App，需要重新打开连接设置，让浏览器辅助程序和 Claude 状态栏使用新路径。

Codex 标记取自官方 macOS 应用，Token Board 将它放在与 Gemini、DeepSeek 图标同尺寸的纯白圆角底上。Cursor 和 WorkBuddy 图标取自官方 macOS 应用，Gemini、DeepSeek 和 Claude 图标取自官方 App Store 发布素材。图标用于识别各服务，商标归各权利方所有。

## 核对

~~~sh
./Scripts/verify.sh
"dist/Token Board.app/Contents/MacOS/TokenBoard" --capture-demo dist/preview
~~~

验证脚本使用样例数据覆盖账号增删、可见性、余额格式、浏览器配对和身份核验、Claude 状态栏输入。机器上有 Codex 时，还会在隔离目录内验证 App Server 握手。验证需要 Python 3 和 Node.js，App 本身无需这两项。

## 分发

构建会生成 `dist/TokenBoard-Chrome.zip`，用于上传 Chrome Web Store。取得商店分配的扩展公钥后，构建时将公钥正文单行传入 `TOKEN_BOARD_CHROME_STORE_PUBLIC_KEY`。该构建会在添加账号时直接打开对应的商店页面，并预先启动账号连接。未提供公钥的本地构建使用随附的开发扩展。

本地构建使用临时签名。公开分发的 macOS 安装包需要 Developer ID 签名和公证。真实账号登录和用量页联调需用对应账户完成。
