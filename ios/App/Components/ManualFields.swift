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
        Button("Save changes") {
          guard let change else { return }
          busy = true
          Task {
            await save(change)
            busy = false
          }
        }
        .disabled(change == nil || !valid || busy)
      }
    }
    .onAppear(perform: reset)
    .onChange(of: transaction) { reset() }
  }

  private func reset() {
    name = transaction.name
    direction = ManualEntry.direction(transaction)
    amount = ManualEntry.magnitude(transaction)
    account = transaction.accountID
  }
}
