import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let power = Power()

    /// Closing the window keeps the server running (the iPhone still needs it): quit from the menu bar item or ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        power.apply(Power.keepAwakeWanted)
        MainActor.assumeIsolated { Backend.shared.start() }
        // A plain `kill` (or a shutdown) quits the app the normal way, so the server and database stop with it.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            // Stop the server and the database first: AppKit can decline to quit (an open sheet), and a shutdown
            // will not wait for it.
            MainActor.assumeIsolated { Backend.shared.stop() }
            NSApp.terminate(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
        }
        source.resume()
        termSource = source
    }

    private var termSource: DispatchSourceSignal?

    func applicationWillTerminate(_ notification: Notification) {
        power.apply(false)
        MainActor.assumeIsolated { Backend.shared.stop() }
    }
}

@main
struct MoneyrillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var backend: Backend
    @StateObject private var tailnet: TailnetModel
    @StateObject private var backups: BackupModel
    private let updates = Updates()
    @Environment(\.openWindow) private var openWindow

    init() {
        let b = Backend.shared
        _backend = StateObject(wrappedValue: b)
        _tailnet = StateObject(wrappedValue: TailnetModel(backend: b))
        _backups = StateObject(wrappedValue: BackupModel(backend: b))
    }

    private var statusText: String {
        switch backend.state {
        case .starting(let what): return what + "…"
        case .failed: return "Could not start"
        case .ready: return tailnet.status.state == "running" ? "Running · iPhone can connect" : "Running on this Mac"
        }
    }

    var body: some Scene {
        Window("Moneyrill", id: "main") {
            ContentView(backend: backend, backups: backups)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                if updates.enabled { Button("Check for Updates…") { updates.checkForUpdates() } }
                Button("Open in Browser") {
                    if case .ready(let url) = backend.state { NSWorkspace.shared.open(url) }
                }
                Button("Show Logs") { NSWorkspace.shared.open(Backend.logsDir) }
            }
        }
        MenuBarExtra("Moneyrill", systemImage: "chart.line.uptrend.xyaxis") {
            Text(statusText)
            Divider()
            Button("Open Moneyrill") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            if tailnet.status.state == "needs_login" { Button("Sign in to Tailscale…") { tailnet.openSignIn() } }
            SettingsLink { Text("Settings…") }
            Divider()
            Button("Quit Moneyrill") { NSApp.terminate(nil) }
        }
        Settings { SettingsView(backend: backend, tailnet: tailnet, backups: backups, power: delegate.power) }
    }
}
