import Charts
import MoneyrillKit
import SwiftUI

/// One category or merchant, period by period: a bar per period, then the chosen period's transactions.
struct HistoryScreen: View {
  private struct Key: Equatable {
    let query: ReportQuery
    let loaded: Int
  }

  private static let intervals = [("month", "Monthly"), ("quarter", "Quarterly"), ("year", "Yearly")]

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @State private var categories: [MoneyrillKit.Category]
  @State private var list = ReportList()
  @State private var target: HistoryTarget
  @State private var data: CashFlowReport?
  @State private var detail: CategoryReport?
  @State private var error: String?
  @State private var barLabel: String?
  @State private var filtering = false
  @State private var windowWidth: CGFloat = 0

  init(target: HistoryTarget, categories: [MoneyrillKit.Category]) {
    _target = State(initialValue: target)
    _categories = State(initialValue: categories)
  }

  private var today: String { CalendarMath.todayIso() }
  private var category: MoneyrillKit.Category? { categories.first { $0.id == target.categoryID } }
  private var name: String { target.merchant ?? category?.name ?? "" }

  private var title: String { [category?.emoji, name].compactMap { $0 }.joined(separator: " ") }

  private var query: ReportQuery {
    var query = target.query(today: today)
    query.interval = target.interval
    return query
  }

  var body: some View {
    let rows = data.map { Reports.historyRows($0.series, target.type, target.interval) } ?? []
    let chosen =
      rows.first { $0.start == target.period } ?? rows.last { $0.amount != 0 } ?? rows.last
    let only = chosen.map(periodQuery)
    #if os(macOS)
      return actions(wide(rows, chosen), only)
    #else
      return actions(phone(rows, chosen), only)
    #endif
  }

  #if os(macOS)
    @Environment(\.dismiss) private var dismiss

    /// The web's history page: the Reports heading, a breadcrumb back to the report, the bars in a card with the
    /// interval, the period and CSV, then the period's transactions beside its summary.
    private func wide(_ rows: [HistoryRow], _ chosen: HistoryRow?) -> some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          PageHeading(title: "Reports")
          HStack(spacing: 10) {
            Button { dismiss() } label: { Text(target.type == .expense ? "Spending" : "Income") }
              .buttonStyle(.plain).foregroundStyle(.mutedText)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.mutedText)
            Text(title).fontWeight(.semibold)
            Spacer()
            ReportDateButton(spec: $target.scope.date)
            Button { filtering = true } label: {
              Label(
                target.scope.filterCount > 0 ? "Filters (\(target.scope.filterCount))" : "Filters",
                systemImage: "line.3.horizontal.decrease")
            }
            .buttonStyle(PillStyle(selected: false, outlined: true))
            .accessibilityIdentifier("reportFilters")
          }
          .font(.subheadline)
          if let error { ErrorBanner(message: error) { Task { await load() } } }
          if data == nil {
            ProgressView().frame(maxWidth: .infinity)
          } else if rows.isEmpty {
            Text(emptyText).font(.caption).foregroundStyle(.mutedText)
          } else if let chosen {
            ZenCard(spacing: 14) {
              HStack(spacing: 10) {
                Text(title).font(.serif(22))
                Spacer()
                if target.merchant != nil {
                  // A merchant can be spent at and paid by: the web switches here, in the card.
                  Picker("Kind", selection: $target.type) {
                    Text("Spending").tag(CategoryType.expense)
                    Text("Income").tag(CategoryType.income)
                  }
                  .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Picker("Interval", selection: $target.interval) {
                  ForEach(Self.intervals, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                periodPicker(rows, chosen).labelsHidden().fixedSize()
                csv(rows)
              }
              bars(rows, chosen, height: 240)
            }
            Text(Reports.periodTitle(chosen.start, target.interval) + (chosen.partial ? " (so far)" : ""))
              .font(.serif(28, relativeTo: .title))
              .padding(.top, 8)
            let only = periodQuery(chosen)
            HStack(alignment: .top, spacing: 16) {
              ZenCard(spacing: 10) {
                ReportTransactionsCard(list: list, filter: reportFilter(only, type: target.type))
              }
              .frame(maxWidth: .infinity)
              if let detail {
                ZenCard(spacing: 10) { ReportSummaryCard(type: target.type, report: detail) }
                  .frame(width: 330)
              }
            }
          }
          PageFooter()
        }
        .padding(.top, 8)
        .pagePadding(windowWidth)
        .pageWidth()
      }
      .background(.page)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
      .navigationBarBackButtonHidden(true)
    }
  #endif

  private var emptyText: String {
    "No \(target.type == .expense ? "spending" : "income") in \(name) for this range\(target.merchant != nil ? " (transfers are not counted)" : "")."
  }

  private func phone(_ rows: [HistoryRow], _ chosen: HistoryRow?) -> some View {
    List {
      Section {
        PageHeading(title: title, sentence: []) { ReportDateButton(spec: $target.scope.date) }
        if target.merchant != nil {
          Picker("Kind", selection: $target.type) {
            Text("Spending").tag(CategoryType.expense)
            Text("Income").tag(CategoryType.income)
          }
          .pickerStyle(.segmented)
          .clearRow()
        }
      }
      .listSectionSpacing(8)
      if let error { ErrorBanner(message: error) { Task { await load() } } }
      if data == nil {
        ProgressView().frame(maxWidth: .infinity)
      } else if rows.isEmpty {
        Text(emptyText).font(.caption).foregroundStyle(.mutedText)
      } else if let chosen {
        chart(rows, chosen)
        period(chosen)
      }
    }
    .pageList()
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) { Text("") }
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          filtering = true
        } label: {
          FilterIcon(on: target.scope.filterCount > 0, inBar: true)
        }
        .accessibilityIdentifier("reportFilters")
      }
    }
  }

  /// Loading, the filter sheet and the chosen period: on both layouts.
  private func actions(_ content: some View, _ only: ReportQuery?) -> some View {
    content
    .reportList(list, only.map { reportFilter($0, type: target.type) }, categories: categories)
    .task(id: Key(query: only ?? query, loaded: model.loaded)) {
      if let only { detail = try? await model.client?.categoryReport(only) }
    }
    .task(id: model.loaded) {
      if let list = try? await model.client?.categories() { categories = list.categories }
    }
    .sheet(isPresented: $filtering) { ReportFilterSheet(scope: $target.scope, categories: categories) }
    .task(id: Key(query: query, loaded: model.loaded)) { await load() }
    .onChange(of: target.interval) { target.period = nil }
    .onChange(of: target.scope) { target.period = nil }
  }

  private func chart(_ rows: [HistoryRow], _ chosen: HistoryRow) -> some View {
    Section {
      HStack {
        intervalMenu
        Spacer()
        csv(rows).buttonStyle(.borderless)
      }
      .listRowSeparator(.hidden)
      bars(rows, chosen)
      periodPicker(rows, chosen)
    }
    .listRowBackground(Color.surface)
  }

  private var intervalMenu: some View {
    Menu {
      Picker("Interval", selection: $target.interval) {
        ForEach(Self.intervals, id: \.0) { Text($0.1).tag($0.0) }
      }
    } label: {
      HStack(spacing: 4) {
        Text(Self.intervals.first { $0.0 == target.interval }?.1 ?? "")
        Image(systemName: "chevron.up.chevron.down").font(.caption)
      }
    }
    .accessibilityIdentifier("historyInterval")
  }

  private func csv(_ rows: [HistoryRow]) -> some View {
    csvLink(
      "\(name.lowercased().replacing(/\W+/, with: "-"))-by-period.csv", ["Period start", "Period end", name],
      rows.map { [$0.start, $0.end, $0.value] })
  }

  private func periodPicker(_ rows: [HistoryRow], _ chosen: HistoryRow) -> some View {
    Picker("Period", selection: Binding(get: { chosen.start }, set: { target.period = $0 })) {
      ForEach(rows, id: \.start) { Text(Reports.periodTitle($0.start, target.interval)).tag($0.start) }
    }
  }

  private func bars(_ rows: [HistoryRow], _ chosen: HistoryRow, height: CGFloat = 220) -> some View {
    let average = Reports.averageOf(rows.map { ($0.value, $0.partial) })
    let color = target.type == .expense ? Color.clay : Color.positive
    return Chart {
      ForEach(rows, id: \.start) { row in
        BarMark(x: .value("Period", row.label), y: .value(name, row.amount))
          .foregroundStyle(color.opacity(row.start == chosen.start ? 1 : 0.5))
          .accessibilityLabel(row.label)
          .accessibilityValue(money.cash(row.amount))
      }
      if let average, rows.count > 1 {
        RuleMark(y: .value("Average", average))
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
          .foregroundStyle(Color.mutedText)
          .annotation(position: .top, alignment: .trailing) {
            Text(money.isPrivate ? "Average" : "Average \(money.cash(average))")
              .font(.caption2).foregroundStyle(.mutedText)
          }
      }
    }
    .chartXAxis {
      #if os(macOS)
        // A Mac window has the room to name every period, as the web does, up to a year of months.
        let shown = rows.count <= 13 ? Set(rows.map(\.label)) : Set(periodAxis(rows.map(\.label)))
      #else
        let shown = periodAxis(rows.map(\.label))
      #endif
      AxisMarks { value in
        if let label = value.as(String.self), shown.contains(label) {
          AxisValueLabel(collisionResolution: .disabled) { Text(label).fixedSize() }
        }
      }
    }
    .chartYAxis(.hidden)
    .chartClickSelection(value: $barLabel)
    .frame(height: height)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .onChange(of: barLabel) { _, label in
      if let row = rows.first(where: { $0.label == label }) { target.period = row.start }
    }
  }

  /// The chosen period cut to the date range.
  private func periodQuery(_ row: HistoryRow) -> ReportQuery {
    var only = target.query(today: today)
    only.from = Day(max(row.start, only.from?.iso ?? row.start))
    only.to = Day(min(row.end, only.to?.iso ?? row.end))
    only.type = target.type
    return only
  }

  @ViewBuilder private func period(_ row: HistoryRow) -> some View {
    let only = periodQuery(row)
    Section {
      Text(Reports.periodTitle(row.start, target.interval) + (row.partial ? " (so far)" : ""))
        .font(.serif(28, relativeTo: .title))
        .listRowBackground(Color.clear)
    }
    ReportTransactions(list: list, filter: reportFilter(only, type: target.type))
    if let detail { ReportSummary(type: target.type, report: detail) }
  }

  private func load() async {
    guard let client = model.client else { return }
    do {
      let report = try await client.cashFlowReport(query)
      if !Task.isCancelled { (data, error) = (report, nil) }
    } catch let failure as APIError where failure.signedOut {
      model.handle(failure)
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }
}
