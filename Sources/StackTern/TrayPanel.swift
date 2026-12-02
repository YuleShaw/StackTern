import CloudCore
import AppKit
import SwiftUI

enum TrayLayout {
    // Both arguments use AppKit's global screen coordinates, measured in points.
    static func frame(anchor: NSRect, visibleFrame: NSRect) -> NSRect {
        let safe = visibleFrame.insetBy(dx: 6, dy: 6)
        let belowIcon = anchor.minY - 5
        let top = belowIcon <= safe.minY ? safe.maxY : min(safe.maxY, belowIcon)
        let width = min(396, safe.width)
        let height = min(504, top - safe.minY)
        let left = min(max((anchor.midX - width / 2).rounded(), safe.minX), safe.maxX - width)
        return NSRect(x: left, y: top - height, width: width, height: height)
    }
}

@MainActor
final class TrayPanel: NSPanel {
    var dismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init<Content: View>(content: Content) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = L10n.text("StackTern 菜单栏")
        isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        animationBehavior = .none
        let backdrop = NSVisualEffectView()
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 15
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true
        contentView = backdrop

        let host = NSHostingView(rootView: content.localizedAppRoot())
        // The usable screen rectangle owns the window size, even during async refresh.
        host.sizingOptions = []
        host.frame = backdrop.bounds
        host.autoresizingMask = [.width, .height]
        backdrop.addSubview(host)
    }

    override func cancelOperation(_ sender: Any?) { dismiss?() }
}
