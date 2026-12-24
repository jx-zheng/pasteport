import AppKit
import Foundation
import SwiftUI

public enum SnapshotRunner {
    @MainActor
    public static func run(outputDirectory: String) -> Int32 {
        let folder = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            fputs("Could not create snapshot directory: \(error)\n", stderr)
            return 1
        }

        let appearances: [(String, ColorScheme, NSAppearance.Name)] = [
            ("dark", .dark, .darkAqua),
            ("light", .light, .aqua)
        ]

        let panelScenarios: [(String, PasteportModel.SnapshotScenario)] = [
            ("panel-ready", .ready),
            ("panel-uploading", .uploading),
            ("panel-success", .success),
            ("panel-error", .error)
        ]

        for (schemeName, scheme, appearanceName) in appearances {
            for (prefix, scenario) in panelScenarios {
                let model = PasteportModel.snapshotModel(scenario: scenario)
                let framed = SnapshotBackdrop(isDark: scheme == .dark, padding: 28) {
                    PanelView(model: model)
                        .environment(\.colorScheme, scheme)
                        .environment(\.controlActiveState, .key)
                        .tint(Color(red: 0.16, green: 0.45, blue: 0.96))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 14, y: 6)
                }
                let url = folder.appendingPathComponent("\(prefix)-\(schemeName).png")
                if !render(framed, appearanceName: appearanceName, to: url, settle: 0.12) {
                    return 1
                }
            }

            let settingsModel = PasteportModel.snapshotModel(scenario: .settings)
            for tab in SettingsTab.allCases {
                let framed = SnapshotBackdrop(isDark: scheme == .dark, padding: 28) {
                    VStack(spacing: 0) {
                        // Subtle native-style title bar chrome for framed settings screenshots
                        HStack(spacing: 7) {
                            Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                            Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                            Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 11, height: 11)
                            Spacer()
                            Text("Pasteport Settings")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Color.clear.frame(width: 47, height: 11)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color(nsColor: .windowBackgroundColor))
                        Divider().opacity(0.6)
                        SettingsView(model: settingsModel, initialTab: tab)
                            .environment(\.colorScheme, scheme)
                            .environment(\.controlActiveState, .key)
                            .tint(Color(red: 0.16, green: 0.45, blue: 0.96))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.48 : 0.18), radius: 16, y: 8)
                }
                let url = folder.appendingPathComponent("settings-\(tab.rawValue)-\(schemeName).png")
                if !render(framed, appearanceName: appearanceName, to: url, settle: 0.15) {
                    return 1
                }
            }
        }
        return 0
    }

    @MainActor
    private static func render<V: View>(
        _ view: V,
        appearanceName: NSAppearance.Name,
        to url: URL,
        settle: TimeInterval
    ) -> Bool {
        let appearance = NSAppearance(named: appearanceName)
        NSApp.activate(ignoringOtherApps: true)
        let host = NSHostingView(rootView: view)
        host.appearance = appearance
        host.layoutSubtreeIfNeeded()
        let size = NSSize(width: ceil(host.fittingSize.width), height: ceil(host.fittingSize.height))
        guard size.width > 10, size.height > 10 else {
            fputs("Snapshot \(url.lastPathComponent) had invalid size \(size)\n", stderr)
            return false
        }
        host.frame = NSRect(origin: .zero, size: size)

        let window = KeyableWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        window.makeKeyAndOrderFront(nil)

        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(settle))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let scale = 2
        let pixelWidth = Int(size.width) * scale
        let pixelHeight = Int(size.height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.close()
            fputs("Could not allocate 2x bitmap for \(url.lastPathComponent)\n", stderr)
            return false
        }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)

        if let png = rep.representation(using: .png, properties: [:]), png.count > 1000 {
            do {
                try png.write(to: url)
                fputs("snapshot \(url.lastPathComponent) (\(pixelWidth)x\(pixelHeight), \(png.count) bytes)\n", stderr)
                window.close()
                return true
            } catch {
                window.close()
                fputs("Could not write \(url.lastPathComponent): \(error)\n", stderr)
                return false
            }
        }

        // Fallback to SwiftUI ImageRenderer if AppKit cacheDisplay yielded empty output on headless runner.
        let renderer = ImageRenderer(content: view)
        renderer.scale = CGFloat(scale)
        renderer.isOpaque = true
        if let cgImage = renderer.cgImage {
            let fallbackRep = NSBitmapImageRep(cgImage: cgImage)
            if let png = fallbackRep.representation(using: .png, properties: [:]) {
                do {
                    try png.write(to: url)
                    fputs("snapshot-fallback \(url.lastPathComponent) (\(cgImage.width)x\(cgImage.height), \(png.count) bytes)\n", stderr)
                    window.close()
                    return true
                } catch {
                    window.close()
                    fputs("Could not write fallback \(url.lastPathComponent): \(error)\n", stderr)
                    return false
                }
            }
        }
        window.close()
        fputs("Failed to render \(url.lastPathComponent)\n", stderr)
        return false
    }
}

private struct SnapshotBackdrop<Content: View>: View {
    let isDark: Bool
    let padding: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.08, green: 0.10, blue: 0.16), Color(red: 0.05, green: 0.06, blue: 0.10)]
                    : [Color(red: 0.90, green: 0.93, blue: 0.98), Color(red: 0.84, green: 0.88, blue: 0.95)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            content
                .padding(padding)
        }
        .fixedSize()
    }
}

private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
