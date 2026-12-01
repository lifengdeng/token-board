import AppKit
import SwiftUI
import TokenBoardCore

private let boardCornerRadius: CGFloat = 17
private let boardShadowPadding: CGFloat = 20

private final class KeyableBoardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class BoardShadowContainerView: NSView {
    var glassRect: NSRect {
        bounds.insetBy(dx: boardShadowPadding, dy: boardShadowPadding)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rim = NSBezierPath(roundedRect: glassRect, xRadius: boardCornerRadius, yRadius: boardCornerRadius)
        let exterior = NSBezierPath(rect: bounds)
        exterior.append(rim)
        exterior.windingRule = .evenOdd

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.27)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        NSGraphicsContext.saveGraphicsState()
        exterior.addClip()
        shadow.set()
        NSColor.black.setFill()
        rim.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class BoardPanelController {
    private let model: AppModel
    private var panel: KeyableBoardPanel?
    private var hostingView: NSHostingView<BoardRootView>?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var sizeObserver: NSKeyValueObservation?
    private weak var statusButton: NSStatusBarButton?

    init(model: AppModel) {
        self.model = model
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle(relativeTo button: NSStatusBarButton?) {
        self.statusButton = button
        if isVisible {
            close()
            return
        }
        show(relativeTo: button)
    }

    func show(relativeTo button: NSStatusBarButton?) {
        self.statusButton = button
        model.overviewAccountID = nil

        if panel == nil {
            let p = KeyableBoardPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 220),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.title = "Token Board"
            p.level = .statusBar
            p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hidesOnDeactivate = false
            self.panel = p

            let hosting = NSHostingView(rootView: BoardRootView(model: model))
            self.hostingView = hosting
            installMaterialSurface(content: hosting, on: p)
        }

        repositionPanel()
        panel?.makeKeyAndOrderFront(nil)
        installEventMonitors()
    }

    func close() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        panel?.orderOut(nil)
        model.overviewAccountID = nil
    }

    func repositionPanel() {
        guard let panel, let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let contentSize = NSSize(width: 460, height: max(96, min(520, fitting.height)))
        let usesWindowShadow = panel.hasShadow
        let padding: CGFloat = usesWindowShadow ? 0 : boardShadowPadding
        let surfaceSize = NSSize(width: contentSize.width + 2 * padding, height: contentSize.height + 2 * padding)

        let anchor: NSRect
        let screen: NSScreen?
        if let button = statusButton, let menuWindow = button.window {
            anchor = menuWindow.convertToScreen(button.convert(button.bounds, to: nil))
            screen = menuWindow.screen
        } else {
            let fallback = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
            anchor = NSRect(x: fallback.maxX - 80, y: fallback.maxY, width: 24, height: 24)
            screen = NSScreen.main
        }

        let usable = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let inset = max(8, padding)
        let x = max(usable.minX + inset, min(anchor.midX - contentSize.width / 2, usable.maxX - contentSize.width - inset))
        let top = min(anchor.minY, usable.maxY) - (usesWindowShadow ? 5 : 8)
        let y = max(usable.minY + inset, top - contentSize.height)

        panel.setFrame(NSRect(x: round(x) - padding, y: round(y) - padding, width: surfaceSize.width, height: surfaceSize.height), display: true)
        if let shadowContainer = panel.contentView as? BoardShadowContainerView,
           let material = shadowContainer.subviews.first {
            material.frame = shadowContainer.glassRect
        }
        if panel.hasShadow {
            panel.invalidateShadow()
        }
    }

    private func installMaterialSurface(content: NSView, on panel: NSPanel) {
        content.autoresizingMask = [.width, .height]
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: content.bounds)
            glass.setValue(boardCornerRadius, forKey: "cornerRadius")
            glass.setValue(content, forKey: "contentView")
            glass.wantsLayer = true
            glass.layer?.cornerRadius = boardCornerRadius
            glass.layer?.masksToBounds = true
            glass.autoresizingMask = [.width, .height]

            let shadowView = BoardShadowContainerView(frame: content.bounds.insetBy(dx: -boardShadowPadding, dy: -boardShadowPadding))
            glass.frame = shadowView.glassRect
            shadowView.addSubview(glass)
            panel.hasShadow = false
            panel.contentView = shadowView
        } else {
            let popover = NSVisualEffectView(frame: content.bounds)
            popover.material = .popover
            popover.blendingMode = .behindWindow
            popover.state = .active
            popover.maskImage = Self.makeRoundedMask()
            popover.wantsLayer = true
            popover.layer?.cornerRadius = boardCornerRadius
            popover.layer?.masksToBounds = true
            popover.addSubview(content)
            panel.hasShadow = true
            panel.contentView = popover
        }
    }

    private static func makeRoundedMask() -> NSImage {
        let side = boardCornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: boardCornerRadius, yRadius: boardCornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: boardCornerRadius, left: boardCornerRadius, bottom: boardCornerRadius, right: boardCornerRadius)
        image.resizingMode = .stretch
        return image
    }

    private func installEventMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            Task { @MainActor [weak self] in self?.close() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    if self.model.overviewAccountID != nil {
                        self.model.overviewAccountID = nil
                        DispatchQueue.main.async { self.repositionPanel() }
                    } else {
                        self.close()
                    }
                    return nil
                }
                return event
            }
            if event.window !== self.statusButton?.window {
                var inside = (event.window === self.panel)
                if inside, let shadowView = self.panel?.contentView as? BoardShadowContainerView {
                    let point = shadowView.convert(event.locationInWindow, from: nil)
                    inside = shadowView.glassRect.contains(point)
                }
                if !inside { self.close() }
            }
            return event
        }
    }

    // MARK: - Demo Screenshot Capture

    static func captureDemo(to directory: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return false
        }

        let model = AppModel(demo: true)
        let original = NSApp.appearance

        func render<V: View>(_ view: V, size: NSSize, filename: String) -> Bool {
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(origin: .zero, size: size)
            let win = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.contentView = hosting
            win.setFrameOrigin(NSPoint(x: -9000, y: -9000))
            win.orderBack(nil)
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            let actual = hosting.bounds
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(actual.width * 2),
                pixelsHigh: Int(actual.height * 2),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                win.orderOut(nil)
                return false
            }
            rep.size = actual.size
            hosting.cacheDisplay(in: actual, to: rep)
            win.orderOut(nil)
            guard let png = rep.representation(using: .png, properties: [:]) else { return false }
            return (try? png.write(to: directory.appendingPathComponent(filename), options: .atomic)) != nil
        }

        NSApp.appearance = NSAppearance(named: .aqua)
        let ok1 = render(OverviewBoardView(model: model).background(TBColors.surface), size: NSSize(width: 460, height: 390), filename: "overview.png")
        let ok2 = render(SettingsRootView(model: model), size: NSSize(width: 800, height: 552), filename: "accounts.png")
        var ok3 = true
        if let first = model.store.accounts.first {
            ok3 = render(AccountDetailView(model: model, account: first).background(TBColors.surface), size: NSSize(width: 460, height: 320), filename: "detail.png")
        }
        model.showPreferences = true
        let ok4 = render(SettingsRootView(model: model), size: NSSize(width: 800, height: 552), filename: "preferences.png")
        model.showPreferences = false

        NSApp.appearance = NSAppearance(named: .darkAqua)
        let ok5 = render(OverviewBoardView(model: model).background(TBColors.surface), size: NSSize(width: 460, height: 390), filename: "overview-dark.png")
        NSApp.appearance = original
        return ok1 && ok2 && ok3 && ok4 && ok5
    }
}
