import MoneyrillKit
import SwiftUI

struct TransactionsScreen: View {
  private struct Request: Equatable {
    let filters: TransactionFilters
    let run: String?
  }

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @State private var store = TransactionStore()
  @State private var filtering = false
  @State private var open: MoneyrillKit.Transaction?
  @State private var picking: MoneyrillKit.Transaction?
  @State private var sentence: Sentence = []
  @State private var adding = false

  var body: some View {
    let groups = Transactions.groupByDate(store.paging.rows, skipInvestments: true)
    List {
      Section {
        PageHeading(title: "Transactions", sentence: sentence)
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        Button {
          filtering = true
        } label: {
          Label(
            store.filters.picked > 0 ? "Filters (\(store.filters.picked))" : "Filters",
            systemImage: "slider.horizontal.3")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("filters")
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
      }
      if let error = store.error {
        ErrorBanner(message: error) { Task { await store.load(model, debounce: false) } }
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets())
      } else if groups.isEmpty {
        if store.loading {
          ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
        } else {
          Text(emptyText).font(.caption).foregroundStyle(.mutedText).listRowBackground(Color.surface)
        }
      }
      ForEach(groups) { day in
        Section {
          ForEach(day.rows) { row($0) }
        } header: {
          HStack {
            Text(Transactions.longDate(day.date))
            Spacer()
            Text(TransactionText.dayTotal(day.net, format: money))
              .foregroundStyle(day.net > 0 && !money.isPrivate ? Color.positive : Color.mutedText)
          }
          .textCase(nil)
          .accessibilityElement(children: .combine)
        }
        .listRowBackground(Color.surface)
      }
      if store.paging.cursor != nil {
        Button("Load more") { Task { await store.more(model) } }
          .frame(maxWidth: .infinity)
          .listRowBackground(Color.surface)
      }
    }
    .scrollContentBackground(.hidden)
    .background(.page)
    .navigationTitle("Transactions")
    .toolbar { ToolbarItem(placement: .principal) { Text("") } }
    .searchable(text: $store.filters.q, prompt: "Search transactions")
    .autocorrectionDisabled()
    .refreshable {
      await model.load()
      await store.load(model, debounce: false)
    }
    .task(id: Request(filters: store.filters, run: model.overview?.runs.first.map { "\($0.id)" })) {
      await store.load(model)
    }
    .task(id: model.loaded) {
      await store.loadCategories(model)
      await loadSentence()
    }
    // Investment accounts are off again on the next visit.
    .onChange(of: model.tab) { _, tab in
      if tab != .transactions { store.filters.showInvestments(false, accounts: model.derived?.base ?? []) }
    }
    .overlay(alignment: .bottomTrailing) {
      Button {
        adding = true
      } label: {
        Image(systemName: "plus").font(.title2).frame(width: 36, height: 36)
      }
      .buttonStyle(.glassProminent)
      .buttonBorderShape(.circle)
      .padding(20)
      .accessibilityLabel("Add transaction")
    }
    .sheet(isPresented: $adding) {
      AddTransactionSheet(categories: store.categories) { added in
        // Something added to an investment account would otherwise vanish from the list.
        if added.accountKind == .investment { store.filters.investments = true }
        Task {
          await model.load()
          await store.load(model, debounce: false)
        }
      }
    }
    .sheet(isPresented: $filtering) { TransactionFiltersSheet(store: store) }
    .sheet(item: $open) { transaction in
      TransactionDetailSheet(
        transaction: transaction, categories: store.categories, onSaved: { store.replace($0) },
        onDeleted: { store.remove($0) })
    }
    .sheet(item: $picking) { transaction in
      CategorySheet(categories: store.categories, transaction: transaction) { id in
        Task { await setCategory(id, on: transaction) }
      }
    }
  }

  private var emptyText: String {
    if store.filters.isFiltering { return "No transactions match these filters." }
    return model.derived?.production == true
      ? "No transactions yet. Sync a connected bank or card account."
      : "No transactions yet. Load the sandbox samples in Settings, then sync."
  }

  private func row(_ transaction: MoneyrillKit.Transaction) -> some View {
    Button {
      open = transaction
    } label: {
      TransactionRow(transaction: transaction)
    }
    .accessibilityIdentifier("transaction")
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      if TransactionText.canEditCategory(transaction) {
        Button("Category", systemImage: "tag") { picking = transaction }.tint(.sage)
      }
    }
  }

  private func setCategory(_ id: Int?, on transaction: MoneyrillKit.Transaction) async {
    var change = TransactionChange()
    change.categoryID = id.map { .set($0) } ?? .clear
    await model.perform("Category saved") {
      store.replace(try await $0.updateTransaction(transaction.id, change))
    }
  }

  /// This month in a sentence, counted as on the web: included accounts, no brokerage activity.
  private func loadSentence() async {
    guard let client = model.client, model.loaded > 0 else { return }
    let today = CalendarMath.todayIso()
    var query = ReportQuery()
    query.from = Day(today.prefix(8) + "01")
    query.to = Day(today)
    query.today = Day(today)
    query.interval = "month"
    var filter = TransactionFilter()
    filter.from = query.from
    filter.to = query.to
    filter.limit = 500
    do {
      let report = try await client.cashFlowReport(query)
      let page = try await client.transactions(filter)
      let rows = page.transactions.filter { $0.accountIncluded && $0.activity != .investment }
      let totals = report.breakdown.totals
      sentence = Summary(format: money).transactionsSentence(
        count: rows.count, more: page.nextCursor != nil, out: totals.expenses.double, inn: totals.income.double,
        pending: rows.filter(\.pending).count)
    } catch {
      sentence = []
    }
  }
}
