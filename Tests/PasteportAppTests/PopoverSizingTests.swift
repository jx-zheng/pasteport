import AppKit
import SwiftUI
import XCTest

@MainActor
final class PopoverSizingTests: XCTestCase {
    private final class ExpandingState: ObservableObject {
        @Published var showExtraRows = false
    }

    private struct ExpandingView: View {
        @ObservedObject var state: ExpandingState

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("Header")
                    .font(.headline)
                Text("Base content row")
                if state.showExtraRows {
                    ForEach(0..<6, id: \.self) { index in
                        Text("Dynamic row \(index)")
                            .frame(height: 22)
                    }
                }
                Text("Footer")
            }
            .padding(14)
            .frame(width: 372)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    func testPopoverGrowsDownwardWithoutClippingTopEdge() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No screen available for popover geometry test")
        }
        let visible = screen.visibleFrame
        let anchorWindow = makeTopAnchorWindow(on: visible)
        let anchorView = anchorWindow.contentView!
        let state = ExpandingState()
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false

        defer {
            popover.close()
            popover.contentViewController = nil
            anchorWindow.close()
        }

        let hosting = PopoverHostingController(rootView: ExpandingView(state: state), fixedWidth: 372)
        var anchorTopY: CGFloat?
        hosting.onPreferredContentSizeChange = { newSize in
            PopoverSizing.resizeShownPopover(
                popover,
                to: newSize,
                fixedWidth: 372,
                pinnedTopY: anchorTopY,
                screen: screen
            )
        }

        anchorTopY = PopoverSizing.prepareAndShow(
            popover: popover,
            hostingController: hosting,
            relativeTo: anchorView.bounds,
            of: anchorView,
            preferredEdge: .minY
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        guard let popWindow = popover.contentViewController?.view.window else {
            return XCTFail("Expected popover window to be created")
        }
        let beforeFrame = popWindow.frame

        state.showExtraRows = true
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))

        let afterFrame = popWindow.frame
        XCTAssertGreaterThan(afterFrame.height, beforeFrame.height + 100, "before=\(beforeFrame) after=\(afterFrame)")
        XCTAssertLessThanOrEqual(abs(afterFrame.maxY - beforeFrame.maxY), 2.0, "Top edge moved: before=\(beforeFrame) after=\(afterFrame)")
        XCTAssertLessThan(afterFrame.minY, beforeFrame.minY - 100, "Bottom edge did not expand downward: before=\(beforeFrame) after=\(afterFrame)")
        XCTAssertLessThanOrEqual(afterFrame.maxY, visible.maxY + 2.0, "Popover clipped above visibleFrame: \(afterFrame) visible=\(visible)")
    }

    func testReopeningPopoverWithTallerContentDoesNotClipTopEdge() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No screen available for popover geometry test")
        }
        let visible = screen.visibleFrame
        let anchorWindow = makeTopAnchorWindow(on: visible)
        let anchorView = anchorWindow.contentView!
        let state = ExpandingState()
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false

        defer {
            popover.close()
            popover.contentViewController = nil
            anchorWindow.close()
        }

        let shortHost = PopoverHostingController(rootView: ExpandingView(state: state), fixedWidth: 372)
        let shortTopY = PopoverSizing.prepareAndShow(
            popover: popover,
            hostingController: shortHost,
            relativeTo: anchorView.bounds,
            of: anchorView,
            preferredEdge: .minY
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        guard let firstWindow = popover.contentViewController?.view.window else {
            return XCTFail("Expected initial popover window")
        }
        let shortFrame = firstWindow.frame

        popover.close()
        popover.contentViewController = nil
        popover.contentSize = .zero

        state.showExtraRows = true
        let tallHost = PopoverHostingController(rootView: ExpandingView(state: state), fixedWidth: 372)
        var reopenedTopY: CGFloat? = shortTopY
        tallHost.onPreferredContentSizeChange = { newSize in
            PopoverSizing.resizeShownPopover(
                popover,
                to: newSize,
                fixedWidth: 372,
                pinnedTopY: reopenedTopY,
                screen: screen
            )
        }
        reopenedTopY = PopoverSizing.prepareAndShow(
            popover: popover,
            hostingController: tallHost,
            relativeTo: anchorView.bounds,
            of: anchorView,
            preferredEdge: .minY
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        guard let secondWindow = popover.contentViewController?.view.window else {
            return XCTFail("Expected reopened popover window")
        }
        let reopenedFrame = secondWindow.frame
        XCTAssertGreaterThan(reopenedFrame.height, shortFrame.height + 100, "short=\(shortFrame) reopened=\(reopenedFrame)")
        XCTAssertLessThanOrEqual(reopenedFrame.maxY, visible.maxY + 2.0, "Reopened popover clipped above visibleFrame: \(reopenedFrame) visible=\(visible)")
        XCTAssertLessThanOrEqual(abs(reopenedFrame.maxY - shortFrame.maxY), 2.0, "Top edge shifted on reopen: short=\(shortFrame) reopened=\(reopenedFrame)")
    }

    private func makeTopAnchorWindow(on visible: NSRect) -> NSWindow {
        let anchorRect = NSRect(x: visible.midX - 18, y: visible.maxY - 24, width: 36, height: 24)
        let window = NSWindow(
            contentRect: anchorRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(origin: .zero, size: anchorRect.size))
        window.orderFrontRegardless()
        return window
    }
}
