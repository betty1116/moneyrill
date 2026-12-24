import Charts
import MoneyrillKit
import SwiftUI

/// One module of Home: a titled card, with a link to the full page when there is one.
struct HomeCard<Content: View>: View {
  @Environment(AppModel.self) private var model
  let title: String
  var link: (label: String, tab: MoneyrillKit.Tab)?
  /// Where the link goes, when it is more than a tab.
  var follow: (() -> Void)?
  @ViewBuilder let content: Content

  var body: some View {
    ZenCard {
      CardTitle(title: title) {
        if let link {
          Button {
            if let follow { follow() } else { model.tab = link.tab }
          } label: {
            HStack(spacing: 3) {
              Text(link.label)
              Image(systemName: "arrow.right")
            }
            .font(.caption)
          }
          #if os(macOS)
            // The web's plain text link; a Mac button is otherwise drawn as a pill.
            .buttonStyle(.plain)
          #endif
          .foregroundStyle(.positive)
        }
      }
      content
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card \(title)")
  }
}

private struct Note: View {
  let text: String
  var body: some View { Text(text).font(.caption).foregroundStyle(.mutedText) }
}

struct MonthCard: View {
  @Environment(\.money) private var money
  @Environment(AppModel.self) private var model
  let report: CashFlowReport?

  var body: some View {
    HomeCard(
      title: "This month", link: ("Cash flow", .reports), follow: { model.openReport(.cashFlow, date: .thisMonth) }
    ) {
      if let totals = report?.breakdown.totals {
        SentenceView(
          sentence: Summary(format: money).monthSentence(
            income: totals.income.double, expenses: totals.expenses.double, rate: totals.savingsRate),
          size: 26)
        // Nothing kept: the whole bar is spending.
        let overspent = totals.expenses.double > totals.income.double
        Meter(fraction: overspent ? 1 : (totals.savingsRate ?? 0) / 100, tint: overspent ? .clay : .sage)
        Figures(items: [
          ("In", money.cash(totals.income.double)), ("Out", money.cash(totals.expenses.double)),
          ("Kept", money.cash(totals.net.double)),
        ])
      } else {
        Note(text: "Loading…")
      }
    }
  }
}

struct AssetsCard: View {
  @Environment(\.money) private var money
  let derived: Derived

  var body: some View {
    let problems = derived.base.filter { $0.lastError?.isEmpty == false }.count
    let count = derived.included.count
    let total = derived.assets + derived.liabilities
    HomeCard(title: "Assets and debt") {
      SentenceView(
        sentence: Summary(format: money).assetsSentence(assets: derived.assets, liabilities: derived.liabilities),
        size: 26)
      Meter(fraction: total > 0 ? derived.assets / total : 0, debtTrack: true)
      Figures(items: [("You own", money.cash(derived.assets)), ("You owe", money.cash(derived.liabilities))])
      Note(
        text: "\(count) account\(count == 1 ? "" : "s") counted"
          + (problems > 0 ? " · \(problems) need\(problems == 1 ? "s" : "") attention" : ""))
    }
  }
}

private struct Stat: View {
  let label: String
  let value: String

  var body: some View {
    HStack {
      Text(label).foregroundStyle(.mutedText)
      Spacer()
      Text(value).fontWeight(.medium).wholeAmount().foregroundStyle(.textColor)
    }
    .font(.subheadline)
    .accessibilityElement(children: .combine)
  }
}

struct AccountsCard: View {
  private static let kinds: [(AccountKind, String)] = [
    (.cash, "Cash"), (.investment, "Investments"), (.credit, "Credit cards"), (.loan, "Loans"),
  ]

  @Environment(\.money) private var money
  let derived: Derived

  var body: some View {
    HomeCard(title: "Accounts", link: ("Accounts", .accounts)) {
      if derived.included.isEmpty { Note(text: "No accounts yet.") }
      ForEach(Self.kinds, id: \.0) { kind, label in
        let list = derived.included.filter { $0.kind == kind }
        if !list.isEmpty {
          Stat(label: "\(label) · \(list.count)", value: money.cash(list.reduce(0) { $0 + ($1.balance?.double ?? 0) }))
        }
      }
    }
  }
}

struct InvestmentsCard: View {
  @Environment(\.money) private var money
  let derived: Derived

  var body: some View {
    let top = derived.positions.filter { ($0.value ?? 0) > 0 }.prefix(3)
    HomeCard(title: "Investments", link: ("Investments", .investments)) {
      if derived.investments.isEmpty {
        Note(text: "No investment accounts yet.")
      } else {
        SentenceView(
          sentence: Summary(format: money).portfolioSentence(
            change: derived.portfolioEnd.flatMap { MoneyFormat.pct($0, derived.portfolioStart) },
            period: derived.activePeriod, span: derived.span),
          size: 26)
        Figures(
          items: [("Total", money.cash(derived.portfolio))]
            + top.map { ($0.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? $0.name, money.cash($0.value)) })
      }
    }
  }
}

/// Biggest first, on Home and in the reports' breakdown.
let categoryColors: [ThemeColor] = [.cat1, .cat2, .cat3, .cat4, .cat5, .cat6, .cat7, .cat8]

struct CategoriesCard: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  let report: CashFlowReport?

  var body: some View {
    let spending = Array((report?.breakdown.expenses ?? []).prefix(5))
    let top = spending.map(\.amount.double).max() ?? 0
    HomeCard(
      title: "Where it went this month", link: ("Spending", .reports),
      follow: { model.openReport(.spending, date: .thisMonth) }
    ) {
      if report == nil {
        Note(text: "Loading…")
      } else if spending.isEmpty {
        Note(text: "No spending recorded this month yet.")
      }
      ForEach(Array(spending.enumerated()), id: \.element.category.id) { index, slice in
        let color = categoryColors[index % categoryColors.count]
        Button {
          // Over this year with this month chosen, so the other months stay in view.
          model.openReport(.spending, date: .default)
          model.historyTarget = HistoryTarget(
            categoryID: slice.category.id, type: .expense, period: String(CalendarMath.todayIso().prefix(8)) + "01")
        } label: {
        HStack(spacing: 12) {
          EmojiCircle(emoji: slice.category.emoji ?? "•", tint: color)
          VStack(alignment: .leading, spacing: 6) {
            Text(slice.category.name).lineLimit(1)
            ProgressView(value: top > 0 ? max(0, min(1, slice.amount.double / top)) : 0)
              .tint(.zen(color))
              .accessibilityHidden(true)
          }
          VStack(alignment: .trailing, spacing: 2) {
            Text(money.cash(slice.amount.double)).wholeAmount()
            Text("\(slice.share.formatted())%").font(.caption2).foregroundStyle(.mutedText)
          }
        }
        .font(.subheadline)
        .foregroundStyle(.textColor)
        .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("category \(slice.category.name)")
      }
    }
  }
}

struct RecentCard: View {
  @Environment(\.money) private var money
  let transactions: [MoneyrillKit.Transaction]?
  let open: (MoneyrillKit.Transaction) -> Void

  var body: some View {
    HomeCard(title: "Recent transactions", link: ("Transactions", .transactions)) {
      if let transactions {
        if transactions.isEmpty { Note(text: "No transactions yet.") }
        ForEach(transactions) { transaction in
          Button {
            open(transaction)
          } label: {
            row(transaction)
          }
        }
      } else {
        Note(text: "Loading…")
      }
    }
  }

  private func row(_ t: MoneyrillKit.Transaction) -> some View {
    HStack(spacing: 12) {
      EmojiCircle(emoji: t.category?.emoji ?? "•", tint: .muted)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(Transactions.merchantOf(t)).lineLimit(1)
          if t.pending { Badge(text: "Pending", kind: .warning) }
        }
        Text(MoneyFormat.dateLabel(t.date.iso) + (t.category.map { " · \($0.name)" } ?? ""))
          .font(.caption).foregroundStyle(.mutedText).lineLimit(1)
      }
      Spacer(minLength: 8)
      // The provider's sign: money out is positive, so money in is shown with a plus.
      let value = t.amount.double
      Text(value < 0 ? "+\(money.cash(-value))" : money.cash(value))
        .wholeAmount()
        .foregroundStyle(value < 0 ? Color.positive : Color.textColor)
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .accessibilityElement(children: .combine)
  }
}

struct SpendingCard: View {
  private static let now: [CompareMode: String] = [
    .week: "this week", .month: "this month", .monthYear: "this month", .average: "this month", .year: "this year",
  ]
  private static let other: [CompareMode: String] = [
    .week: "last week", .month: "last month", .monthYear: "the same month last year", .average: "the average month",
    .year: "last year",
  ]

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  let comparison: Comparison?

  var body: some View {
    @Bindable var model = model
    let mode = model.homeLayout.compare
    HomeCard(
      title: "Spending", link: ("Spending", .reports), follow: { model.openReport(.spending, date: .thisMonth) }
    ) {
      Picker("Compare spending", selection: $model.homeLayout.compare) {
        ForEach(CompareMode.allCases, id: \.self) { Text($0.label).tag($0) }
      }
      .pickerStyle(.menu)
      .labelsHidden()
      if let comparison {
        AmountText(value: comparison.current.double, size: 40)
        Note(text: "spent \(Self.now[mode] ?? "")" + difference(comparison, mode))
        if comparison.any {
          chart(comparison)
          HStack(spacing: 16) {
            legend(comparison.previousLabel, .zen(.chartTick))
            legend(comparison.currentLabel, .positive)
          }
          .frame(maxWidth: .infinity)
        } else {
          Note(text: "No spending recorded in this comparison yet.")
        }
      } else {
        Note(text: "Loading…")
      }
    }
  }

  private func difference(_ comparison: Comparison, _ mode: CompareMode) -> String {
    let diff = comparison.current.double - comparison.previousSoFar.double
    guard comparison.any, !money.isPrivate, diff != 0 else { return "" }
    return " · \(money.cash(abs(diff))) \(diff > 0 ? "more" : "less") than \(Self.other[mode] ?? "") by now"
  }

  private func legend(_ text: String, _ color: Color) -> some View {
    HStack(spacing: 6) {
      Capsule().fill(color).frame(width: 14, height: 2)
      Text(text).font(.caption).foregroundStyle(.mutedText)
    }
  }

  private func chart(_ comparison: Comparison) -> some View {
    Chart {
      ForEach(Array(comparison.rows.enumerated()), id: \.offset) { index, row in
        if let value = row.previous {
          LineMark(x: .value("Day", index), y: .value("Spent", value.double), series: .value("Period", "previous"))
            .foregroundStyle(Color.zen(.chartTick))
        }
        if let value = row.current {
          AreaMark(x: .value("Day", index), y: .value("Spent", value.double), stacking: .unstacked)
            .foregroundStyle(Color.zen(.chartFill))
          LineMark(x: .value("Day", index), y: .value("Spent", value.double), series: .value("Period", "current"))
            .foregroundStyle(Color.zen(.chartLine))
        }
      }
    }
    .chartXScale(domain: 0...max(1, comparison.rows.count - 1))
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { value in
        AxisValueLabel {
          if let index = value.as(Int.self), comparison.rows.indices.contains(index) {
            Text(comparison.rows[index].label)
          }
        }
        .foregroundStyle(Color.zen(.chartTick))
      }
    }
    .chartYAxis {
      AxisMarks(values: .automatic(desiredCount: 3)) { value in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 5])).foregroundStyle(Color.zen(.chartGrid))
        AxisValueLabel {
          if !money.isPrivate, let amount = value.as(Double.self) { Text(money.axis(amount)) }
        }
        .foregroundStyle(Color.zen(.chartTick))
      }
    }
    .frame(height: 170)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .accessibilityElement()
    .accessibilityLabel("Spending chart, \(comparison.currentLabel) against \(comparison.previousLabel)")
  }
}
