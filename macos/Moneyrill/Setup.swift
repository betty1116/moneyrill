import MoneyrillKit
import SwiftUI

/// Setting up the app (`SetupFlow` has the steps). Every change is saved at once, so closing or quitting at any point
/// comes back to the same step.
@MainActor
final class Setup: ObservableObject {
  static let shared = Setup()
  private static let key = "setup"

  @Published var flow: SetupFlow {
    didSet {
      if flow != oldValue { AppDefaults.store.set(try? JSONEncoder().encode(flow), forKey: Self.key) }
    }
  }
  /// A step opened again from Home's list.
  @Published var revisiting: SetupFlow.Step?
  /// Saving the Plaid keys restarts the server: choose a bank once it is back.
  var chooseBankNext = false

  private init() {
    let existing = Mode.allCases.contains {
      FileManager.default.fileExists(
        atPath: Backend.supportDir.appendingPathComponent($0.rawValue).appendingPathComponent("pg/PG_VERSION").path)
    }
    flow = .restore(AppDefaults.store.data(forKey: Self.key), existingInstallation: existing)
    // Development and scripts, only for a copy on its own data: straight to the app, or to one step.
    let env = ProcessInfo.processInfo.environment
    if AppDefaults.isCopy {
      if env["MONEYRILL_SKIP_FIRSTRUN"] == "true" { flow = .restore(nil, existingInstallation: true) }
      if let step = env["MONEYRILL_SETUP_STEP"].flatMap(SetupFlow.Step.init(rawValue:)) { flow = SetupFlow(step: step) }
    }
  }

  /// The step on screen instead of the app, if any.
  var showing: SetupFlow.Step? { flow.isGuiding ? flow.step : revisiting }

  func choose(_ start: SetupFlow.Start, backend: Backend) {
    revisiting = nil
    // Saved before the server starts: a quit from here on comes back to the next step, on the right database.
    let mode: Mode = start == .demo ? .sandbox : .production
    let seed = start == .demo && !AppDefaults.store.bool(forKey: "seedDemo")
    let same = Backend.mode == mode && !seed
    Backend.mode = mode
    if seed { AppDefaults.store.set(true, forKey: "seedDemo") }
    flow.choose(start)
    if !backend.started { backend.start() } else if !same { backend.restart() }
  }

  func next() { if revisiting != nil { revisiting = nil } else { flow.next() } }
}
