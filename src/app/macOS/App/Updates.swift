import Foundation
import Sparkle

/// Updates with Sparkle, only when the build carries a feed URL and a public key (a release build): a development
/// build has none and never checks. Before an update is installed the server makes a backup, as the plan asks.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate {
    private(set) var controller: SPUStandardUpdaterController?

    override init() {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = (info["SUFeedURL"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let key = (info["SUPublicEDKey"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if !feed.isEmpty, !key.isEmpty {
            controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        }
    }

    var enabled: Bool { controller != nil }

    func checkForUpdates() { controller?.checkForUpdates(nil) }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        // A backup of the database before the new version (and perhaps a new migration) runs. Waits up to two minutes.
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await Backend.shared.backupNow()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 120)
    }
}
