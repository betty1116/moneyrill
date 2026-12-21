import MoneyrillKit
import SwiftUI

/// When, accounts by bank, categories. Each pick applies at once.
struct TransactionFiltersSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Bindable var store: TransactionStore

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          TransactionFilterGroups(store: store)
        }
        .padding(16)
      }
      .background(.page)
      .safeAreaInset(edge: .bottom) { show }
      .navigationTitle("Filters")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        if store.filters.picked > 0 {
          ToolbarItem(placement: .cancellationAction) {
            Button("Reset") {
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

  /// Each pick applies at once, so this only closes the sheet; it says what is waiting behind it.
  private var show: some View {
    let one = store.paging.rows.count == 1 && store.paging.cursor == nil
    let label = store.loading ? "Show transactions" : "Show \(store.paging.count) transaction\(one ? "" : "s")"
    return Button {
      dismiss()
    } label: {
      Text(label).fontWeight(.semibold).monospacedDigit()
        .foregroundStyle(.page)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(.sage, in: Capsule())
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 16)
    .padding(.top, 20)
    .padding(.bottom, 8)
    // The chips fade out behind it.
    .background {
      LinearGradient(stops: [.init(color: .page.opacity(0), location: 0), .init(color: .page, location: 0.3)], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
    }
    .accessibilityIdentifier("showTransactions")
  }

}

/// The three filter groups (when, accounts, categories), in the sheet on a phone and in the rail on a wide page.
struct TransactionFilterGroups: View {
  private static let when: [(DateSpec, String)] = [
    (.all, "All time"), (.preset(.thisMonth), "This month"), (.preset(.lastMonth), "Last month"),
    (.preset(.thisYear), "This year"), (.preset(.lastYear), "Last year"),
  ]

  @Environment(AppModel.self) private var model
  @Bindable var store: TransactionStore
  /// The rail has the room for every category, grouped as on the web.
  var showAll = false
  /// The categories offered first: those most used in the list the sheet opened on.
  @State private var common: [Int] = []
  @State private var allCategories = false

  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      #if os(macOS)
        if showAll {
          railDates
          railAccounts
        } else {
          dates
          accounts
        }
      #else
        dates
        accounts
      #endif
      categories
    }
    .onAppear {
      allCategories = showAll
      let used = Dictionary(grouping: store.paging.rows.compactMap(\.category?.id)) { $0 }
      let known = store.categories.map(\.id)
      let ranked = known.enumerated().sorted {
        let (a, b) = (used[$0.element]?.count ?? 0, used[$1.element]?.count ?? 0)
        return a == b ? $0.offset < $1.offset : a > b
      }
      common = ranked.prefix(6).map(\.element)
    }
  }

  private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      #if os(macOS)
        if showAll {
          // The rail's headings, as on the web.
          Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.mutedText)
            .padding(.horizontal, 8)
            .accessibilityAddTraits(.isHeader)
        } else {
          Text(title).font(.headline).foregroundStyle(.mutedText).accessibilityAddTraits(.isHeader)
        }
      #else
        Text(title).font(.headline).foregroundStyle(.mutedText).accessibilityAddTraits(.isHeader)
      #endif
      FlowLayout { content() }
    }
  }

  private var custom: (from: String, to: String)? {
    if case .range(let from, let to) = store.filters.when { return (from, to) }
    return nil
  }

  @ViewBuilder private var dates: some View {
    group("When") {
      ForEach(Self.when, id: \.1) { spec, label in
        Chip(label: label, on: store.filters.when == spec) { store.filters.when = spec }
      }
      Chip(label: "Custom…", on: custom != nil) {
        let today = CalendarMath.todayIso()
        if custom == nil { store.filters.when = .range(from: String(today.prefix(8)) + "01", to: today) }
      }
    }
    if let custom {
      // Moving one past the other moves the other too, so the range is always valid.
      VStack {
        DatePicker(
          "From",
          selection: day(custom.from) { store.filters.when = .range(from: $0, to: max($0, custom.to)) },
          displayedComponents: .date)
        DatePicker(
          "To",
          selection: day(custom.to) { store.filters.when = .range(from: min($0, custom.from), to: $0) },
          displayedComponents: .date)
      }
      .card()
    }
  }

  @ViewBuilder private var accounts: some View {
    let all = model.derived?.base ?? []
    let offered = store.filters.offered(all)
    group("Accounts") {
      Chip(label: "All accounts", on: store.filters.accounts.isEmpty) { store.filters.accounts = [] }
      ForEach(offered) { account in
        // The last digits only where a name alone would not tell two apart.
        let twin = offered.contains { $0.id != account.id && $0.name == account.name }
        Chip(
          label: account.name + (twin ? account.mask.map { " …\($0)" } ?? "" : ""),
          on: store.filters.accounts.contains(account.id)
        ) {
          toggle(&store.filters.accounts, account.id)
        }
      }
    }
    Toggle(
      "Show investment accounts",
      isOn: Binding(
        get: { store.filters.investments }, set: { store.filters.showInvestments($0, accounts: all) })
    )
    .card()
  }

  @ViewBuilder private var categories: some View {
    let picked = store.filters.categories
    group("Category") {
      Chip(label: "All categories", on: picked.isEmpty) { store.filters.categories = [] }
      if !allCategories {
        chips(store.categories.filter { common.contains($0.id) || picked.contains($0.id) })
        if store.categories.count > common.count { Chip(label: "More…", on: false) { allCategories = true } }
      }
    }
    if allCategories {
      ForEach(Transactions.groupCategories(store.categories), id: \.group) { section in
        group(section.group) { chips(section.categories) }
      }
    }
  }

  private func chips(_ list: [MoneyrillKit.Category]) -> some View {
    ForEach(list) { category in
      Chip(
        label: [category.emoji, category.name].compactMap { $0 }.joined(separator: " "),
        on: store.filters.categories.contains(category.id)
      ) {
        toggle(&store.filters.categories, category.id)
      }
    }
  }

  #if os(macOS)
    /// The web's rail: a small heading, then one row per choice, the chosen ones on a light fill.
    private func railGroup(_ title: String, @ViewBuilder content: () -> some View) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.mutedText)
          .padding(.horizontal, 8).padding(.bottom, 6)
          .accessibilityAddTraits(.isHeader)
        content()
      }
    }

    private func railRow(_ label: String, detail: String? = nil, on: Bool, action: @escaping () -> Void) -> some View {
      Button(action: action) {
        HStack(spacing: 6) {
          Text(label).fontWeight(on ? .semibold : .regular).lineLimit(1)
          if let detail { Text(detail).font(.caption2).foregroundStyle(.mutedText) }
          Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(on ? Color.textColor : Color.textColor.opacity(0.8))
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(on ? Color.mutedSurface : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var railDates: some View {
      railGroup("When") {
        ForEach(Self.when, id: \.1) { spec, label in
          railRow(label, on: store.filters.when == spec) { store.filters.when = spec }
        }
        railRow("Custom range", on: custom != nil) {
          let today = CalendarMath.todayIso()
          if custom == nil { store.filters.when = .range(from: String(today.prefix(8)) + "01", to: today) }
        }
        if let custom {
          VStack {
            DatePicker(
              "From",
              selection: day(custom.from) { store.filters.when = .range(from: $0, to: max($0, custom.to)) },
              displayedComponents: .date)
            DatePicker(
              "To",
              selection: day(custom.to) { store.filters.when = .range(from: min($0, custom.from), to: $0) },
              displayedComponents: .date)
          }
          .font(.caption)
          .padding(.horizontal, 8).padding(.top, 6)
        }
      }
    }

    /// Accounts under their bank, with their last digits, as the web lists them.
    @ViewBuilder private var railAccounts: some View {
      let all = model.derived?.base ?? []
      let offered = store.filters.offered(all)
      let banks = offered.reduce(into: [String]()) { if !$0.contains($1.institution) { $0.append($1.institution) } }
      railGroup("Accounts") {
        railRow("All accounts", on: store.filters.accounts.isEmpty) { store.filters.accounts = [] }
        Toggle(
          "Show investment accounts",
          isOn: Binding(
            get: { store.filters.investments }, set: { store.filters.showInvestments($0, accounts: all) })
        )
        .toggleStyle(.switch).controlSize(.small)
        .font(.subheadline)
        .padding(.horizontal, 8).padding(.vertical, 6)
        ForEach(banks, id: \.self) { bank in
          Text(bank.isEmpty ? "Added by you" : bank).font(.caption2).foregroundStyle(.mutedText)
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
          ForEach(offered.filter { $0.institution == bank }) { account in
            railRow(
              account.name, detail: account.mask.map { "…\($0)" },
              on: store.filters.accounts.contains(account.id)
            ) {
              toggle(&store.filters.accounts, account.id)
            }
          }
        }
      }
    }
  #endif

  private func toggle<T: Equatable>(_ list: inout [T], _ value: T) {
    if let at = list.firstIndex(of: value) { list.remove(at: at) } else { list.append(value) }
  }

  private func day(_ iso: String, set: @escaping (String) -> Void) -> Binding<Date> {
    Binding(get: { dateOf(iso) }, set: { set(CalendarMath.todayIso(now: $0)) })
  }
}

extension View {
  fileprivate func card() -> some View {
    padding(.horizontal, 16).padding(.vertical, 10).background(.surface, in: RoundedRectangle(cornerRadius: 22))
  }
}

/// Local midnight of an ISO day, for a date picker.
func dateOf(_ iso: String) -> Date {
  (try? Date(iso, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())) ?? Date()
}
