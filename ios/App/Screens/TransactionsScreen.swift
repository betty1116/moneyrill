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
  @State private var windowWidth: CGFloat = 0
  private var size: PageSize { PageSize(width: windowWidth) }
  /// The web docks the open transaction beside the list from 1101 points; narrower, it is a sheet.
  private var docked: Bool { size == .wide }

  var body: some View {
    let groups = Transactions.groupByDate(store.paging.rows, skipInvestments: true)
    Group {
      if size == .compact {
        list(groups)
      } else {
        wide(groups)
      }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    #if os(iOS)
      .navigationTitle("Transactions")
      .toolbar {
        ToolbarItem(placement: .principal) { Text("") }
        if size == .compact {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Add transaction", systemImage: "plus") { adding = true }
          }
        }
      }
    #endif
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
    #if DEBUG
      // Development only: MONEYRILL_OPEN_FIRST_TRANSACTION opens the first transaction, to look at the docked detail.
      .onChange(of: store.paging.rows.first?.id) { _, id in
        if id != nil, open == nil, ProcessInfo.processInfo.environment["MONEYRILL_OPEN_FIRST_TRANSACTION"] == "true" {
          open = store.paging.rows.first
        }
      }
      // MONEYRILL_OPEN_SHEET=addTransaction opens the new-transaction sheet.
      .task {
        if ProcessInfo.processInfo.environment["MONEYRILL_OPEN_SHEET"] == "addTransaction" {
          try? await Task.sleep(for: .seconds(3))
          adding = true
        }
      }
    #endif
    // Investment accounts are off again on the next visit.
    .onChange(of: model.tab) { _, tab in
      if tab != .transactions { store.filters.showInvestments(false, accounts: model.derived?.base ?? []) }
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
    .transactionDetail(
      sheeted, categories: store.categories, onSaved: { store.replace($0) }, onDeleted: { store.remove($0) })
    .sheet(item: $picking) { transaction in
      CategorySheet(categories: store.categories, transaction: transaction) { id in
        Task { await setCategory(id, on: transaction) }
      }
    }
  }

  /// The detail is a sheet unless it is docked beside the list.
  private var sheeted: Binding<MoneyrillKit.Transaction?> {
    Binding(get: { docked ? nil : open }, set: { open = $0 })
  }

  /// The web's wide page: filters on the left, the list, and the open transaction docked on the right.
  private func wide(_ groups: [DayGroup]) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      PageHeading(title: "Transactions", sentence: sentence)
        .padding(.horizontal, 0)
      HStack(alignment: .top, spacing: 24) {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            Button { adding = true } label: {
              Label("Add transaction", systemImage: "plus").fontWeight(.medium)
                .foregroundStyle(.page).frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(.textColor, in: Capsule())
            }
            .buttonStyle(.plain)
            SearchField(prompt: "Search transactions", text: $store.filters.q)
            TransactionFilterGroups(store: store, showAll: true)
          }
          .frame(width: 230)
        }
        .frame(width: 230)
        .padding(.leading, -2)
        list(groups).frame(minWidth: 300, maxWidth: .infinity)
        if docked, let transaction = open {
          TransactionDetailSheet(
            transaction: transaction, categories: store.categories, onSaved: { store.replace($0); open = $0 },
            onDeleted: { store.remove($0); open = nil }, docked: true
          )
          .id(transaction.id)
          #if os(macOS)
            .padding(.top, 34) // the close button's row
            .background(.surface)
            .environment(\.dismissPanel) { open = nil }
          #endif
          .frame(width: 380)
          .clipShape(RoundedRectangle(cornerRadius: 26))
          .overlay(alignment: .topTrailing) {
            Button { open = nil } label: {
              Image(systemName: "xmark").font(.caption.weight(.semibold)).padding(10)
                .background(.surface, in: Circle())
            }
            .buttonStyle(.plain).padding(12).accessibilityLabel("Close")
          }
        }
      }
    }
    .pagePadding(windowWidth)
    .padding(.top, 8)
    .pageWidth()
    .background(.page)
  }

  private func list(_ groups: [DayGroup]) -> some View {
    #if os(macOS)
      cards(groups)
    #else
      phoneList(groups)
    #endif
  }

  #if os(macOS)
    /// The web's list: a day and its total, then the day's transactions in one card.
    private func cards(_ groups: [DayGroup]) -> some View {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 20) {
          if size == .compact {
            PageHeading(title: "Transactions", sentence: sentence)
            HStack(alignment: .top, spacing: 10) {
              SearchField(prompt: "Search transactions", text: $store.filters.q)
              Button { filtering = true } label: { FilterIcon(on: store.filters.picked > 0) }
                .buttonStyle(.plain)
                .accessibilityLabel(store.filters.picked > 0 ? "Filters (\(store.filters.picked))" : "Filters")
              Button { adding = true } label: { Image(systemName: "plus").frame(width: 42, height: 42) }
                .buttonStyle(.plain).accessibilityLabel("Add transaction")
            }
          }
          if let error = store.error {
            ErrorBanner(message: error) { Task { await store.load(model, debounce: false) } }
          } else if groups.isEmpty {
            if store.loading {
              ProgressView().frame(maxWidth: .infinity)
            } else {
              Text(emptyText).font(.caption).foregroundStyle(.mutedText).padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
          }
          ForEach(groups) { day in
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(Transactions.longDate(day.date))
                Spacer()
                Text(TransactionText.dayTotal(day.net, format: money)).wholeAmount()
                  .foregroundStyle(day.net > 0 && !money.isPrivate ? Color.positive : Color.mutedText)
              }
              .font(.system(size: 12)).foregroundStyle(.mutedText)
              .padding(.horizontal, 12)
              .accessibilityElement(children: .combine)
              VStack(spacing: 0) {
                ForEach(day.rows) { t in
                  Button { open = t } label: { TransactionRow(transaction: t, showsSource: true) }
                    .buttonStyle(HoverRowStyle(active: docked && open?.id == t.id))
                    .contextMenu {
                      if TransactionText.canEditCategory(t) { Button("Change category…") { picking = t } }
                    }
                    .accessibilityIdentifier("transaction")
                }
              }
              .padding(6)
              .background(.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
              .shadow(color: .black.opacity(0.08), radius: 10, y: 6)
            }
          }
          if store.paging.cursor != nil {
            Button("Load more") { Task { await store.more(model) } }
              .buttonStyle(DialogButtonStyle()).frame(maxWidth: .infinity)
          }
        }
        .padding(.bottom, 24)
        .padding(.horizontal, size == .compact ? 16 : 0)
      }
      .background(.page)
    }
  #endif

  private func phoneList(_ groups: [DayGroup]) -> some View {
    List {
      if size == .compact {
      Section {
        PageHeading(title: "Transactions", sentence: sentence)
        HStack(alignment: .top, spacing: 10) {
          SearchField(prompt: "Search transactions", text: $store.filters.q)
          Button {
            filtering = true
          } label: {
            FilterIcon(on: store.filters.picked > 0)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(store.filters.picked > 0 ? "Filters (\(store.filters.picked))" : "Filters")
          .accessibilityIdentifier("filters")
        }
        .clearRow()
      }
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
            Text(Transactions.dayHeading(day.date))
            Spacer()
            Text(TransactionText.dayTotal(day.net, format: money)).wholeAmount()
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
    .pageList()
    .scrollDismissesKeyboard(.immediately)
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
