import MoneyrillKit
import SwiftUI

/// The holdings you type in for an account the provider gives none for. Saved as a whole list.
struct HoldingsEditor: View {
  private static let classes = ["Equities", "Bonds", "Cash", "Other"]

  private struct Line: Identifiable {
    let id = UUID()
    var symbol = ""
    var name = ""
    var assetClass = "Equities"
    var quantity = ""
    var price = ""

    var valid: Bool {
      !name.trimmingCharacters(in: .whitespaces).isEmpty && (Double(quantity) ?? 0) > 0 && (Double(price) ?? -1) >= 0
    }
  }

  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let account: Account
  @State private var lines: [Line]
  @State private var saving = false

  init(account: Account, current: [Holding]) {
    self.account = account
    let typed = current.map {
      Line(
        symbol: $0.symbol ?? "", name: $0.name, assetClass: $0.assetClass,
        quantity: $0.quantity.map { "\($0.value)" } ?? "", price: $0.price.map { "\($0.value)" } ?? "")
    }
    _lines = State(initialValue: typed.isEmpty ? [Line()] : typed)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
        } footer: {
          Text(
            "Typed-in holdings explain the balance until your bank supplies holdings, then they are replaced. They never change the balance."
          )
        }
        if let error = model.error { ErrorSection(message: error) }
        ForEach($lines) { $line in
          Section {
            TextField("Symbol", text: $line.symbol).textInputAutocapitalization(.characters).autocorrectionDisabled()
            TextField("Name", text: $line.name)
            Picker("Type", selection: $line.assetClass) {
              ForEach(Self.classes, id: \.self) { Text($0).tag($0) }
            }
            TextField("Shares", text: $line.quantity).keyboardType(.decimalPad)
            TextField("Price", text: $line.price).keyboardType(.decimalPad)
            Button("Remove holding", role: .destructive) { lines.removeAll { $0.id == line.id } }
          }
        }
        Button("Add holding", systemImage: "plus") { lines.append(Line()) }
      }
      .sheetPage()
      .navigationTitle("Holdings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }.disabled(saving || !lines.allSatisfy(\.valid))
        }
      }
    }
    .tint(.sage)
  }

  private func save() {
    saving = true
    let input = lines.map {
      ManualHoldingInput(
        symbol: $0.symbol, name: $0.name, assetClass: $0.assetClass, quantity: $0.quantity, price: $0.price)
    }
    Task {
      let saved = await model.perform("Holdings saved") { _ = try await $0.setHoldings(input, account: account.id) }
      saving = false
      if saved { dismiss() }
    }
  }
}
