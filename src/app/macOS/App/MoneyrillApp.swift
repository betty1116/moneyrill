import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let power = Power.shared

    /// Set by the menu bar's Quit and by a `kill`: only those (and a logout, restart or shutdown) stop Moneyrill.
    var quitForReal = false

    /// Closing the window keeps the server running (the iPhone still needs it).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quit from the Dock or ⌘Q closes the windows and leaves Moneyrill in the menu bar, still serving the phone. A
    /// logout, restart or shutdown (a quit event that carries a reason) and the menu bar's Quit really quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitForReal || Self.systemIsQuitting() { return .terminateNow }
        for window in NSApp.windows where window.isVisible && window.canBecomeMain { window.close() }
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    private static func systemIsQuitting() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication)
        else { return false }
        return event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }

    /// The Dock icon is there while a window is: with none open, Moneyrill lives in the menu bar only.
    private func followWindows() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            if let w = note.object as? NSWindow, w.canBecomeMain, NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
            }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { Self.hideDockIconIfNoWindow() }
        }
    }

    static func hideDockIconIfNoWindow() {
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { NSApp.setActivationPolicy(.accessory) }
    }

    /// Shows the main window again (from the menu bar), with its Dock icon.
    static func showMainWindow(_ open: () -> Void) {
        NSApp.setActivationPolicy(.regular)
        open()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Only one Moneyrill may run on this Mac's data: a second copy would share the database and the Tailscale node. A second
    /// launch brings the running one forward and quits. A copy on its own data (MONEYRILL_SUPPORT_DIR, development) is exempt.
    private func anotherCopyIsRunning() -> Bool {
        if ProcessInfo.processInfo.environment["MONEYRILL_SUPPORT_DIR"] != nil { return false }
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
        guard let running = others.first else { return false }
        running.activate()
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if anotherCopyIsRunning() {
            quitForReal = true
            NSApp.terminate(nil)
            return
        }
        power.apply(Power.keepAwakeWanted)
        // A new installation first asks which database to make (SetupWelcome).
        MainActor.assumeIsolated { if Setup.shared.flow.step != .welcome { Backend.shared.start() } }
        followWindows()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Self.hideDockIconIfNoWindow() } // relaunched with no window
        // A plain `kill` (or a shutdown) quits the app the normal way, so the server and database stop with it.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            // Stop the server and the database first: AppKit can decline to quit (an open sheet), and a shutdown
            // will not wait for it.
            MainActor.assumeIsolated { Backend.shared.stop() }
            self.quitForReal = true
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
    @StateObject private var thisMac: ThisMac
    @ObservedObject private var setup = Setup.shared
    @StateObject private var updates: Updates
    @Environment(\.openWindow) private var openWindow

    init() {
        let b = Backend.shared
        _backend = StateObject(wrappedValue: b)
        let t = TailnetModel(backend: b)
        _tailnet = StateObject(wrappedValue: t)
        let u = Updates(backend: b)
        _updates = StateObject(wrappedValue: u)
        _thisMac = StateObject(wrappedValue: ThisMac(backend: b, tailnet: t, backups: BackupModel(backend: b), power: .shared, updates: u))
        let app = delegate
        u.willRelaunch = { app.quitForReal = true }
    }

    /// The one Settings, in the main window (there is no separate settings window).
    private func openSettings() {
        AppDelegate.showMainWindow { openWindow(id: "main") }
        thisMac.request = .open
    }

    private var statusText: String {
        if setup.flow.step == .welcome { return "Not set up yet" }
        switch backend.state {
        case .starting(let what): return what + "…"
        case .failed: return "Could not start"
        case .needsKey: return "Needs your recovery key"
        case .ready: return tailnet.status.state == "running" ? "Running · iPhone can connect" : "Running on this Mac"
        }
    }

    var body: some Scene {
        Window("Moneyrill", id: "main") {
            ContentView(backend: backend, thisMac: thisMac)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { openSettings() }.keyboardShortcut(",")
            }
            CommandGroup(after: .appInfo) {
                if updates.enabled { Button("Check for Updates…") { updates.checkForUpdates() } }
                Button("Open in Browser") {
                    if case .ready(let url) = backend.state { NSWorkspace.shared.open(url) }
                }
                Button("Show Logs") { NSWorkspace.shared.open(Backend.logsDir) }
            }
        }
        MenuBarExtra {
            Text(statusText)
            Divider()
            Button("Open Moneyrill") { AppDelegate.showMainWindow { openWindow(id: "main") } }
            if tailnet.status.state == "needs_login" { Button("Sign in to Tailscale…") { tailnet.openSignIn() } }
            Button("Settings…") { openSettings() }
            if updates.enabled {
                Button(updates.available.map { "Update to \($0)…" } ?? "Check for Updates…") { updates.checkForUpdates() }
            }
            Divider()
            Button("Quit Moneyrill") { delegate.quitForReal = true; NSApp.terminate(nil) }
        } label: {
            Image(nsImage: MenuBarIcon.image).accessibilityLabel("Moneyrill")
        }
    }
}
