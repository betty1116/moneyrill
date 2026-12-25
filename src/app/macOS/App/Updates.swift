import AppKit
import Sparkle

/// Updates with Sparkle, only when the build carries a feed URL and a public key (a release build): any other build has
/// none and never checks. An update is never installed without a click, and only after a backup (`UpdateWindows`).
@MainActor
final class Updates: NSObject, ObservableObject {
    /// The version (0.2.0) a check found, until it is installed.
    @Published private(set) var available: String?
    @Published private(set) var lastCheck: Date?
    @Published var checksAutomatically = false {
        didSet { if let updater, updater.automaticallyChecksForUpdates != checksAutomatically { updater.automaticallyChecksForUpdates = checksAutomatically } }
    }

    /// Called just before Sparkle asks the app to quit: a plain quit would only close the windows (`AppDelegate`).
    var willRelaunch: () -> Void = {}

    private var updater: SPUUpdater?
    private var windows: UpdateWindows?

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    var enabled: Bool { updater != nil }

    init(backend: Backend) {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = (info["SUFeedURL"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let key = (info["SUPublicEDKey"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !feed.isEmpty, !key.isEmpty else { return }
        let windows = UpdateWindows(backend: backend)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: windows, delegate: self)
        do { try updater.start() } catch {
            NSLog("Updates are off: %@", error.localizedDescription)
            return
        }
        self.windows = windows
        self.updater = updater
        checksAutomatically = updater.automaticallyChecksForUpdates
        lastCheck = updater.lastUpdateCheckDate
        #if DEBUG
            UpdateTest.checkWhenAsked(self)
        #endif
    }

    func checkForUpdates() { updater?.checkForUpdates() }
}

extension Updates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { available = item.displayVersionString }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) { available = nil }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        lastCheck = updater.lastUpdateCheckDate
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) { willRelaunch() }
}

/// Sparkle's own windows, with a backup between the click on Install and Relaunch and the installation. Without a
/// backup the owner decides. The delegate's hooks do not do: they cannot wait for the backup without blocking the main
/// thread it needs, and an update refused there is still installed when the app quits.
@MainActor
final class UpdateWindows: SPUStandardUserDriver {
    private let backend: Backend

    init(backend: Backend) {
        self.backend = backend
        super.init(hostBundle: .main, delegate: nil)
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let backUpFirst: (SPUUserUpdateChoice) -> Void = { choice in
            guard choice == .install else { return reply(choice) }
            Task { @MainActor in
                // At this point .skip cancels the installation; it does not hide this version from the next check.
                reply(await self.backUp() ? .install : .skip)
            }
        }
        #if DEBUG
            if UpdateTest.on { return backUpFirst(.install) }
        #endif
        super.showReady(toInstallAndRelaunch: backUpFirst)
    }

    /// Whether to go on with the update.
    private func backUp() async -> Bool {
        do {
            try await backend.backupNow()
            return true
        } catch {
            #if DEBUG
                if UpdateTest.on {
                    UpdateTest.say("no backup: \(error.localizedDescription)")
                    return false
                }
            #endif
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Moneyrill could not make a backup"
            alert.informativeText = "\(error.localizedDescription)\n\nNothing was installed yet."
            alert.addButton(withTitle: "Don't Update")
            alert.addButton(withTitle: "Update Without a Backup")
            NSApp.activate()
            return alert.runModal() == .alertSecondButtonReturn
        }
    }

    #if DEBUG
        override func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
            if UpdateTest.on { return reply(.install) }
            super.showUpdateFound(with: item, state: state, reply: reply)
        }

        override func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
            guard UpdateTest.on else { return super.showUpdaterError(error, acknowledgement: acknowledgement) }
            UpdateTest.say("error: \(error.localizedDescription)")
            acknowledgement()
        }

        override func dismissUpdateInstallation() {
            if UpdateTest.on { UpdateTest.say("over") }
            super.dismissUpdateInstallation()
        }
    #endif
}

#if DEBUG
    /// Development only (src/app/scripts/test-update.sh): MONEYRILL_UPDATE_TEST names a file; once it exists the app checks
    /// for an update and installs it as if every button had been clicked.
    @MainActor
    enum UpdateTest {
        private static let trigger = ProcessInfo.processInfo.environment["MONEYRILL_UPDATE_TEST"]
        static var on: Bool { trigger != nil && AppDefaults.isCopy }

        static func say(_ text: String) {
            print("update test: \(text)")
            fflush(stdout)
        }

        static func checkWhenAsked(_ updates: Updates) {
            guard on, let trigger else { return }
            Task { @MainActor in
                while !FileManager.default.fileExists(atPath: trigger) { try? await Task.sleep(for: .milliseconds(500)) }
                try? FileManager.default.removeItem(atPath: trigger) // once: the new version finds it gone
                updates.checkForUpdates()
            }
        }
    }
#endif
