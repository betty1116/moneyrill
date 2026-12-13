import MoneyrillKit
import SwiftUI

func accountLabel(_ a: Account) -> String {
  "\(a.name)\(a.mask.map { " (…\($0))" } ?? "") · \(a.institution)"
}

/// Record a transaction by hand: a vest, a contribution, cash, anything the bank does not report.
struct AddTransactionSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dismiss) private var dismiss
  let categories: [MoneyrillKit.Category]
  let onAdded: (MoneyrillKit.Transaction) -> Void
  @State private var direction = Direction.moneyIn
  @State private var account = ""
  @State private var date = Date()
  @State private var amount = ""
  @State private var name = ""
  @State private var category: Int?
  @State private var notes = ""
  @State private var busy = false
  @State private var newAccount = false

  private var ready: Bool {
    !account.isEmpty && ManualEntry.validAmount(amount) && !name.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var body: some View {
    NavigationStack {
      Form {
        if money.isPrivate {
          Text("Turn off Private mode to add a transaction.")
        } else {
          fields
        }
      }
      .sheetPage()
      .navigationTitle("Add transaction")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") { add() }.disabled(!ready || busy || money.isPrivate).accessibilityIdentifier("saveNew")
        }
      }
      .sheet(isPresented: $newAccount) { ManualAccountSheet() }
    }
    .tint(.sage)
    .interactiveDismissDisabled(!name.isEmpty || !amount.isEmpty)
  }

  @ViewBuilder private var fields: some View {
    if let error = model.error { ErrorSection(message: error) }
    Picker("Money in or out", selection: $direction) {
      Text("Money in").tag(Direction.moneyIn)
      Text("Money out").tag(Direction.moneyOut)
    }
    .pickerStyle(.segmented)
    Section {
      Picker("Account", selection: $account) {
        Text("Choose an account").tag("")
        ForEach(model.derived?.base ?? []) { Text(accountLabel($0)).tag($0.id) }
      }
      .pickerStyle(.navigationLink)
      .accessibilityIdentifier("newAccountPicker")
      Button("Not listed? Add a manual account for your 401(k) or equity awards") { newAccount = true }
        .font(.footnote)
    }
    Section {
      DatePicker(
        "Date", selection: $date, in: ...dateOf(CalendarMath.addDays(CalendarMath.todayIso(), 365)),
        displayedComponents: .date)
      TextField("Amount", text: $amount).keyboardType(.decimalPad).accessibilityIdentifier("newAmount")
      TextField("Description, for example RSU vest", text: $name).accessibilityIdentifier("newName")
      Picker("Category", selection: $category) {
        Text("Uncategorized").tag(Int?.none)
        ForEach(Transactions.groupCategories(categories), id: \.group) { group in
          Section(group.group) {
            ForEach(group.categories) { Text("\($0.emoji ?? "") \($0.name)").tag(Int?.some($0.id)) }
          }
        }
      }
      TextField("Notes (optional)", text: $notes, axis: .vertical).lineLimit(2...6)
    } footer: {
      if !amount.isEmpty && !ManualEntry.validAmount(amount) {
        Text("Enter a positive amount with at most two decimals, like 12500 or 40.50.").foregroundStyle(.negative)
      }
    }
  }

  private func add() {
    guard let client = model.client, let day = Day(CalendarMath.todayIso(now: date)) else { return }
    busy = true
    let body = NewTransaction(
      accountID: account, date: day, amount: amount.trimmingCharacters(in: .whitespaces), direction: direction,
      name: name, categoryID: category, notes: String(notes.prefix(2000)))
    Task {
      do {
        let added = try await client.createTransaction(body)
        onAdded(added)
        dismiss()
      } catch {
        model.handle(error)
        busy = false
      }
    }
  }
}
