import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class EdgeDeskApp: NSObject, NSApplicationDelegate {
    private lazy var desk = Desk()
    private var status: NSStatusItem!
    private let popover = NSPopover()
    private var workspace: NSWindow?
    private var modelChanges: AnyCancellable?
    private var selectionChanges: AnyCancellable?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = EdgeDeskApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenus()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.target = self
        status.button?.action = #selector(toggleTray)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: TrayView(desk: desk) { [weak self] tab in
            self?.showWindow(tab)
        })
        selectionChanges = desk.$workers.sink { [weak self] model in
            self?.modelChanges = model.objectWillChange.sink { [weak self] in
                DispatchQueue.main.async { self?.updateStatus() }
            }
            DispatchQueue.main.async { self?.updateStatus() }
        }
        updateStatus()
        if desk.profiles.isEmpty || desk.credentialProblem != nil { showWindow(.accounts) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(desk.section)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func toggleTray() {
        guard let button = status.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateStatus() {
        let model = desk.workers
        let icon: String
        if desk.credentialProblem != nil || model.error != nil || model.unreadableCount > 0 { icon = "exclamationmark.icloud" }
        else if model.failureCount > 0 { icon = "xmark.icloud" }
        else if model.activeCount > 0 { icon = "arrow.triangle.2.circlepath.icloud" }
        else { icon = "cloud" }
        let button = status.button
        let image = NSImage(systemSymbolName: icon, accessibilityDescription: "EdgeDesk")
            ?? NSImage(systemSymbolName: "cloud", accessibilityDescription: "EdgeDesk")
        image?.isTemplate = true
        button?.image = image
        button?.title = model.failureCount > 0 ? " \(model.failureCount)" : ""
        button?.toolTip = ["EdgeDesk", desk.current?.name, model.error ?? desk.credentialProblem,
                           model.lastUpdated.map { _ in "\(model.failureCount) 个构建失败，\(model.activeCount) 个进行中，\(model.unreadableCount) 个状态读取失败" }]
            .compactMap { $0 }.joined(separator: " · ")
        button?.setAccessibilityLabel("EdgeDesk")
    }

    private func showWindow(_ tab: SectionTab) {
        popover.performClose(nil)
        desk.section = desk.profiles.isEmpty ? .accounts : tab
        if workspace == nil {
            let view = NSHostingController(rootView: Workspace(desk: desk))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 910, height: 610),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "EdgeDesk"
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
        application.addItem(withTitle: "退出 EdgeDesk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = main.addItem(withTitle: "EdgeDesk", action: nil, keyEquivalent: "")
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
