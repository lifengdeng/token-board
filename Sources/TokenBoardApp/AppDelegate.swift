import AppKit
import Combine
import SwiftUI
import TokenBoardCore

@MainActor
final class TokenBoardAppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    var opensSettingsOnLaunch = false

    private var statusItem: NSStatusItem?
    private var boardController: BoardPanelController?
    private var settingsWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    init(demo: Bool) {
        self.model = AppModel(demo: demo)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = makeMenuBarImage()
        item.button?.target = self
        item.button?.action = #selector(toggleBoard(_:))
        item.button?.toolTip = "Token Board"
        item.button?.setAccessibilityLabel("Token Board")
        self.statusItem = item

        let board = BoardPanelController(model: model)
        self.boardController = board

        model.onOpenSettings = { [weak self] in
            self?.showSettings(nil)
        }
        model.onCloseBoard = { [weak self] in
            self?.boardController?.close()
        }

        // Reposition floating board whenever overview/detail or visible account count changes
        model.objectWillChange
            .debounce(for: .milliseconds(25), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.boardController?.isVisible == true else { return }
                self.boardController?.repositionPanel()
            }
            .store(in: &cancellables)

        model.startLifecycle()

        if opensSettingsOnLaunch || model.store.demo || model.store.accounts.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                if self.opensSettingsOnLaunch {
                    self.showSettings(nil)
                } else if self.boardController?.isVisible == false {
                    self.toggleBoard(nil)
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        boardController?.close()
        model.shutdown()
    }

    @objc func toggleBoard(_ sender: Any?) {
        boardController?.toggle(relativeTo: statusItem?.button)
    }

    @objc func showSettings(_ sender: Any?) {
        boardController?.close()
        if settingsWindow == nil {
            let hosting = NSHostingView(rootView: SettingsRootView(model: model))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 552),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Token Board 设置"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.contentView = hosting
            window.center()
            self.settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installMainMenu() {
        let root = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "账号设置…", action: #selector(showSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(withTitle: "退出 Token Board", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        root.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        root.addItem(editItem)

        NSApp.mainMenu = root
    }

    private func makeMenuBarImage() -> NSImage {
        TokenBoardCloverRenderer.makeMenuBarTemplateImage()
    }
}
