import Charts
import MoneyrillKit
import SwiftUI

/// The balance line with its fill. A day with no value is passed over: the line runs on to the next recorded one, and
/// dragging only ever reads recorded days. (The web leaves a gap; the owner prefers an unbroken line here.)
struct LineAreaChart: View {
  @Environment(\.money) private var money
  let points: [SeriesPoint]
  /// Just the line and its fill.
  var bare = false
  /// Home's hero: the line fills the height and dotted lines carry amounts, above the card that overlaps the bottom.
  var hero = false
  /// The values are percentages, so they stay visible in Private mode.
  var percent = false
  var height: CGFloat = 180
  @State private var selected: Date?

  private struct Mark: Identifiable {
    let id: String
    let date: Date
    let value: Double
  }

  private static func date(_ iso: String) -> Date {
    (try? Date(iso + "T12:00:00Z", strategy: .iso8601)) ?? .distantPast
  }

  private var marks: [Mark] {
    points.compactMap { point in
      point.value.map { Mark(id: point.date, date: Self.date(point.date), value: $0) }
    }
  }

  var body: some View {
    let marks = marks
    let low = marks.map(\.value).min() ?? 0
    let high = marks.map(\.value).max() ?? 1
    let padding = max((high - low) * 0.12, abs(high) * (hero ? 0.001 : 0.01), 1)
    let floor = low - (bare || hero ? max((high - low) * 0.45, padding) : padding)
    let chosen = selected.flatMap { day in
      marks.min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) }
    }
    Chart {
      ForEach(marks) { mark in fill(mark, base: floor) }
      ForEach(marks) { mark in line(mark) }
      if let chosen { pointer(chosen) }
    }
    .chartYScale(domain: floor...(high + padding))
    .chartXAxis { if !bare && !hero { dateAxis } }
    .chartYAxis {
      if hero {
        heroAxis(ChartScale.marks(from: low - padding, to: high + padding))
      } else if !bare {
        amountAxis
      }
    }
    .chartXSelection(value: $selected)
    .sensoryFeedback(.selection, trigger: chosen?.id)
    .frame(height: height)
    // Axis labels share a fixed height; larger text would run into itself. VoiceOver reads the summary instead.
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .accessibilityElement()
    .accessibilityLabel(summary(marks))
  }

  private func fill(_ mark: Mark, base: Double) -> some ChartContent {
    let gradient = LinearGradient(
      colors: [Color.zen(.chartFill), Color.zen(.chartFill).opacity(0)], startPoint: .top, endPoint: .bottom)
    return AreaMark(x: .value("Date", mark.date), yStart: .value("Base", base), yEnd: .value("Balance", mark.value))
      .interpolationMethod(.monotone)
      .foregroundStyle(gradient)
  }

  private func line(_ mark: Mark) -> some ChartContent {
    LineMark(x: .value("Date", mark.date), y: .value("Balance", mark.value))
      .interpolationMethod(.monotone)
      .foregroundStyle(Color.zen(.chartLine))
      .lineStyle(StrokeStyle(lineWidth: bare || hero ? 2.5 : 2, lineCap: .round, lineJoin: .round))
  }

  @ChartContentBuilder
  private func pointer(_ chosen: Mark) -> some ChartContent {
    let fit = AnnotationOverflowResolution(x: .fit(to: .chart), y: .fit(to: .chart))
    RuleMark(x: .value("Date", chosen.date)).foregroundStyle(Color.zen(.chartAxis))
    PointMark(x: .value("Date", chosen.date), y: .value("Balance", chosen.value))
      .foregroundStyle(Color.zen(.chartDot))
      .annotation(position: .top, overflowResolution: fit) { tip(chosen) }
  }

  private func tip(_ chosen: Mark) -> some View {
    VStack(spacing: 2) {
      Text(MoneyFormat.dateLabelYear(chosen.id)).foregroundStyle(.mutedText)
      Text(written(chosen.value)).monospacedDigit().foregroundStyle(.textColor)
    }
    .font(.caption)
    .padding(8)
    .background(Color.zen(.tipBg), in: RoundedRectangle(cornerRadius: 10))
  }

  private func written(_ value: Double) -> String { percent ? percentText(value) : money.cash(value) }

  private var dateAxis: some AxisContent {
    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
      AxisValueLabel(format: Date.FormatStyle.dateTime.month(.abbreviated).day())
        .foregroundStyle(Color.zen(.chartTick))
    }
  }

  private var amountAxis: some AxisContent {
    AxisMarks(values: .automatic(desiredCount: 4)) { value in
      AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 5])).foregroundStyle(Color.zen(.chartGrid))
      AxisValueLabel {
        if percent, let share = value.as(Double.self) {
          Text("\(share.formatted(.number.precision(.fractionLength(0...1))))%")
        } else if !money.isPrivate, let amount = value.as(Double.self) {
          Text(money.axis(amount))
        }
      }
      .foregroundStyle(Color.zen(.chartTick))
    }
  }

  /// On the page's own colour the usual grid is too faint to follow.
  private func heroAxis(_ marks: [Double]) -> some AxisContent {
    AxisMarks(position: .trailing, values: marks) { value in
      AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 5]))
        .foregroundStyle(Color.zen(.chartTick).opacity(0.45))
      AxisValueLabel {
        if !money.isPrivate, let amount = value.as(Double.self) { Text(money.axis(amount)) }
      }
      .foregroundStyle(Color.zen(.chartTick))
    }
  }

  private func summary(_ marks: [Mark]) -> String {
    guard let first = marks.first, let last = marks.last else { return "No history to chart" }
    let ends = money.isPrivate && !percent ? "" : ", from \(written(first.value)) to \(written(last.value))"
    return "Chart from \(MoneyFormat.dateLabelYear(first.id)) to \(MoneyFormat.dateLabelYear(last.id))\(ends)"
  }
}
