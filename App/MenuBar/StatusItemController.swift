import AppKit
import Combine
import SwiftUI

@MainActor
public final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: PasteportModel
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var anchorTopY: CGFloat?
    private var cancellable: AnyCancellable?
    private lazy var contextMenu: NSMenu = buildContextMenu()

    public init(model: PasteportModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        if let button = statusItem.button {
            button.image = StatusGlyphRenderer.image(for: model.statusGlyphState)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Pasteport")
        }

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        cancellable = model.$statusGlyphState
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                self?.statusItem.button?.image = StatusGlyphRenderer.image(for: state)
            }
    }

    public func openPopover() {
        guard let button = statusItem.button else { return }
        if !popover.isShown {
            showPopover(from: button)
        }
    }

    public func closePopover() {
        popover.performClose(nil)
    }

    public func popoverDidClose(_ notification: Notification) {
        // Release the SwiftUI hosting hierarchy and preview thumbnail while idle.
        popover.contentViewController = nil
        popover.contentSize = .zero
        anchorTopY = nil
        model.releasePreviewMemoryIfIdle()
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(from: sender)
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = contextMenu
            sender.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover(from: button)
        }
    }

    private func showPopover(from button: NSStatusBarButton) {
        // Read clipboard only when user explicitly opens the panel, and build view tree lazily.
        model.refreshClipboardPreview()
        let hosting = PopoverHostingController(
            rootView: PanelView(model: model),
            fixedWidth: PanelView.panelWidth
        )
        hosting.onPreferredContentSizeChange = { [weak self, weak button] newSize in
            guard let self else { return }
            let screen = button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
            PopoverSizing.resizeShownPopover(
                self.popover,
                to: newSize,
                fixedWidth: PanelView.panelWidth,
                pinnedTopY: self.anchorTopY,
                screen: screen
            )
        }
        NSApp.activate(ignoringOtherApps: true)
        anchorTopY = PopoverSizing.prepareAndShow(
            popover: popover,
            hostingController: hosting,
            relativeTo: button.bounds,
            of: button,
            preferredEdge: .minY
        )
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let upload = NSMenuItem(title: "Upload Clipboard", action: #selector(menuUpload), keyEquivalent: "")
        upload.target = self
        menu.addItem(upload)

        let settings = NSMenuItem(title: "Settings…", action: #selector(menuSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Pasteport", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc private func menuUpload() {
        model.triggerUploadFromHotkey()
    }

    @objc private func menuSettings() {
        model.onOpenSettings?()
    }

    @objc private func menuQuit() {
        model.onQuit?()
    }
}
