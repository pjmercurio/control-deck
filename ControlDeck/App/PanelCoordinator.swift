import AppKit

/// MenuBarExtra panels only auto-close when the *app* loses focus. Clicking from one of our
/// status items to the other (or into the routing window) keeps the app active, so the first
/// panel would stay open. Whenever any of our windows becomes key, close every other open panel.
final class PanelCoordinator {
    static let shared = PanelCoordinator()
    private var observer: NSObjectProtocol?
    private var resizeObserver: NSObjectProtocol?
    private var mouseMonitor: Any?
    private weak var lastStatusItemWindow: NSWindow?

    func start() {
        guard observer == nil else { return }
        // While a panel is open, SwiftUI spends the first click on another status item just
        // dismissing it. Close the open panel on mouse-down instead, so the same click opens the other one.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = event.window,
                  String(describing: type(of: window)).contains("StatusBarWindow") else { return event }
            let openPanels = NSApp.windows.filter { $0.isVisible && Self.isMenuBarPanel($0) }
            // Same item as the open panel: let SwiftUI toggle it closed as usual.
            if !openPanels.isEmpty && self.lastStatusItemWindow !== window {
                openPanels.forEach { $0.close() }
            }
            self.lastStatusItemWindow = window
            return event
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let key = note.object as? NSWindow else { return }
            for window in NSApp.windows where window !== key && window.isVisible && Self.isMenuBarPanel(window) {
                window.close()
            }
            if Self.isMenuBarPanel(key) { self?.center(key) }
        }
        // Panels grow/shrink with their content (collapsing sections etc.); keep them centred.
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
                                                                object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow, window.isVisible, Self.isMenuBarPanel(window) else { return }
            self?.center(window)
        }
    }

    /// Centre the panel horizontally under the status item that opened it, kept on screen.
    private func center(_ panel: NSWindow) {
        guard let item = lastStatusItemWindow, let screen = item.screen ?? panel.screen else { return }
        let visible = screen.visibleFrame
        var x = item.frame.midX - panel.frame.width / 2
        x = min(max(x, visible.minX + 6), visible.maxX - panel.frame.width - 6)
        guard abs(panel.frame.minX - x) > 0.5 else { return }
        panel.setFrameOrigin(NSPoint(x: x, y: panel.frame.minY))
    }

    /// SwiftUI hosts `.window`-style MenuBarExtra content in a private panel class
    /// whose name contains "MenuBarExtra".
    static func isMenuBarPanel(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).contains("MenuBarExtra")
    }
}
