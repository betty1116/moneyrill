import Charts
import MoneyrillKit
import SwiftUI

struct ReportsScreen: View {
  private struct Key: Equatable {
    let query: ReportQuery
    let page: ReportPage
    let loaded: Int
  }

  private static let intervals = [("month", "Monthly"), ("quarter", "Quarterly"), ("year", "Yearly")]
  private static let top = 6

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @State private var categories: [MoneyrillKit.Category] = []
  @State private var cashFlow: CashFlowReport?
  @State private var breakdown: CategoryReport?
  @State private var interval = "month"
  @State private var choice = BreakdownChoice.automatic
  @State private var expanded: Set<CategoryType> = []
  @State private var allLegend = false
  @State private var error: String?
  @State private var barDate: String?
  @State private var list = ReportList()
  @State private var filtering = false
  @State private var windowWidth: CGFloat = 0
  private var size: PageSize { PageSize(width: windowWidth) }

  private var today: String { CalendarMath.todayIso() }
  private var type: CategoryType { model.reportPage == .income ? .income : .expense }

  private var query: ReportQuery {
    var query = model.reportScope.query(today: today)
    if model.reportPage == .cashFlow {
      query.interval = interval
      choice.apply(to: &query, today: today, interval: interval)
    } else {
      query.type = type
    }
    return query
  }

  var body: some View {
    @Bindable var model = model
    Group {
      if size != .compact { model.reportPage == .cashFlow ? AnyView(wide) : AnyView(wideCategory) } else { phoneList }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    .reportList(
      list,
      model.reportPage == .cashFlow ? nil : reportFilter(model.reportScope.query(today: today), type: type),
      categories: categories)
    #if os(iOS)
      .navigationTitle("Reports")
      .toolbar {
        ToolbarItem(placement: .principal) { Text("") }
        if size == .compact {
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              filtering = true
            } label: {
              FilterIcon(on: model.reportScope.filterCount > 0, inBar: true)
            }
            .accessibilityIdentifier("reportFilters")
          }
        }
      }
    #endif
    .sheet(isPresented: $filtering) { ReportFilterSheet(scope: $model.reportScope, categories: categories) }
    .navigationDestination(item: $model.historyTarget) { HistoryScreen(target: $0, categories: categories) }
    .refreshable {
      await model.load()
      await load()
    }
    .task(id: Key(query: query, page: model.reportPage, loaded: model.loaded)) { await load() }
    .task(id: model.loaded) {
      if let list = try? await model.client?.categories() { categories = list.categories }
    }
    .onChange(of: model.reportScope) { choice = .automatic; allLegend = false; expanded = [] }
    .onChange(of: interval) { choice = .automatic }
    .onChange(of: model.reportPage) { breakdown = nil; allLegend = false }
  }

  /// The web's wide cash flow page: the chart, four totals across, then spending beside income.
  @ViewBuilder private var wide: some View {
    @Bindable var model = model
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        wideHeading
        if let error { ErrorBanner(message: error) { Task { await load() } } }
        if let data = cashFlow {
          if data.firstDate == nil {
            Text(emptyText("income or spending")).font(.caption).foregroundStyle(.mutedText)
          } else {
            #if os(macOS)
              ZenCard { wideTrend(data) }
            #else
              ZenCard { trend(data) }
            #endif
            HStack(spacing: 16) {
              stat("Total income", money.cash(data.totals.income.double), tone: .positive)
              stat("Total expenses", money.cash(data.totals.expenses.double), tone: .clay)
              stat("Total net income", money.cash(data.totals.net.double), tone: .textColor)
              stat("Savings rate", data.totals.savingsRate.map { "\($0.formatted())%" } ?? "—", tone: .textColor)
            }
            let bounds = choice.bounds(today: today, interval: interval, from: query.from?.iso, to: query.to?.iso)
            let picker = breakdownMenu(data, bounds?.start)
            DenseGrid(size: size, spacing: 16) {
              ZenCard { bars("Where it went", picker, data.breakdown.expenses, .expense, open: .spending) }
                .gridSpan(medium: 1, wide: 6)
              ZenCard { bars("Where it came from", picker, data.breakdown.income, .income, open: .income) }
                .gridSpan(medium: 1, wide: 6)
            }
            breakdownSections(data, only: true)
          }
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
        PageFooter()
      }
      .pagePadding(windowWidth)
      .padding(.top, 8).padding(.bottom, 16)
      .pageWidth()
    }
  }

  @ViewBuilder private var wideHeading: some View {
    @Bindable var model = model
    PageHeading(title: "Reports", sentence: sentence) {
      HStack(spacing: 8) {
        #if os(macOS)
          // The web's pills: one per report, the range, then Filters.
          ForEach(ReportPage.allCases, id: \.self) { page in
            Button(page.rawValue) { model.reportPage = page }
              .buttonStyle(PillStyle(selected: model.reportPage == page))
          }
          ReportDateButton(spec: $model.reportScope.date).padding(.leading, 4)
          Button { filtering = true } label: {
            Label(
              model.reportScope.filterCount > 0 ? "Filters (\(model.reportScope.filterCount))" : "Filters",
              systemImage: "line.3.horizontal.decrease")
          }
          .buttonStyle(PillStyle(selected: false, outlined: true))
          .accessibilityIdentifier("reportFilters")
        #else
          Picker("Reports", selection: $model.reportPage) {
            ForEach(ReportPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .pickerStyle(.segmented).labelsHidden().frame(width: 290)
          ReportDateButton(spec: $model.reportScope.date)
          Button { filtering = true } label: {
            FilterIcon(on: model.reportScope.filterCount > 0, inBar: true)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("reportFilters")
        #endif
      }
    }
  }

  /// The web's wide Spending and Income pages: the donut beside the categories, then the transactions and a summary.
  @ViewBuilder private var wideCategory: some View {
    let noun = type == .expense ? "spending" : "income"
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        wideHeading
        if let error { ErrorBanner(message: error) { Task { await load() } } }
        if let data = breakdown, data.type == type {
          let legend = Reports.legend(data.slices)
          let bounds = ReportDates.resolveSpec(model.reportScope.date, today)
          if legend.all.isEmpty {
            Text(emptyText(noun)).font(.caption).foregroundStyle(.mutedText)
          } else {
            #if os(macOS)
              ZenCard(spacing: 16) {
                HStack {
                  Text(
                    ReportDates.rangeLabel(
                      bounds.from ?? data.summary.firstDate?.iso, bounds.to ?? data.summary.lastDate?.iso)
                  )
                  .font(.serif(22))
                  Spacer()
                  csvLink(
                    "\(noun)-by-category.csv", ["Category", "Group", "Amount", "Share (%)"],
                    data.slices.map { [$0.category.name, $0.category.group, "\($0.amount.value)", "\($0.share)"] })
                }
                HStack(alignment: .center, spacing: 40) {
                  donut(data, legend.items).frame(width: 260)
                  VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 4), spacing: 16) {
                      ForEach(allLegend ? legend.all : legend.items) { item in legendCell(data, item) }
                    }
                    if legend.all.count > legend.items.count {
                      Button(allLegend ? "Show fewer categories" : "Show all categories") { allLegend.toggle() }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(.sage)
                    }
                  }
                }
              }
            #else
            DenseGrid(size: size, spacing: 16) {
              ZenCard(spacing: 12) {
                HStack {
                  Text(
                    ReportDates.rangeLabel(
                      bounds.from ?? data.summary.firstDate?.iso, bounds.to ?? data.summary.lastDate?.iso)
                  )
                  .font(.caption).foregroundStyle(.mutedText)
                  Spacer()
                  csvLink(
                    "\(noun)-by-category.csv", ["Category", "Group", "Amount", "Share (%)"],
                    data.slices.map { [$0.category.name, $0.category.group, "\($0.amount.value)", "\($0.share)"] })
                }
                donut(data, legend.items)
              }
              .gridSpan(medium: 1, wide: 5)
              ZenCard(spacing: 10) {
                ForEach(allLegend ? legend.all : legend.items) { item in legendRow(data, item) }
                if legend.all.count > legend.items.count {
                  Button(allLegend ? "Show fewer categories" : "Show all categories") { allLegend.toggle() }
                    .buttonStyle(.plain).font(.subheadline).foregroundStyle(.sage)
                }
              }
              .gridSpan(medium: 1, wide: 7)
            }
            #endif
          }
          DenseGrid(size: size, spacing: 16) {
            ZenCard(spacing: 10) {
              ReportTransactionsCard(list: list, filter: reportFilter(model.reportScope.query(today: today), type: type))
            }
            .gridSpan(medium: 1, wide: 8)
            ZenCard(spacing: 10) { ReportSummaryCard(type: type, report: data) }
              .gridSpan(medium: 1, wide: 4)
          }
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
        PageFooter()
      }
      .pagePadding(windowWidth)
      .padding(.top, 8).padding(.bottom, 16)
      .pageWidth()
    }
  }

  private func stat(_ label: String, _ value: String, tone: Color) -> some View {
    ZenCard(spacing: 6) {
      Text(label).font(.caption).foregroundStyle(.mutedText)
      Text(value).font(.serif(34)).foregroundStyle(tone).lineLimit(1).minimumScaleFactor(0.6)
    }
  }

  private var phoneList: some View {
    @Bindable var model = model
    return List {
      Section {
        PageHeading(title: "Reports", sentence: sentence) { ReportDateButton(spec: $model.reportScope.date) }
        Picker("Reports", selection: $model.reportPage) {
          ForEach(ReportPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .clearRow()
      }
      if let error {
        ErrorBanner(message: error) { Task { await load() } }
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets())
      }
      if model.reportPage == .cashFlow { cashFlowSections } else { categorySections }
    }
    .pageList()
  }

  private var sentence: Sentence {
    guard let totals = cashFlow?.totals else { return [] }
    return Summary(format: money).reportsSentence(
      lead: Summary.reportLead(model.reportScope.date), income: totals.income.double,
      spending: totals.expenses.double, rate: totals.savingsRate, filtered: model.reportScope.filterCount > 0)
  }

  private func load() async {
    guard let client = model.client, model.loaded > 0 else { return }
    let request = query
    let page = model.reportPage
    do {
      if page == .cashFlow {
        let report = try await client.cashFlowReport(request)
        if !Task.isCancelled { cashFlow = report }
      } else {
        let report = try await client.categoryReport(request)
        // The heading's totals are the same on all three pages.
        var whole = model.reportScope.query(today: today)
        whole.interval = "year"
        let totals = try await client.cashFlowReport(whole)
        if !Task.isCancelled { (breakdown, cashFlow) = (report, totals) }
      }
      error = nil
    } catch let failure as APIError where failure.signedOut {
      model.handle(failure)
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }

  private func open(_ category: CategoryRef, _ type: CategoryType) {
    let picked = model.reportPage == .cashFlow
      ? choice.bounds(
        today: today, interval: interval, from: query.from?.iso, to: query.to?.iso)?.start : nil
    model.historyTarget = HistoryTarget(
      categoryID: category.id, type: type, interval: model.reportPage == .cashFlow ? interval : "month",
      period: picked, scope: model.reportScope)
  }

  private func emptyText(_ noun: String) -> String {
    let scope = model.reportScope
    if scope.filterCount > 0 { return "No \(noun) matches these filters." }
    if scope.date != .all { return "No \(noun) in this date range. Choose another range (All time shows everything)." }
    return model.derived?.production == true
      ? "No \(noun) yet. It appears after a bank or card account syncs, or after the Monarch import."
      : "No transactions yet. Load the sandbox samples in Settings, then sync."
  }

  // MARK: Cash flow

  @ViewBuilder private var cashFlowSections: some View {
    if let data = cashFlow {
      if data.firstDate == nil {
        Text(emptyText("income or spending")).font(.caption).foregroundStyle(.mutedText)
      } else {
        trend(data)
        totals(data)
        breakdownSections(data)
      }
    } else {
      ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
    }
  }

  private func trend(_ data: CashFlowReport) -> some View {
    let rows = Reports.chartRows(data.series, interval)
    let picked = choice.bounds(today: today, interval: interval, from: query.from?.iso, to: query.to?.iso)?.start
    return Section {
      HStack {
        // A picker's own button is inset from the card's edge; a menu's label is not.
        Menu {
          Picker("Interval", selection: $interval) {
            ForEach(Self.intervals, id: \.0) { Text($0.1).tag($0.0) }
          }
        } label: {
          HStack(spacing: 4) {
            Text(Self.intervals.first { $0.0 == interval }?.1 ?? "")
            Image(systemName: "chevron.up.chevron.down").font(.caption)
          }
        }
        .accessibilityIdentifier("interval")
        Spacer()
        csvLink(
          "cash-flow.csv", ["Period start", "Period end", "Income", "Expenses", "Net"],
          data.series.map {
            [$0.start.iso, $0.end.iso, "\($0.income.value)", "\($0.expenses.value)", "\($0.net.value)"]
          })
      }
      .buttonStyle(.borderless)
      .listRowSeparator(.hidden)
      // Income rises above $0 and expenses hang below it, in one column per period.
      Chart {
        ForEach(rows, id: \.start) { row in
          ForEach([("Income", row.income), ("Expenses", abs(row.expenses))], id: \.0) { kind, value in
            BarMark(x: .value("Period", row.label), y: .value(kind, kind == "Expenses" ? -value : value))
              .foregroundStyle(by: .value("Kind", kind))
              .opacity((picked.map { $0 == row.start } ?? (row.start == rows.last?.start)) ? 1 : 0.5)
              .accessibilityLabel("\(row.label), \(kind)")
              .accessibilityValue(money.cash(value))
          }
        }
        RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.zen(.chartTick)).lineStyle(StrokeStyle(lineWidth: 1))
        // The typical period for each side, as on a category's page; an unfinished period does not count.
        if rows.count > 1 {
          ForEach(averages(data), id: \.kind) { line in
            RuleMark(y: .value("Average", line.kind == "Expenses" ? -line.amount : line.amount))
              .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
              .foregroundStyle(line.kind == "Expenses" ? Color.clay : Color.positive)
              .accessibilityLabel("Average \(line.kind.lowercased())")
              .accessibilityValue(money.cash(line.amount))
          }
        }
      }
      .chartForegroundStyleScale(["Income": Color.positive, "Expenses": Color.clay])
      .chartXAxis {
        let shown = periodAxis(rows.map(\.label))
        AxisMarks { value in
          if let label = value.as(String.self), shown.contains(label) {
            AxisValueLabel(collisionResolution: .disabled) { Text(label).fixedSize() }
          }
        }
      }
      .chartYAxis {
        AxisMarks(values: .automatic(desiredCount: 3)) { value in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 5])).foregroundStyle(Color.zen(.chartGrid))
          AxisValueLabel {
            // Expenses are drawn below $0 but are not negative money.
            if !money.isPrivate, let amount = value.as(Double.self) { Text(money.axis(abs(amount))) }
          }
          .foregroundStyle(Color.zen(.chartTick))
        }
        // Each average's figure sits in the axis at the end of its line, in its colour; hidden amounts leave only the line.
        if rows.count > 1 && !money.isPrivate {
          AxisMarks(values: averages(data).map { $0.kind == "Expenses" ? -$0.amount : $0.amount }) { value in
            AxisValueLabel {
              if let amount = value.as(Double.self) {
                Text(money.cash(abs(amount), compact: true)).fontWeight(.semibold)
                  .foregroundStyle(amount < 0 ? Color.clay : Color.positive)
              }
            }
          }
        }
      }
      .chartClickSelection(value: $barDate)
      .frame(height: 220)
      .dynamicTypeSize(...DynamicTypeSize.xxLarge)
      .accessibilityIdentifier("cashFlowChart")
      .onChange(of: barDate) { _, label in
        guard let row = rows.first(where: { $0.label == label }) else { return }
        choice = picked == row.start ? .whole : .period(row.start, row.end)
      }
    } header: {
      Text("Income and expenses")
    }
    .listRowBackground(Color.surface)
  }

  #if os(macOS)
    /// The web's cash flow chart: income and expenses side by side for each period, every period named.
    private func wideTrend(_ data: CashFlowReport) -> some View {
      let rows = Reports.chartRows(data.series, interval)
      let picked = choice.bounds(today: today, interval: interval, from: query.from?.iso, to: query.to?.iso)?.start
      let unit = Self.intervals.first { $0.0 == interval }?.1.lowercased() ?? ""
      return VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 12) {
          Text("Income and expenses · \(unit)").font(.caption).foregroundStyle(.mutedText)
          Spacer()
          HStack(spacing: 12) {
            Label { Text("Income") } icon: { Circle().fill(Color.positive).frame(width: 7, height: 7) }
            Label { Text("Expenses") } icon: { Circle().fill(Color.clay).frame(width: 7, height: 7) }
          }
          .font(.caption2).foregroundStyle(.mutedText)
          Picker("Interval", selection: $interval) {
            ForEach(Self.intervals, id: \.0) { Text($0.1).tag($0.0) }
          }
          .labelsHidden().fixedSize().controlSize(.small)
          .accessibilityIdentifier("interval")
          csvLink(
            "cash-flow.csv", ["Period start", "Period end", "Income", "Expenses", "Net"],
            data.series.map {
              [$0.start.iso, $0.end.iso, "\($0.income.value)", "\($0.expenses.value)", "\($0.net.value)"]
            })
        }
        Chart {
          ForEach(rows, id: \.start) { row in
            ForEach([("Income", row.income), ("Expenses", abs(row.expenses))], id: \.0) { kind, value in
              BarMark(x: .value("Period", row.label), y: .value(kind, value), width: .ratio(0.8))
                .position(by: .value("Kind", kind), axis: .horizontal, span: .ratio(0.7))
                .foregroundStyle(by: .value("Kind", kind))
                .cornerRadius(4)
                .opacity((picked.map { $0 == row.start } ?? (row.start == rows.last?.start)) ? 1 : 0.55)
                .accessibilityLabel("\(row.label), \(kind)")
                .accessibilityValue(money.cash(value))
            }
          }
        }
        .chartForegroundStyleScale(["Income": Color.positive, "Expenses": Color.clay])
        .chartLegend(.hidden)
        .chartXAxis {
          AxisMarks { _ in AxisValueLabel().foregroundStyle(Color.zen(.chartTick)) }
        }
        .chartYAxis(.hidden)
        .chartClickSelection(value: $barDate)
        .frame(height: 200)
        .accessibilityIdentifier("cashFlowChart")
        .onChange(of: barDate) { _, label in
          guard let row = rows.first(where: { $0.label == label }) else { return }
          choice = picked == row.start ? .whole : .period(row.start, row.end)
        }
      }
    }
  #endif

  private func averages(_ data: CashFlowReport) -> [(kind: String, amount: Double)] {
    [("Income", data.series.map { ("\($0.income.value)", $0.partial) }),
     ("Expenses", data.series.map { ("\(abs($0.expenses.value))", $0.partial) })]
      .compactMap { kind, values in Reports.averageOf(values).map { (kind, $0) } }
  }

  private func totals(_ data: CashFlowReport) -> some View {
    Section {
      Figures(items: [
        ("Total income", money.cash(data.totals.income.double)),
        ("Total expenses", money.cash(data.totals.expenses.double)),
      ])
      Figures(items: [
        ("Total net income", money.cash(data.totals.net.double)),
        ("Savings rate", data.totals.savingsRate.map { "\($0.formatted())%" } ?? "—"),
      ])
    }
    .listRowBackground(Color.surface)
  }

  @ViewBuilder private func breakdownSections(_ data: CashFlowReport, only footer: Bool = false) -> some View {
    let bounds = choice.bounds(today: today, interval: interval, from: query.from?.iso, to: query.to?.iso)
    let unit = interval
    let picker = breakdownMenu(data, bounds?.start)
    if !footer {
      bars("Where it went", picker, data.breakdown.expenses, .expense, open: .spending)
      bars("Where it came from", picker, data.breakdown.income, .income, open: .income)
    }
    Section {
      let best = data.series.filter { !$0.partial }.max { $0.net.double < $1.net.double }
      if let best {
        let name =
          interval == "month"
          ? String(Reports.periodTitle(best.start.iso, "month").dropLast(5))
          : Reports.periodLabel(best.start.iso, interval, long: true)
        let sentence = Summary(format: money).bestPeriodSentence((unit, name, best.net.double))
        if !sentence.isEmpty { SentenceView(sentence: sentence, size: 20) }
      }
      if data.skippedNonUSD > 0 {
        Text(
          "\(data.skippedNonUSD) transaction\(data.skippedNonUSD == 1 ? "" : "s") in another currency \(data.skippedNonUSD == 1 ? "is" : "are") not included."
        )
        .font(.caption).foregroundStyle(.mutedText)
      }
    }
    .listRowBackground(Color.clear)
  }

  /// The period the breakdown is about, and the way to change it.
  private func breakdownMenu(_ data: CashFlowReport, _ start: String?) -> some View {
    let current = start == Reports.periodOf(today, interval).start
    let name =
      start.map {
        // "December so far": the year goes without saying for the period we are in.
        current && interval == "month"
          ? "\(Reports.periodTitle($0, interval).dropLast(5)) so far"
          : Reports.periodLabel($0, interval, long: true) + (current ? " so far" : "")
      } ?? "Whole range"
    return Menu {
      Picker(
        "Breakdown period",
        selection: Binding(
          get: { start ?? "" },
          set: { start in
            choice = data.series.first { $0.start.iso == start }.map { .period($0.start.iso, $0.end.iso) } ?? .whole
          })
      ) {
        Text("Whole range").tag("")
        ForEach(data.series, id: \.start) {
          Text(Reports.periodLabel($0.start.iso, interval, long: true)).tag($0.start.iso)
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(name)
        Image(systemName: "chevron.up.chevron.down").font(.caption2)
      }
      .font(.subheadline.weight(.medium))
    }
    .accessibilityLabel("Breakdown period")
    .accessibilityValue("\(name), \(ReportDates.rangeLabel(data.breakdown.from?.iso, data.breakdown.to?.iso))")
  }

  private func bars(
    _ title: String, _ period: some View, _ slices: [ReportSlice], _ type: CategoryType, open page: ReportPage
  ) -> some View {
    let all = expanded.contains(type)
    let shown = all ? slices : Array(slices.prefix(Self.top))
    let max = slices.map(\.amount.double).max() ?? 0
    return Section {
      if slices.isEmpty {
        Text(type == .expense ? "No expenses in this period." : "No income in this period.")
          .font(.caption).foregroundStyle(.mutedText)
      }
      ForEach(Array(shown.enumerated()), id: \.element.category.id) { index, slice in
        let tint = categoryColors[index % categoryColors.count]
        Button {
          open(slice.category, type)
        } label: {
          HStack(spacing: 12) {
            EmojiCircle(emoji: slice.category.emoji ?? "•", tint: tint)
            VStack(alignment: .leading, spacing: 6) {
              Text(slice.category.name).lineLimit(1)
              ProgressView(value: max > 0 ? Swift.max(0, min(1, slice.amount.double / max)) : 0)
                .tint(.zen(tint))
                .accessibilityHidden(true)
            }
            // As wide as the largest amount, so every bar ends at the same place.
            ZStack(alignment: .trailing) {
              Text(money.cash(max)).wholeAmount().hidden()
              VStack(alignment: .trailing, spacing: 2) {
                Text(money.cash(slice.amount.double)).wholeAmount()
                Text("\(slice.share.formatted())%").font(.caption2).foregroundStyle(.mutedText)
              }
            }
          }
          .font(.subheadline)
          .foregroundStyle(.textColor)
          .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("slice")
      }
      HStack {
        if slices.count > Self.top {
          Button(all ? "Show fewer" : "Show all \(slices.count)") { expanded.formSymmetricDifference([type]) }
        }
        Spacer()
        Button("\(page.rawValue) →") { model.reportPage = page }.accessibilityLabel("Open \(page.rawValue)")
      }
      .font(.subheadline)
      .buttonStyle(.borderless)
    } header: {
      SideBySide {
        Text(title).font(.serif(26, relativeTo: .title2)).foregroundStyle(.textColor)
          .accessibilityAddTraits(.isHeader)
          .frame(maxWidth: .infinity, alignment: .leading)
        period
      }
      .textCase(nil)
    }
    .listRowBackground(Color.surface)
  }

  // MARK: Spending and income

  @ViewBuilder private var categorySections: some View {
    let noun = type == .expense ? "spending" : "income"
    if let data = breakdown, data.type == type {
      let legend = Reports.legend(data.slices)
      let bounds = ReportDates.resolveSpec(model.reportScope.date, today)
      Section {
        if legend.all.isEmpty {
          Text(emptyText(noun)).font(.caption).foregroundStyle(.mutedText)
        } else {
          donut(data, legend.items)
          ForEach(allLegend ? legend.all : legend.items) { item in legendRow(data, item) }
          if legend.all.count > legend.items.count {
            Button(allLegend ? "Show fewer categories" : "Show all categories") { allLegend.toggle() }
          }
        }
      } header: {
        HStack {
          Text(
            ReportDates.rangeLabel(
              bounds.from ?? data.summary.firstDate?.iso, bounds.to ?? data.summary.lastDate?.iso))
          Spacer()
          csvLink(
            "\(noun)-by-category.csv", ["Category", "Group", "Amount", "Share (%)"],
            data.slices.map { [$0.category.name, $0.category.group, "\($0.amount.value)", "\($0.share)"] })
        }
        .textCase(nil)
      }
      .listRowBackground(Color.surface)
      ReportTransactions(list: list, filter: reportFilter(model.reportScope.query(today: today), type: type))
      ReportSummary(type: type, report: data)
    } else {
      ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
    }
  }

  private func color(_ name: String) -> Color {
    let themes: [ThemeColor] = [
      .cat1, .cat2, .cat3, .cat4, .cat5, .cat6, .cat7, .cat8, .cat9, .cat10, .cat11, .cat12,
    ]
    if let at = Reports.sliceColors.firstIndex(of: name) { return .zen(themes[at]) }
    return .zen(.muted)
  }

  private func donut(_ data: CategoryReport, _ items: [LegendItem]) -> some View {
    Chart(items) { item in
      SectorMark(angle: .value("Amount", Double(item.amount) ?? 0), innerRadius: .ratio(0.78), angularInset: 1)
        .foregroundStyle(color(item.color))
        .accessibilityLabel(item.label)
        .accessibilityValue("\(money.cash(Double(item.amount))), \(item.share.formatted()) percent")
    }
    .chartBackground { _ in
      VStack {
        Text(money.cash(data.total.double)).font(.headline).monospacedDigit()
        Text("Total").font(.caption2).foregroundStyle(.mutedText)
      }
    }
    .frame(height: 220)
  }

  /// The web's wide legend: a dot and the category, its amount and share under it.
  private func legendCell(_ data: CategoryReport, _ item: LegendItem) -> some View {
    Button {
      if let slice = data.slices.first(where: { $0.category.id == item.categoryID }) { open(slice.category, type) }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Circle().fill(color(item.color)).frame(width: 8, height: 8)
        VStack(alignment: .leading, spacing: 3) {
          Text(item.label).lineLimit(1).font(.caption)
          Text("\(money.cash(Double(item.amount))) (\(item.share.formatted())%)")
            .wholeAmount().font(.caption2).foregroundStyle(.mutedText)
        }
      }
      .foregroundStyle(.textColor)
      .accessibilityElement(children: .combine)
    }
    .buttonStyle(.plain)
    .disabled(item.categoryID == nil)
    .accessibilityIdentifier("slice")
  }

  private func legendRow(_ data: CategoryReport, _ item: LegendItem) -> some View {
    Button {
      if let slice = data.slices.first(where: { $0.category.id == item.categoryID }) { open(slice.category, type) }
    } label: {
      HStack(spacing: 10) {
        Circle().fill(color(item.color)).frame(width: 10, height: 10)
        Text(item.label).lineLimit(1)
        Spacer()
        Text("\(money.cash(Double(item.amount))) (\(item.share.formatted())%)")
          .wholeAmount()
          .font(.caption).foregroundStyle(.mutedText)
      }
      .font(.subheadline)
      .foregroundStyle(.textColor)
      .accessibilityElement(children: .combine)
    }
    .disabled(item.categoryID == nil)
    .accessibilityIdentifier("slice")
  }
}
