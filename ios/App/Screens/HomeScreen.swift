import MoneyrillKit
import SwiftUI

/// What Home asks for beyond the overview. nil means not answered yet.
private struct HomeData {
  var month: CashFlowReport?
  var recent: [MoneyrillKit.Transaction]?
  var comparison: Comparison?
}

struct HomeScreen: View {
  #if os(macOS)
    /// The Mac app's list of what is left to set up, above the net worth.
    var notice: AnyView?
  #endif
  @Environment(AppModel.self) private var model
  @State private var opened: MoneyrillKit.Transaction?
  @State private var categories: [MoneyrillKit.Category] = []
  @Environment(\.money) private var money
  @State private var data = HomeData()
  @State private var customizing = false
  /// The window's width, measured here: the page's grid and padding follow it like the web's breakpoints.
  @State private var windowWidth: CGFloat = 0
  private var size: PageSize { PageSize(width: windowWidth) }

  var body: some View {
    Group {
      if let derived = model.derived {
        page(derived)
      } else if model.loading {
        LoadingView()
      } else {
        ScrollView {
          ErrorBanner(message: model.error ?? "Nothing could be loaded.") { Task { await model.load() } }.padding(16)
        }
      }
    }
    .background(.page)
    .sheet(item: $opened) { transaction in
      TransactionDetailSheet(transaction: transaction, categories: categories, onSaved: { _ in }, onDeleted: { _ in })
    }
    .task(id: model.loaded) {
      if let list = try? await model.client?.categories() { categories = list.categories }
    }
    .task(id: model.loaded) { await loadMonthAndRecent() }
    .task(id: "\(model.loaded) \(model.homeLayout.compare.rawValue)") { await loadComparison() }
    .sheet(isPresented: $customizing) { CustomizeHomeSheet() }
  }

  /// The web's spans at 1101 and up (of 12), and at 641 up to 1100 (of 2): the wide cards take a whole row there.
  private func spans(_ widget: WidgetID) -> (medium: Int, wide: Int) {
    switch widget {
    case .spending: (2, 8)
    case .categories: (2, 5)
    case .transactions: (2, 7)
    case .month, .assets, .accounts, .investments: (1, 4)
    }
  }

  private func page(_ derived: Derived) -> some View {
    ScrollView {
      VStack(spacing: 14) {
        // The web greets above the net worth on a wide page.
        if size != .compact {
          Text("\(greeting). Here's where you stand today.").font(.body).foregroundStyle(.mutedText).padding(.top, 8)
        }
        #if os(macOS)
          if let notice { notice }
        #endif
        hero(derived)
        let shown = model.homeLayout.visibleWidgets
        DenseGrid(size: size, spacing: 16) {
          ForEach(Array(shown.enumerated()), id: \.element) { index, widget in
            card(widget, derived)
              .gridSpan(medium: spans(widget).medium, wide: spans(widget).wide)
              // The first card overlaps the bottom of the chart (a phone's one column).
              .padding(.top, index == 0 && derived.chart.count > 1 && size == .compact ? -44 : 0)
          }
        }
        .environment(\.fillsRow, true)
        if shown.isEmpty {
          ZenCard {
            Text("Every module is hidden.").font(.subheadline).foregroundStyle(.mutedText)
            Button("Customize") { customizing = true }.buttonStyle(.bordered)
          }
        }
        if let error = model.error {
          ErrorBanner(message: error) { Task { await model.load() } }
        }
        if size != .compact { PageFooter() }
      }
      .pagePadding(windowWidth)
      .padding(.top, 16)
      .padding(.bottom, 16)
      .pageWidth()
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    .refreshable { await model.load() }
  }

  private func hero(_ derived: Derived) -> some View {
    @Bindable var model = model
    return HeroView(
      netWorth: derived.net, change: derived.netChange, changePercent: derived.netPercent,
      changeNote: Summary.changePhrase(derived.activePeriod, derived.span), points: derived.chart,
      togglePrivate: { model.isPrivate.toggle() }
    ) {
      RangePicker(selection: $model.input.homePeriod, compact: true)
    }
  }

  @ViewBuilder private func card(_ widget: WidgetID, _ derived: Derived) -> some View {
    switch widget {
    case .month: MonthCard(report: data.month)
    case .assets: AssetsCard(derived: derived)
    case .accounts: AccountsCard(derived: derived)
    case .investments: InvestmentsCard(derived: derived)
    case .categories: CategoriesCard(report: data.month)
    case .transactions: RecentCard(transactions: data.recent) { opened = $0 }
    case .spending: SpendingCard(comparison: data.comparison)
    }
  }

  private var today: String { CalendarMath.todayIso() }

  private var greeting: String {
    switch Calendar.current.component(.hour, from: Date()) {
    case 5..<12: "Good morning"
    case 12..<17: "Good afternoon"
    default: "Good evening"
    }
  }

  private func loadMonthAndRecent() async {
    guard let client = model.client, model.loaded > 0 else { return }
    var query = ReportQuery()
    query.from = Day(today.prefix(8) + "01")
    query.to = Day(today)
    query.today = Day(today)
    query.interval = "month"
    var filter = TransactionFilter()
    filter.limit = 6
    do {
      data.month = try await client.cashFlowReport(query)
      data.recent = try await client.transactions(filter).transactions
    } catch {
      model.handle(error)
    }
  }

  private func loadComparison() async {
    guard let client = model.client, model.loaded > 0 else { return }
    let mode = model.homeLayout.compare
    let plan = SpendingCompare.comparisonPlan(mode, today)
    var query = ReportQuery()
    query.from = Day(plan.from)
    query.to = Day(plan.to)
    query.today = Day(today)
    query.interval = plan.interval
    do {
      let report = try await client.cashFlowReport(query)
      let series = report.series.map { SpendPoint(start: $0.start.iso, expenses: "\($0.expenses.value)") }
      data.comparison = SpendingCompare.buildComparison(mode, today, series)
    } catch {
      model.handle(error)
    }
  }
}
