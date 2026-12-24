import AppKit
import SwiftUI

/// Hosts SwiftUI popover content with explicit width and `.preferredContentSize`-only sizing
/// so AppKit Auto Layout cannot shift `_NSPopoverWindow` upward from its bottom-left origin.
@MainActor
public final class PopoverHostingController<Content: View>: NSHostingController<Content> {
    public let fixedWidth: CGFloat
    public var onPreferredContentSizeChange: ((NSSize) -> Void)?

    private var lastReportedSize: NSSize = .zero

    public init(rootView: Content, fixedWidth: CGFloat) {
        self.fixedWidth = fixedWidth
        super.init(rootView: rootView)
        self.sizingOptions = [.preferredContentSize]
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func measuredSize(maxHeight: CGFloat? = nil) -> NSSize {
        let fitted = sizeThatFits(in: CGSize(width: fixedWidth, height: 10_000))
        let safeHeight = fitted.height.isFinite ? fitted.height : 80
        var height = ceil(max(safeHeight, 80))
        if let maxHeight, maxHeight > 0 {
            height = min(height, floor(maxHeight))
        }
        return NSSize(width: fixedWidth, height: height)
    }

    public override var preferredContentSize: NSSize {
        didSet {
            reportSizeIfNeeded(preferredContentSize)
        }
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        reportSizeIfNeeded(measuredSize())
    }

    private func reportSizeIfNeeded(_ rawSize: NSSize) {
        guard rawSize.height.isFinite, rawSize.height > 1 else { return }
        let target = NSSize(width: fixedWidth, height: ceil(max(rawSize.height, 80)))
        guard abs(target.width - lastReportedSize.width) > 0.5
            || abs(target.height - lastReportedSize.height) > 0.5 else {
            return
        }
        lastReportedSize = target
        // Defer popover/window frame adjustment until after viewDidLayout finishes.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lastReportedSize == target else { return }
            self.onPreferredContentSizeChange?(target)
        }
    }
}

/// Shared sizing and top-edge anchoring helpers so menu-bar popovers always expand downward.
@MainActor
public enum PopoverSizing {
    public static func maxPopoverHeight(for screen: NSScreen?) -> CGFloat {
        max(240, floor((screen?.visibleFrame.height ?? 800) - 24))
    }

    @discardableResult
    public static func prepareAndShow<V: View>(
        popover: NSPopover,
        hostingController: PopoverHostingController<V>,
        relativeTo positioningRect: NSRect,
        of positioningView: NSView,
        preferredEdge: NSRectEdge = .minY
    ) -> CGFloat? {
        let screen = positioningView.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let maxHeight = maxPopoverHeight(for: screen)
        let initialSize = hostingController.measuredSize(maxHeight: maxHeight)

        popover.contentViewController = hostingController
        hostingController.preferredContentSize = initialSize
        popover.contentSize = initialSize
        popover.show(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge)

        guard let popWindow = popover.contentViewController?.view.window else {
            return nil
        }
        if let visibleFrame = screen?.visibleFrame {
            if popWindow.frame.maxY > visibleFrame.maxY + 0.5 {
                var frame = popWindow.frame
                frame.origin.y = visibleFrame.maxY - frame.height
                popWindow.setFrame(frame, display: true)
            }
            return min(popWindow.frame.maxY, visibleFrame.maxY)
        }
        return popWindow.frame.maxY
    }

    public static func resizeShownPopover(
        _ popover: NSPopover,
        to rawSize: NSSize,
        fixedWidth: CGFloat,
        pinnedTopY: CGFloat?,
        screen: NSScreen?
    ) {
        guard popover.isShown else { return }
        let maxHeight = maxPopoverHeight(for: screen)
        let clamped = NSSize(width: fixedWidth, height: min(ceil(max(rawSize.height, 80)), maxHeight))
        guard abs(popover.contentSize.width - clamped.width) > 0.5
            || abs(popover.contentSize.height - clamped.height) > 0.5 else {
            return
        }

        let initialWindow = popover.contentViewController?.view.window
        let targetMaxY = min(
            pinnedTopY ?? initialWindow?.frame.maxY ?? .greatestFiniteMagnitude,
            screen?.visibleFrame.maxY ?? .greatestFiniteMagnitude
        )

        let wasAnimated = popover.animates
        popover.animates = false
        popover.contentSize = clamped
        popover.animates = wasAnimated

        if let popWindow = popover.contentViewController?.view.window,
           targetMaxY < .greatestFiniteMagnitude,
           abs(popWindow.frame.maxY - targetMaxY) > 0.5 {
            var frame = popWindow.frame
            frame.origin.y = targetMaxY - frame.height
            popWindow.setFrame(frame, display: true)
        }
    }
}
