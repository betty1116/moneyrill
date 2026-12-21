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
  @State private var direction = Direction.moneyOut
  @State private var account = ""
  @State private var date = Date()
  @State private var amount = ""
  @State private var name = ""
  @State private var category: Int?
  @State private var notes = ""
  @State private var busy = false
  @State private var newAccount = false
  @FocusState private var typing: Bool

  private var ready: Bool {
    !account.isEmpty && ManualEntry.validAmount(amount) && !name.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var body: some View {
    #if os(macOS)
      dialog
    #else
      form
    #endif
  }

  #if os(macOS)
    /// The web's dialog: money in or out, then each field labelled above it.
    private var dialog: some View {
      Dialog(title: "Add transaction") {
        if money.isPrivate {
          Text("Turn off Private mode to add a transaction.").font(.caption)
        } else {
          if let error = model.error { Text(error).font(.caption).foregroundStyle(.negative) }
          Picker("Money in or out", selection: $direction) {
            Text("Money out").tag(Direction.moneyOut)
            Text("Money in").tag(Direction.moneyIn)
          }
          .pickerStyle(.segmented).labelsHidden().fixedSize()
          VStack(alignment: .leading, spacing: 6) {
            DialogField(label: "Account") { accountPicker.pickerStyle(.menu).buttonStyle(.plain) }
            Button("Not listed? Add a manual account for your 401(k) or equity awards") { newAccount = true }
              .buttonStyle(.plain).font(.caption2).foregroundStyle(.sage)
          }
          DialogField(label: "Date") {
            DatePicker("Date", selection: $date, in: ...dateOf(CalendarMath.addDays(CalendarMath.todayIso(), 365)),
              displayedComponents: .date)
            .datePickerStyle(.field)
          }
          DialogField(
            label: "Amount",
            note: !amount.isEmpty && !ManualEntry.validAmount(amount)
              ? "Enter a positive amount with at most two decimals, like 12500 or 40.50." : nil
          ) {
            TextField("0.00", text: $amount).accessibilityIdentifier("newAmount")
          }
          DialogField(label: "Description") {
            TextField("For example: RSU vest, 401(k) contribution", text: $name).accessibilityIdentifier("newName")
          }
          DialogField(label: "Category") { categoryPicker.pickerStyle(.menu).buttonStyle(.plain) }
          DialogField(label: "Notes") {
            TextField("Optional", text: $notes, axis: .vertical).lineLimit(2...6)
          }
        }
      } buttons: {
        Button("Cancel") { dismiss() }.buttonStyle(DialogButtonStyle())
        Button("Add transaction") { add() }
          .buttonStyle(DialogButtonStyle(primary: true))
          .keyboardShortcut(.defaultAction)
          .disabled(!ready || busy || money.isPrivate)
          .accessibilityIdentifier("saveNew")
      }
      .interactiveDismissDisabled(!name.isEmpty || !amount.isEmpty)
      .sheet(isPresented: $newAccount) { ManualAccountSheet() }
    }
  #endif

  private var accountPicker: some View {
    Picker(selection: $account) {
      #if os(macOS)
        Text("Choose an account").tag("")
      #else
        Text("Choose").tag("")
      #endif
      ForEach(model.derived?.base ?? []) { Text(accountLabel($0)).tag($0.id) }
    } label: {
      Label("Account", systemImage: "creditcard")
    }
  }

  private var categoryPicker: some View {
    Picker(selection: $category) {
      Text("Uncategorized").tag(Int?.none)
      ForEach(Transactions.groupCategories(categories), id: \.group) { group in
        Section(group.group) {
          ForEach(group.categories) { Text("\($0.emoji ?? "") \($0.name)").tag(Int?.some($0.id)) }
        }
      }
    } label: {
      Label("Category", systemImage: "tag")
    }
  }

  private var form: some View {
    NavigationStack {
      Form {
        if money.isPrivate {
          Text("Turn off Private mode to add a transaction.")
        } else {
          fields
        }
      }
      .sheetPage()
      .listSectionSpacing(16)
      .contentMargins(.top, 0, for: .scrollContent)
      .scrollDismissesKeyboard(.immediately)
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
    Section {
      VStack(spacing: 14) {
        amountField
        Picker("Money in or out", selection: $direction) {
          Text("Money out").tag(Direction.moneyOut)
          Text("Money in").tag(Direction.moneyIn)
        }
        .pickerStyle(.segmented)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: 220)
        if !amount.isEmpty && !ManualEntry.validAmount(amount) {
          Text("Enter a positive amount with at most two decimals, like 12500 or 40.50.")
            .font(.footnote).foregroundStyle(.negative).multilineTextAlignment(.center)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 8)
      .clearRow()
    }
    Section {
      accountPicker
      .pickerStyle(.navigationLink)
      .accessibilityIdentifier("newAccountPicker")
      labelled("Description", "text.alignleft") {
        TextField("RSU vest", text: $name).accessibilityLabel("Description").accessibilityIdentifier("newName")
      }
      categoryPicker
      DatePicker(
        selection: $date, in: ...dateOf(CalendarMath.addDays(CalendarMath.todayIso(), 365)),
        displayedComponents: .date
      ) {
        Label("Date", systemImage: "calendar")
      }
      labelled("Notes", "note.text") {
        TextField("Optional", text: $notes, axis: .vertical).lineLimit(1...6).accessibilityLabel("Notes")
      }
    } footer: {
      Button("Not listed? Add a manual account for your 401(k) or equity awards") { newAccount = true }
        .font(.footnote)
    }
    .listRowBackground(Color.surface)
  }

  /// The amount as a big figure with its dollar sign. A field's text does not shrink to fit, so the size is one at
  /// which the longest amount the server takes still does.
  private var amountField: some View {
    HStack(spacing: 0) {
      Text("$").foregroundStyle(amount.isEmpty ? Color.mutedText.opacity(0.6) : .textColor).accessibilityHidden(true)
      TextField("0.00", text: $amount)
        .keyboardType(.decimalPad)
        .focused($typing)
        .fixedSize()
        .foregroundStyle(.textColor)
        .accessibilityLabel("Amount")
        .accessibilityIdentifier("newAmount")
    }
    .font(.serif(54, relativeTo: .largeTitle))
    .dynamicTypeSize(...DynamicTypeSize.large)
    .frame(maxWidth: .infinity)
    .contentShape(Rectangle())
    .onTapGesture { typing = true }
  }

  private func labelled(_ title: String, _ icon: String, @ViewBuilder field: () -> some View) -> some View {
    LabeledContent {
      field().multilineTextAlignment(.trailing)
    } label: {
      Label(title, systemImage: icon)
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
