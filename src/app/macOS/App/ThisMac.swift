import AppKit
import Combine
import SwiftUI

/// What the "This Mac" settings pages work on, and how Settings is reached. There is one Settings, in the main window;
/// when nobody is signed in or the server is not running, the same pages open as a sheet instead.
/// It outlives the pages: a restart (new keys, another environment, an import) takes the signed-in window down with it.
@MainActor
final class ThisMac: ObservableObject {
  let backend: Backend
  let tailnet: TailnetModel
  let backups: BackupModel
  let power: Power
  let updates: Updates

  enum Request {
    /// ⌘, or the menu bar: Settings, or the sheet when that cannot be shown.
    case open
    /// Back to the page a restart closed, once signed in.
    case comeBack
  }

  @Published var request: Request?
  /// The page the next Settings (or sheet) opens on.
  @Published var openAt: MacSettings.Page?
  @Published var showingSheet = false

  @Published var keepAwake = Power.keepAwakeWanted {
    didSet {
      Power.keepAwakeWanted = keepAwake
      power.apply(keepAwake)
    }
  }

  // Move in: kept here, in memory only, because the import closes the page it was started from.
  @Published var importFile: URL?
  @Published var importBackupKey = ""
  @Published var importTokenKey = ""
  @Published var otherStopped = false
  @Published var importing = false
  /// The import came from another Mac and kept its recovery key.
  @Published var keptRecoveryKey = false
  @Published var importResult: (ok: Bool, message: String)?

  private var watching: AnyCancellable?

  init(backend: Backend, tailnet: TailnetModel, backups: BackupModel, power: Power, updates: Updates) {
    self.backend = backend
    self.tailnet = tailnet
    self.backups = backups
    self.power = power
    self.updates = updates
    watching = tailnet.$status.sink { status in
      if status.state == "running", !Setup.shared.flow.phoneConnected { Setup.shared.flow.phoneConnected = true }
    }
  }

  /// Settings cannot be shown (signed out, or no server): the sheet, if it was asked for. Coming back waits.
  func settingsUnavailable() {
    guard request == .open else { return }
    showingSheet = true
    request = nil
  }

  func restart(backTo page: MacSettings.Page) {
    backend.restart()
    ask(.comeBack, for: page)
  }

  /// Only once the restart has begun: before that the window being closed would take the request.
  private func ask(_ next: Request, for page: MacSettings.Page) {
    guard !showingSheet, !Setup.shared.flow.isGuiding else { return }
    openAt = page
    request = next
  }

  func switchMode(to mode: Mode) {
    // Leaving the demo for real accounts: set them up.
    if mode == .production, Setup.shared.flow.step == .demo { return Setup.shared.choose(.own, backend: backend) }
    Backend.mode = mode
    backend.restart() // other data: starts on Home, as any launch does
  }

  func chooseImportFile() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    if panel.runModal() == .OK { importFile = panel.url }
  }

  func runImport() {
    guard let file = importFile, !importing else { return }
    importing = true
    importResult = nil
    Task {
      let result = await backend.importBackup(file: file, backupKey: importBackupKey, tokenKey: importTokenKey)
      if result.ok {
        keptRecoveryKey = importTokenKey.trimmingCharacters(in: .whitespaces).isEmpty
        importBackupKey = ""
        importTokenKey = ""
        importFile = nil
        otherStopped = false
      }
      importResult = result
      ask(.open, for: .moveIn) // an import ends the session, so the answer may have to be shown in the sheet
      importing = false
    }
  }
}
