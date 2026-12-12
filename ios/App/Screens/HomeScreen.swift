import MoneyrillKit
import SwiftUI

/// What Home asks for beyond the overview. nil means not answered yet.
private struct HomeData {
  var month: CashFlowReport?
  var recent: [MoneyrillKit.Transaction]?
  var comparison: Comparison?
}

struct HomeScreen: View {
  private static let ranges = ["1W", "1M", "3M", "YTD", "1Y", "ALL"]

  @Environment(AppModel.self) private var model
  @State private var opened: MoneyrillKit.Transaction?
  @State private var categories: [MoneyrillKit.Category] = []
  @Environment(\.money) private var money
  @State private var data = HomeData()
  @State private var choosingDates = false
  @State private var customizing = false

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
    .sheet(isPresented: $choosingDates) { DateRangeSheet() }
    .sheet(isPresented: $customizing) { CustomizeHomeSheet() }
  }

  private func page(_ derived: Derived) -> some View {
    ScrollView {
      VStack(spacing: 14) {
        hero(derived)
        let shown = model.homeLayout.visibleWidgets
        ForEach(Array(shown.enumerated()), id: \.element) { index, widget in
          card(widget, derived)
            // The first card overlaps the bottom of the chart.
            .padding(.top, index == 0 && derived.chart.count > 1 ? -44 : 0)
        }
        if shown.isEmpty {
          ZenCard {
            Text("Every module is hidden.").font(.subheadline).foregroundStyle(.mutedText)
            Button("Customize") { customizing = true }.buttonStyle(.bordered)
          }
        }
        if let error = model.error {
          ErrorBanner(message: error) { Task { await model.load() } }
        }
      }
      .padding(16)
    }
    .refreshable { await model.load() }
  }

  private func hero(_ derived: Derived) -> some View {
    let hour = Calendar.current.component(.hour, from: Date())
    return HeroView(
      greeting: "\(Summary.greeting(hour)) \(Summary().homeSentence().map(\.text).joined())",
      netWorth: derived.net, change: derived.netChange, changePercent: derived.netPercent,
      changeNote: Summary.changePhrase(derived.activePeriod, derived.span), points: derived.chart,
      togglePrivate: { model.isPrivate.toggle() }
    ) {
      rangeControls
    }
  }

  private var rangeControls: some View {
    @Bindable var model = model
    let custom = model.input.homePeriod == Periods.custom ? model.input.customRange : nil
    return VStack(spacing: 6) {
      HStack(spacing: 8) {
        RangePicker(label: "Chart range", options: Self.ranges, selection: $model.input.homePeriod)
        Button {
          choosingDates = true
        } label: {
          Image(systemName: custom == nil ? "calendar" : "calendar.badge.checkmark")
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Custom dates")
      }
      // A segmented control cannot wrap: larger text here pushes the whole page sideways.
      .dynamicTypeSize(...DynamicTypeSize.xxLarge)
      if let custom {
        Text(ReportDates.rangeLabel(custom.from, custom.to)).font(.caption).foregroundStyle(.mutedText)
          .accessibilityIdentifier("customRange")
      }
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
