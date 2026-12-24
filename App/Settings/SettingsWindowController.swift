import AppKit
import SwiftUI

@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: PasteportModel
    private var window: NSWindow?

    public init(model: PasteportModel) {
        self.model = model
        super.init()
    }

    public func show() {
        model.refreshSettingsSystemState()
        let win = ensureWindow()
        NSApp.activate(ignoringOtherApps: true)
        win.center()
        win.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        closing.contentViewController = nil
        closing.delegate = nil
        window = nil
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let view = SettingsView(model: model)
        let host = NSHostingController(rootView: view)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 580),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Pasteport Settings"
        win.contentViewController = host
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.setContentSize(NSSize(width: 600, height: 580))
        window = win
        return win
    }
}
