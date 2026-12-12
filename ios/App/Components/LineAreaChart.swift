import Charts
import MoneyrillKit
import SwiftUI

/// The balance line with its fill. A day with no value is a gap, not a drop. Drag to read a day.
struct LineAreaChart: View {
  @Environment(\.money) private var money
  let points: [SeriesPoint]
  /// Home's hero: just the line and its fill, edge to edge.
  var bare = false
  var height: CGFloat = 180
  @State private var selected: Date?

  private struct Mark: Identifiable {
    let id: String
    let date: Date
    let value: Double
    let segment: Int
  }

  private static func date(_ iso: String) -> Date {
    (try? Date(iso + "T12:00:00Z", strategy: .iso8601)) ?? .distantPast
  }

  private var marks: [Mark] {
    var segment = 0
    return points.compactMap { point in
      guard let value = point.value else {
        segment += 1
        return nil
      }
      return Mark(id: point.date, date: Self.date(point.date), value: value, segment: segment)
    }
  }

  var body: some View {
    let marks = marks
    let low = marks.map(\.value).min() ?? 0
    let high = marks.map(\.value).max() ?? 1
    let padding = max((high - low) * 0.12, abs(high) * 0.01, 1)
    let chosen = selected.flatMap { day in
      marks.min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) }
    }
    Chart {
      ForEach(marks) { mark in series(mark, base: low - padding) }
      if let chosen { pointer(chosen) }
    }
    .chartYScale(domain: (low - padding)...(high + padding))
    .chartXAxis { if !bare { dateAxis } }
    .chartYAxis { if !bare { amountAxis } }
    .chartXSelection(value: $selected)
    .sensoryFeedback(.selection, trigger: chosen?.id)
    .frame(height: height)
    // Axis labels share a fixed height; larger text would run into itself. VoiceOver reads the summary instead.
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .accessibilityElement()
    .accessibilityLabel(summary(marks))
  }

  @ChartContentBuilder
  private func series(_ mark: Mark, base: Double) -> some ChartContent {
    let fill = LinearGradient(
      colors: [Color.zen(.chartFill), Color.zen(.chartFill).opacity(0)], startPoint: .top, endPoint: .bottom)
    let stroke = StrokeStyle(lineWidth: bare ? 2.5 : 2, lineCap: .round, lineJoin: .round)
    AreaMark(
      x: .value("Date", mark.date), yStart: .value("Base", base), yEnd: .value("Balance", mark.value),
      series: .value("Run", mark.segment)
    )
    .interpolationMethod(.monotone)
    .foregroundStyle(fill)
    LineMark(x: .value("Date", mark.date), y: .value("Balance", mark.value), series: .value("Run", mark.segment))
      .interpolationMethod(.monotone)
      .foregroundStyle(Color.zen(.chartLine))
      .lineStyle(stroke)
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
      Text(money.cash(chosen.value)).monospacedDigit().foregroundStyle(.textColor)
    }
    .font(.caption)
    .padding(8)
    .background(Color.zen(.tipBg), in: RoundedRectangle(cornerRadius: 10))
  }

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
        if !money.isPrivate, let amount = value.as(Double.self) { Text(money.cash(amount, compact: true)) }
      }
      .foregroundStyle(Color.zen(.chartTick))
    }
  }

  private func summary(_ marks: [Mark]) -> String {
    guard let first = marks.first, let last = marks.last else { return "No history to chart" }
    let ends = money.isPrivate ? "" : ", from \(money.cash(first.value)) to \(money.cash(last.value))"
    return "Chart from \(MoneyFormat.dateLabelYear(first.id)) to \(MoneyFormat.dateLabelYear(last.id))\(ends)"
  }
}
