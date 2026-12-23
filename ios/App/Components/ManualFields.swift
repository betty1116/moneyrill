import MoneyrillKit
import SwiftUI

/// What only a transaction you added can change: its description, amount, direction and account.
struct ManualFields: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  let transaction: MoneyrillKit.Transaction
  let save: (TransactionChange) async -> Void
  @State private var name = ""
  @State private var direction = Direction.moneyOut
  @State private var amount = ""
  @State private var account = ""
  @State private var busy = false

  var body: some View {
    let change = ManualEntry.change(
      transaction, name: name, direction: direction, amount: amount, accountID: account)
    let valid = !name.trimmingCharacters(in: .whitespaces).isEmpty && ManualEntry.validAmount(amount)
    return fields(change, valid)
      .onAppear(perform: reset)
      .onChange(of: transaction) { reset() }
  }

  @ViewBuilder private func fields(_ change: TransactionChange?, _ valid: Bool) -> some View {
    #if os(macOS)
      // The drawer is not a form: each field has its label above it, as in the web.
      VStack(alignment: .leading, spacing: 14) { mac(change, valid) }
    #else
    Section("Details you entered") {
      if money.isPrivate {
        Text("Turn off Private mode to change this transaction's amount.").font(.footnote)
      } else {
        TextField("Description", text: $name).accessibilityIdentifier("description")
        Picker("Money in or out", selection: $direction) {
          Text("Money in").tag(Direction.moneyIn)
          Text("Money out").tag(Direction.moneyOut)
        }
        TextField("Amount", text: $amount).keyboardType(.decimalPad).accessibilityIdentifier("amount")
        Picker("Account", selection: $account) {
          ForEach(model.derived?.base ?? []) { Text(accountLabel($0)).tag($0.id) }
        }
        .pickerStyle(.navigationLink)
        if change != nil && !valid {
          Text("A description and a positive amount with at most two decimals are needed.")
            .font(.footnote).foregroundStyle(.negative)
        }
        Button("Save changes") { submit(change) }
        .disabled(change == nil || !valid || busy)
      }
    }
    #endif
  }

  #if os(macOS)
    @ViewBuilder private func mac(_ change: TransactionChange?, _ valid: Bool) -> some View {
      if money.isPrivate {
        Text("Turn off Private mode to change this transaction's amount.").font(.caption).foregroundStyle(.mutedText)
      } else {
        DialogField(label: "Description") { TextField("Description", text: $name) }
        Picker("Money in or out", selection: $direction) {
          Text("Money out").tag(Direction.moneyOut)
          Text("Money in").tag(Direction.moneyIn)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        DialogField(label: "Amount") { TextField("Amount", text: $amount) }
        DialogField(label: "Account") {
          Picker("Account", selection: $account) {
            ForEach(model.derived?.base ?? []) { Text(accountLabel($0)).tag($0.id) }
          }
          .pickerStyle(.menu).buttonStyle(.plain)
        }
        if change != nil && !valid {
          Text("A description and a positive amount with at most two decimals are needed.")
            .font(.caption2).foregroundStyle(.negative)
        }
        Button("Save changes") { submit(change) }
          .buttonStyle(DialogButtonStyle(primary: true))
          .disabled(change == nil || !valid || busy)
      }
    }
  #endif

  private func submit(_ change: TransactionChange?) {
    guard let change else { return }
    busy = true
    Task {
      await save(change)
      busy = false
    }
  }

  private func reset() {
    name = transaction.name
    direction = ManualEntry.direction(transaction)
    amount = ManualEntry.magnitude(transaction)
    account = transaction.accountID
  }
}
