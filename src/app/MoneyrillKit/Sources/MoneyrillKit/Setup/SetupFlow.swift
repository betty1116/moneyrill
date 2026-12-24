import Foundation

/// Where somebody is in setting up the Mac app. Saved after every change, so quitting, closing the window or a crash
/// comes back to the same step. No secrets: only which steps are done.
public struct SetupFlow: Codable, Equatable, Sendable {
  public enum Step: String, Codable, Sendable {
    /// Nothing chosen yet: no database is made and no server runs.
    case welcome
    case moveIn, passphrase, backupKey, accounts, iPhone, ready
    /// Looking around in the demo data; not set up yet.
    case demo
    case finished
  }

  public enum Start: Sendable { case own, demo, moveIn }

  public enum Item: String, Sendable, CaseIterable { case account, backupKey, iPhone }

  /// The numbered steps, as the line at the foot of the window shows them.
  public static let numbered: [Step] = [.passphrase, .backupKey, .accounts, .iPhone]

  public private(set) var step: Step
  public private(set) var isDemo = false
  public private(set) var movedIn = false
  public var backupKeySaved = false
  public var phoneConnected = false
  /// Home's list of what was skipped.
  public var listHidden = false

  public init(step: Step = .welcome) { self.step = step }

  /// At launch: where it was left; else an installation from before this guide is finished, and a new one starts.
  public static func restore(_ saved: Data?, existingInstallation: Bool) -> SetupFlow {
    if let saved, let flow = try? JSONDecoder().decode(SetupFlow.self, from: saved) { return flow }
    guard existingInstallation else { return SetupFlow() }
    var flow = SetupFlow(step: .finished)
    flow.listHidden = true
    return flow
  }

  public var isGuiding: Bool { step != .demo && step != .finished }

  public mutating func choose(_ start: Start) {
    self = SetupFlow(step: start == .moveIn ? .moveIn : .passphrase)
    isDemo = start == .demo
  }

  public mutating func next() {
    switch step {
    case .welcome, .moveIn, .demo, .finished: break
    case .passphrase: step = isDemo ? .demo : .backupKey
    // The accounts came with the backup.
    case .backupKey: step = movedIn ? .iPhone : .accounts
    case .accounts: step = .iPhone
    case .iPhone: step = .ready
    case .ready: step = .finished
    }
  }

  /// The step before, or nil where there is no way back: a passphrase, once made, stays.
  public var previous: Step? {
    switch step {
    case .moveIn, .passphrase: .welcome
    case .accounts: .backupKey
    case .iPhone: movedIn ? .backupKey : .accounts
    default: nil
    }
  }

  public mutating func back() { if let previous { step = previous } }

  /// The server says whether it has a passphrase, which can be ahead of what was saved here (the app was closed right
  /// after making one, or right after an import), or behind it (the data folder was deleted).
  public mutating func follow(serverHasPassphrase: Bool) {
    if serverHasPassphrase {
      if step == .moveIn {
        movedIn = true
        step = .backupKey
      } else if step == .passphrase {
        next()
      }
    } else if ![.welcome, .moveIn, .finished].contains(step) {
      step = .passphrase
    }
  }

  /// What was skipped, for Home's list; empty when there is nothing to show.
  public func remaining(hasAccounts: Bool) -> [Item] {
    guard step == .finished, !listHidden else { return [] }
    return Item.allCases.filter { !isDone($0, hasAccounts: hasAccounts) }
  }

  public func isDone(_ item: Item, hasAccounts: Bool) -> Bool {
    switch item {
    case .account: hasAccounts
    case .backupKey: backupKeySaved
    case .iPhone: phoneConnected
    }
  }
}
