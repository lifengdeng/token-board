# Token Board

macOS 原生菜单栏 AI 账号额度与重置倒计时监控工具（Swift + SwiftUI）。账号管理按产品分组，支持浅色/深色自适应与毛玻璃（Liquid Glass / Popover）菜单栏浮动面板。

## 运行

在装有 Xcode 或 Command Line Tools（macOS 13+）的 Mac 上运行：

```sh
./Scripts/build.sh
open "dist/Token Board.app"
```

首次打开为空。点菜单栏的仪表图标，然后添加账号或查看演示。也可直接启动演示：

```sh
open -n -a "$PWD/dist/Token Board.app" --args --demo
```

演示读数保存在内存中。可以添加多个同服务账号，独立编辑套餐、续费记录、菜单栏显示和置顶状态；账号列表支持右键刷新与同分组内排序。移除账号时会自动清理对应的本地隔离目录与本机钥匙串/CLI 登录凭证，不影响云端服务账号。

## 架构概览

- **核心模块 (`Sources/TokenBoardCore`)**：强类型 `Codable` 模型、自动向下兼容 v1 配置迁移、统一 `ProviderAdapter` 协议与 7 个独立服务实现、基于本机 Unix Domain Socket（`/tmp/tokenboard-<hash>.sock`，`0600` 权限 + `getpeereid` UID 校验）的实时跨进程通信、以及带超时回收的异步子进程管理。
- **界面层 (`Sources/TokenBoardApp`)**：SwiftUI 声明式视图 + `TimelineView` 局部倒计时更新 + `NSCache` 图标缓存 + 极速 CLI 入口分流（Native Messaging 与 Claude StatusLine 不启动 GUI）。
- **Chrome 扩展 (`Extension`)**：MV3 扩展，Cursor 优先调用官方前端 JSON API 零弹窗读取（DOM 解析作为兜底），通过 Native Messaging 长连接与主 App 实时双向同步。

## 接入服务

| 服务 | 接入方式 |
|---|---|
| ChatGPT | 安装 Codex CLI 或 ChatGPT 桌面应用，完成官方 OpenAI 登录后自动读取额度与套餐。每个账号使用独立的 Codex 目录隔离。 |
| Gemini | 支持「Gemini 网页（Chrome 扩展同步 + Google One 积分）」或「Antigravity CLI（本机 `agy` 登录）」，无需辅助功能权限。 |
| DeepSeek API | 输入 API Key 验证余额并添加，密钥保存在 macOS 系统钥匙串。 |
| Claude | 安装 Claude Code，完成官方浏览器登录后通过独立配置目录启动，并由状态栏命令实时推送额度。 |
| WorkBuddy | 通过 Chrome 扩展自动识别并同步「个人中心 → 套餐与用量」积分与到期时间。 |
| Cursor | 通过 Chrome 扩展授权后优先调用站点用量 API 后台同步，支持从面板一键主动刷新。 |
| Grok | 独立服务，通过 Chrome 扩展同步 `grok.com/dashboard` 用量与预付余额。 |

## 验证与预览

```sh
./Scripts/verify.sh
"dist/Token Board.app/Contents/MacOS/TokenBoard" --capture-demo dist/preview
```

验证脚本会执行：最新 `.app` 编译、Swift 核心单元测试、Chrome 扩展解析与 API 优先/兜底测试、Native Messaging 与 Claude StatusLine 端到端测试、SwiftUI 演示视图渲染测试，以及隔离环境 Codex App Server 握手验证。

## 分发

构建会生成 `dist/TokenBoard-Chrome.zip`，用于上传 Chrome Web Store。取得商店分配的扩展公钥后，构建时将公钥正文单行传入 `TOKEN_BOARD_CHROME_STORE_PUBLIC_KEY`。本地构建使用临时签名；公开分发需要 Developer ID 签名与公证。
