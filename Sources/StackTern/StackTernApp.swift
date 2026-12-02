import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class StackTernApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private lazy var desk = Desk()
    private var status: NSStatusItem!
    private lazy var menuMark: NSImage? = {
        let image = Bundle.main.image(forResource: "TernTemplate")
            ?? NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "StackTern")
        image?.size = NSSize(width: 19, height: 19)
        image?.isTemplate = true
        return image
    }()
    private lazy var tray = TrayPanel(content: TrayView(desk: desk) { [weak self] tab in self?.showWindow(tab) })
    private var outsideClick: Any?
    private var workspace: NSWindow?
    private var modelChanges: AnyCancellable?
    private var selectionChanges: AnyCancellable?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = StackTernApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let saved = UserDefaults.standard.string(forKey: AppAppearance.preferenceKey)
        (saved.flatMap(AppAppearance.init(rawValue:)) ?? .system).apply()
        configureMenus()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.target = self
        status.button?.action = #selector(toggleTray)
        NotificationCenter.default.addObserver(self, selector: #selector(closeTray),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(closeTray),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(closeTray),
            name: NSApplication.didResignActiveNotification, object: NSApp)
        tray.dismiss = { [weak self] in self?.closeTray() }
        selectionChanges = desk.$workers.sink { [weak self] model in
            self?.modelChanges = model.objectWillChange.sink { [weak self] in
                DispatchQueue.main.async { self?.updateStatus() }
            }
            DispatchQueue.main.async { self?.updateStatus() }
        }
        updateStatus()
        if desk.credentialProblem != nil { showWindow(.services) }
        else if desk.profiles.isEmpty && desk.services.profiles.isEmpty { showWindow(.home) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(desk.section)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func toggleTray() {
        if tray.isVisible { closeTray(); return }
        guard let button = status.button, let window = button.window else { return }
        var anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        var screen = window.screen
        // Secondary menu bars can forward a click to the primary status item's window.
        if let event = NSApp.currentEvent, [.leftMouseUp, .leftMouseDown].contains(event.type) {
            let pointer = NSEvent.mouseLocation
            if let clicked = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
               !anchor.insetBy(dx: -2, dy: -2).contains(pointer) {
                let barHeight = NSStatusBar.system.thickness
                if pointer.y >= clicked.frame.maxY - max(barHeight, clicked.safeAreaInsets.top) - 2 {
                    screen = clicked
                    anchor = NSRect(x: pointer.x, y: min(clicked.frame.maxY - barHeight, clicked.visibleFrame.maxY),
                                    width: 0, height: barHeight)
                }
            }
        }
        guard let screen else { return }
        desk.showingTrayWorkers = false
        tray.setFrame(TrayLayout.frame(anchor: anchor, visibleFrame: screen.visibleFrame), display: true)
        tray.makeKeyAndOrderFront(nil)
        status.button?.highlight(true)
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.closeTray()
        }
    }

    @objc private func closeTray() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick); self.outsideClick = nil }
        tray.orderOut(nil)
        status.button?.highlight(false)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if tray.isVisible, (notification.object as? NSWindow) === workspace { closeTray() }
    }

    private func updateStatus() {
        let model = desk.workers
        let button = status.button
        button?.image = menuMark
        var indicators: [String] = []
        if desk.credentialProblem != nil || model.error != nil || model.unreadableCount > 0 {
            indicators.append("!")
        } else if model.activeCount > 0 {
            indicators.append("↻")
        }
        if model.failureCount > 0 { indicators.append(String(model.failureCount)) }
        button?.title = indicators.isEmpty ? "" : " " + indicators.joined(separator: " ")
        button?.toolTip = ["StackTern", desk.current?.name, model.error ?? desk.credentialProblem,
                           model.lastUpdated.map { _ in "\(model.failureCount) 个构建失败，\(model.activeCount) 个进行中，\(model.unreadableCount) 个状态读取失败" }]
            .compactMap { $0 }.joined(separator: " · ")
        button?.setAccessibilityLabel("StackTern")
    }

    private func showWindow(_ tab: SectionTab) {
        closeTray()
        desk.section = tab
        if workspace == nil {
            let view = NSHostingController(rootView: Workspace(desk: desk))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 910, height: 610),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "StackTern"
            window.delegate = self
            window.contentViewController = view
            window.setContentSize(NSSize(width: 910, height: 610))
            window.minSize = NSSize(width: 770, height: 545)
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            if !window.setFrameUsingName("EdgeDeskWorkspace") { window.center() }
            window.setFrameAutosaveName("EdgeDeskWorkspace")
            workspace = window
        }
        NSApp.activate(ignoringOtherApps: true)
        workspace?.deminiaturize(nil)
        workspace?.makeKeyAndOrderFront(nil)
    }

    private func configureMenus() {
        let main = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "退出 StackTern", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = main.addItem(withTitle: "StackTern", action: nil, keyEquivalent: "")
        item.submenu = application
        let edit = NSMenu(title: "编辑")
        for (title, action, key) in [("剪切", "cut:", "x"), ("复制", "copy:", "c"),
                                     ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        let window = NSMenu(title: "窗口")
        window.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "窗口", action: nil, keyEquivalent: "").submenu = window
        NSApp.mainMenu = main
    }
}
