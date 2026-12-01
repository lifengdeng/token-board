import AppKit
import Darwin
import Foundation
import TokenBoardCore

signal(SIGPIPE, SIG_IGN)

let arguments = CommandLine.arguments
let mode = arguments.count > 1 ? arguments[1] : ""

// Ultra-fast CLI/Bridge paths: never spin up NSApplication or SwiftUI.
if mode.hasPrefix("chrome-extension://") {
    exit(BridgeClient.runNativeMessagingHost(origin: mode))
}

if mode == "--claude-statusline" && arguments.count == 3 {
    exit(BridgeClient.runClaudeStatusLine(accountID: arguments[2]))
}

if mode == "--verify-codex" && arguments.count == 2 {
    exit(ChatGPTProvider.verifyHandshake())
}

// GUI Application path
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let capture = (mode == "--capture-demo" && arguments.count == 3)
    if capture {
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let outURL = URL(fileURLWithPath: arguments[2], isDirectory: true)
        exit(BoardPanelController.captureDemo(to: outURL) ? 0 : 1)
    }

    let delegate = TokenBoardAppDelegate(demo: mode == "--demo")
    delegate.opensSettingsOnLaunch = (mode == "--settings")
    app.delegate = delegate
    app.run()
    withExtendedLifetime(delegate) {}
}
