import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var backend: Backend?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { backend?.stop() }
    }
}

@main
struct MoneyrillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var backend = Backend()

    var body: some Scene {
        WindowGroup {
            ContentView(backend: backend)
                .onAppear {
                    delegate.backend = backend
                    if case .starting = backend.state { backend.start() }
                }
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Open in Browser") {
                    if case .ready(let url) = backend.state { NSWorkspace.shared.open(url) }
                }
                Button("Show Logs") { NSWorkspace.shared.open(Backend.logsDir) }
            }
        }
        Settings { SettingsView(backend: backend) }
    }
}
