import SwiftUI

/// Instead of starting: the Keychain no longer has a key that the saved data needs. The recovery key brings it back.
struct RecoverKeys: View {
  @ObservedObject var backend: Backend
  @State private var key = ""
  @State private var problem: String?
  @State private var checking = false
  @State private var confirming = false

  private var bankFile: String { Backend.mode == .production ? "production.key" : "token.key" }

  var body: some View {
    SetupFrame {
      SetupColumns(
        title: "Enter your recovery key",
        text:
          "Moneyrill’s keys are no longer in this Mac’s Keychain. Your accounts and history are safe. The recovery key you saved during setup unlocks your bank connections again.\n\nMoved in from Docker? \(bankFile) from its secrets folder works too."
      ) {
        if let problem {
          Label(problem, systemImage: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(.warningText)
            .fixedSize(horizontal: false, vertical: true)
        }
        SetupField(label: "Recovery key") {
          SecureField("Recovery key", text: $key, prompt: Text("")).onSubmit(submit)
        }
      } footer: {
        Button("I don’t have it") { confirming = true }.buttonStyle(.setup(.quiet)).disabled(checking)
        Spacer()
        Button(checking ? "Checking…" : "Unlock") { submit() }
          .buttonStyle(.setup(.primary)).keyboardShortcut(.defaultAction).disabled(key.isEmpty || checking)
      }
    }
    #if DEBUG
      // Development only (never in a release build): enters MONEYRILL_DEBUG_RECOVERY_KEY (a throwaway copy).
      .task {
        guard let entered = ProcessInfo.processInfo.environment["MONEYRILL_DEBUG_RECOVERY_KEY"], problem == nil else { return }
        key = entered
        submit()
      }
    #endif
    .alert("Go on without it?", isPresented: $confirming) {
      Button("Make new keys", role: .destructive) { backend.startFresh() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Your accounts and history stay. Every bank has to be disconnected and added again, which uses new Plaid slots, and backups made until now open only with the old key."
      )
    }
  }

  private func submit() {
    guard !key.isEmpty, !checking else { return }
    checking = true
    Task {
      problem = await backend.recover(with: key)
      checking = false
    }
  }
}
