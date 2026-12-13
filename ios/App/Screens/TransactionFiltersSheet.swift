import MoneyrillKit
import SwiftUI

/// When, accounts by bank, categories. Each pick applies at once.
struct TransactionFiltersSheet: View {
  private static let when: [(DateSpec, String)] = [
    (.all, "All time"), (.preset(.thisMonth), "This month"), (.preset(.lastMonth), "Last month"),
    (.preset(.thisYear), "This year"), (.preset(.lastYear), "Last year"),
  ]

  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Bindable var store: TransactionStore

  var body: some View {
    NavigationStack {
      Form {
        dates
        accounts
        ForEach(Transactions.groupCategories(store.categories), id: \.group) { group in
          Section(group.group) {
            ForEach(group.categories) { category in
              choice("\(category.emoji ?? "") \(category.name)", on: store.filters.categories.contains(category.id)) {
                toggle(&store.filters.categories, category.id)
              }
            }
          }
        }
      }
      .sheetPage()
      .navigationTitle("Filters")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        if store.filters.picked > 0 {
          ToolbarItem(placement: .cancellationAction) {
            Button("Clear") {
              store.filters.when = .all
              store.filters.accounts = []
              store.filters.categories = []
            }
          }
        }
      }
    }
    .tint(.sage)
  }

  private var custom: (from: String, to: String)? {
    if case .range(let from, let to) = store.filters.when { return (from, to) }
    return nil
  }

  private var dates: some View {
    Section("When") {
      ForEach(Self.when, id: \.1) { spec, label in
        choice(label, on: store.filters.when == spec) { store.filters.when = spec }
      }
      choice("Custom range", on: custom != nil) {
        let today = CalendarMath.todayIso()
        if custom == nil { store.filters.when = .range(from: String(today.prefix(8)) + "01", to: today) }
      }
      if let custom {
        // Moving one past the other moves the other too, so the range is always valid.
        DatePicker(
          "From",
          selection: day(custom.from) { store.filters.when = .range(from: $0, to: max($0, custom.to)) },
          displayedComponents: .date)
        DatePicker(
          "To",
          selection: day(custom.to) { store.filters.when = .range(from: min($0, custom.from), to: $0) },
          displayedComponents: .date)
      }
    }
  }

  @ViewBuilder private var accounts: some View {
    let all = model.derived?.base ?? []
    let banks = Dictionary(grouping: store.filters.offered(all)) { $0.institution.isEmpty ? "Other" : $0.institution }
    Section("Accounts") {
      choice("All accounts", on: store.filters.accounts.isEmpty) { store.filters.accounts = [] }
      Toggle(
        "Show investment accounts",
        isOn: Binding(
          get: { store.filters.investments }, set: { store.filters.showInvestments($0, accounts: all) }))
    }
    ForEach(banks.keys.sorted { $0.localizedCompare($1) == .orderedAscending }, id: \.self) { bank in
      Section(bank) {
        ForEach(banks[bank] ?? []) { account in
          choice(
            account.name + (account.mask.map { " …\($0)" } ?? ""), on: store.filters.accounts.contains(account.id)
          ) {
            toggle(&store.filters.accounts, account.id)
          }
        }
      }
    }
  }

  private func choice(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Text(label).foregroundStyle(.textColor)
        Spacer()
        if on { Image(systemName: "checkmark") }
      }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func toggle<T: Equatable>(_ list: inout [T], _ value: T) {
    if let at = list.firstIndex(of: value) { list.remove(at: at) } else { list.append(value) }
  }

  private func day(_ iso: String, set: @escaping (String) -> Void) -> Binding<Date> {
    Binding(get: { dateOf(iso) }, set: { set(CalendarMath.todayIso(now: $0)) })
  }
}

/// Local midnight of an ISO day, for a date picker.
func dateOf(_ iso: String) -> Date {
  (try? Date(iso, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())) ?? Date()
}
