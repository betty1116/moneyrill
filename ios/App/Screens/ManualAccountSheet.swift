import MoneyrillKit
import SwiftUI

/// An account you keep by hand: no bank connection.
struct ManualAccountSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var institution = ""
  @State private var kind = AccountKind.cash
  @State private var balance = ""
  @State private var busy = false

  private var ready: Bool {
    !name.trimmingCharacters(in: .whitespaces).isEmpty && balance.wholeMatch(of: /-?[0-9]+(\.[0-9]{1,2})?/) != nil
  }

  var body: some View {
    NavigationStack {
      Form {
        if let error = model.error { ErrorSection(message: error) }
        Section {
          TextField("Account name, e.g. Emergency savings", text: $name).accessibilityIdentifier("accountName")
          TextField("Institution", text: $institution)
          Picker("Account type", selection: $kind) {
            Text("Cash").tag(AccountKind.cash)
            Text("Investment").tag(AccountKind.investment)
            Text("Credit card").tag(AccountKind.credit)
            Text("Other debt").tag(AccountKind.loan)
          }
          TextField("Current balance (USD)", text: $balance)
            .keyboardType(.numbersAndPunctuation)
            .accessibilityIdentifier("accountBalance")
        } header: {
          Text("Track a balance yourself. No bank connection required.").textCase(nil)
        } footer: {
          Text("For cards and loans, enter a positive amount for money owed.")
        }
      }
      .sheetPage()
      .navigationTitle("Add an account")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }.disabled(!ready || busy)
        }
      }
    }
    .tint(.sage)
    .interactiveDismissDisabled(!name.isEmpty || !balance.isEmpty)
  }

  private func save() {
    busy = true
    let body = NewAccount(
      name: name, institution: institution.isEmpty ? nil : institution, kind: kind, balance: balance)
    Task {
      let saved = await model.perform("Account saved") { _ = try await $0.createAccount(body) }
      busy = false
      if saved {
        // An account of your own shows with the connected data.
        model.input.dataset = "connected"
        dismiss()
      }
    }
  }
}
