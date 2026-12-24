import AppKit
import Foundation
import PasteportCore

@main
struct PasteportMain {
    @MainActor private static let appDelegate = AppDelegate()

    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = appDelegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let showSettingsNotification = Notification.Name("com.kevinzheng.pasteport.showSettings")

    private var model: PasteportModel?
    private var statusItemController: StatusItemController?
    private var settingsWindowController: SettingsWindowController?
    private var signalSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments

        if let snapIdx = args.firstIndex(of: "--snapshot"), args.count > snapIdx + 1 {
            let outputDir = args[snapIdx + 1]
            let code = SnapshotRunner.run(outputDirectory: outputDir)
            exit(code)
        }

        if args.contains("--smoke-test") {
            let exitCode = runSmokeTest()
            exit(exitCode)
        }

        if handOffToRunningInstance() {
            NSApp.terminate(nil)
            return
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowSettingsNotification),
            name: Self.showSettingsNotification,
            object: nil
        )

        let model = PasteportModel()
        let statusItem = StatusItemController(model: model)
        let settingsController = SettingsWindowController(model: model)

        model.onOpenSettings = { [weak settingsController, weak statusItem] in
            statusItem?.closePopover()
            settingsController?.show()
        }
        model.onOpenPopover = { [weak statusItem] in
            statusItem?.openPopover()
        }
        model.onQuit = {
            NSApp.terminate(nil)
        }

        self.model = model
        self.statusItemController = statusItem
        self.settingsWindowController = settingsController

        installSignalHandler()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindowController?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func handleShowSettingsNotification() {
        settingsWindowController?.show()
    }

    private func handOffToRunningInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID }
        guard !others.isEmpty else { return false }
        DistributedNotificationCenter.default().post(
            name: Self.showSettingsNotification,
            object: nil
        )
        return true
    }

    private func installSignalHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            NSApp.terminate(nil)
        }
        source.resume()
        signalSource = source
    }

    private func runSmokeTest() -> Int32 {
        let suiteName = "com.kevinzheng.pasteport.smoke.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fputs("smoke-test failed: could not create isolated UserDefaults\n", stderr)
            return 1
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults)
        var settings = AppSettings()
        let dest = Destination(name: "Smoke Host", host: "example-host")
        settings.upsertDestination(dest, makeDefault: true)
        store.save(settings)

        let reloaded = store.load()
        guard reloaded.activeDestination?.host == "example-host" else {
            fputs("smoke-test failed: settings round-trip mismatch\n", stderr)
            return 1
        }

        let isUIElement = Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool
        guard isUIElement == true else {
            fputs("smoke-test failed: LSUIElement must be true\n", stderr)
            return 1
        }

        let icon = StatusGlyphRenderer.image(for: .idle)
        guard icon.isTemplate, icon.size.width > 0 else {
            fputs("smoke-test failed: status glyph invalid\n", stderr)
            return 1
        }

        print("smoke-test PASS")
        return 0
    }
}
