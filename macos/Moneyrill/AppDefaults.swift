import Foundation
import MoneyrillKit

/// Where the app keeps its choices. A copy on its own data (MONEYRILL_SUPPORT_DIR, development) keeps them apart, or
/// trying something there would change the installed app too, down to which database it opens.
enum AppDefaults {
  static let copySuite = "app.moneyrill.mac.copy"
  static let isCopy = ProcessInfo.processInfo.environment["MONEYRILL_SUPPORT_DIR"] != nil
  static let store = isCopy ? UserDefaults(suiteName: copySuite) ?? .standard : .standard
  /// A copy can be on the installed app's port, and sign-ins are kept by address: without its own service it would
  /// replace the installed app's sign-in.
  static let sessions = isCopy ? KeychainSessionStore(service: Keychain.service + ".session") : KeychainSessionStore()
}
