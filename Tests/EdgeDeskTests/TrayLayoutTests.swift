import Foundation
import Testing
@testable import EdgeDesk

struct TrayLayoutTests {
    @Test func panelFitsScreensAndMenuBarEdges() {
        let screens = [
            NSRect(x: 0, y: 95, width: 1512, height: 854),
            NSRect(x: -1366, y: 0, width: 1366, height: 745),
            NSRect(x: 75, y: 982, width: 1920, height: 1020),
            NSRect(x: 0, y: -768, width: 1024, height: 743),
            NSRect(x: -320, y: -360, width: 320, height: 325)
        ]
        for screen in screens {
            for x in [screen.minX, screen.midX, screen.maxX - 24] {
                let icon = NSRect(x: x, y: screen.maxY, width: 24, height: 24)
                for connected in [false, true] {
                    let panel = TrayLayout.frame(anchor: icon, visibleFrame: screen, connected: connected)
                    #expect(screen.insetBy(dx: 6, dy: 6).contains(panel))
                    #expect(panel.maxY <= icon.minY)
                    #expect(panel.width == min(396, screen.width - 12))
                    #expect(panel.height == min(connected ? 504 : 228, screen.height - 12))
                }
            }
        }
    }

    @Test func reopeningAndLoadingKeepTheSameTopEdgeWithAutoHiddenMenuBar() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let revealedIcon = CGRect(x: 1060, y: 876, width: 24, height: 24)
        let empty = TrayLayout.frame(anchor: revealedIcon, visibleFrame: screen, connected: false)
        let loaded = TrayLayout.frame(anchor: revealedIcon, visibleFrame: screen, connected: true)
        #expect(loaded.maxY == empty.maxY)
        #expect(loaded.maxY == 871)
        #expect(loaded.midX == revealedIcon.midX)
        #expect(loaded == TrayLayout.frame(anchor: revealedIcon, visibleFrame: screen, connected: true))
    }
}
