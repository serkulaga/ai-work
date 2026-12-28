import DozebotCore
import AppKit
import ServiceManagement

@main
enum DozebotApp {
    private static var delegate: AppDelegate?

    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            #if DEBUG
            if let folder = Pictures.requestedFolder { return Pictures.save(to: folder) }
            if let folder = AppIcon.requestedFolder { return try! AppIcon.save(to: folder) }
            #endif
            let delegate = AppDelegate()
            Self.delegate = delegate  // NSApplication holds its delegate weakly
            app.delegate = delegate
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = TestMode.folder.map { AppModel(defaults: TestMode.defaults, reader: ClaudeReader(home: $0)) } ?? AppModel()
    private var statusItem: StatusItem?
    private var windows: Windows?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let windows = Windows(model: model)
        self.windows = windows
        statusItem = StatusItem(model: model, openSettings: { windows.openSettings() })
        quitOnSignals()
        model.start()

        if TestMode.isOn { return }
        updateStartAtLogin()
        if !UserDefaults.standard.bool(forKey: "setupShown") {
            UserDefaults.standard.set(true, forKey: "setupShown")
            if !SleepControl.has(.lid) { windows.openSetup() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    /// Before 0.3.0 this was AI Work.app, and macOS would go on looking for that at login. Registering again saves where the app is now.
    private func updateStartAtLogin() {
        let service = SMAppService.mainApp
        guard service.status == .enabled else { return }
        do { try service.register() } catch { NSLog("Dozebot: start at login: %@", error.localizedDescription) }
    }

    /// `make install` ends the app with a signal. Without this, sleep could stay turned off after it.
    private func quitOnSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }
}
