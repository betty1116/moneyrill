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
    // The hero keeps its line above the card that overlaps the bottom of the chart.
    let floor = low - (bare ? max((high - low) * 0.45, padding) : padding)
    let chosen = selected.flatMap { day in
      marks.min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) }
    }
    Chart {
      // One fill under everything, so a day without a balance does not punch a hole in the chart.
      ForEach(marks) { mark in fill(mark, base: floor) }
      ForEach(bridges(marks)) { mark in bridge(mark) }
      ForEach(marks) { mark in line(mark) }
      if let chosen { pointer(chosen) }
    }
    .chartYScale(domain: floor...(high + padding))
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

  private func fill(_ mark: Mark, base: Double) -> some ChartContent {
    let gradient = LinearGradient(
      colors: [Color.zen(.chartFill), Color.zen(.chartFill).opacity(0)], startPoint: .top, endPoint: .bottom)
    return AreaMark(x: .value("Date", mark.date), yStart: .value("Base", base), yEnd: .value("Balance", mark.value))
      .interpolationMethod(.monotone)
      .foregroundStyle(gradient)
  }

  private func line(_ mark: Mark) -> some ChartContent {
    LineMark(
      x: .value("Date", mark.date), y: .value("Balance", mark.value), series: .value("Run", "run \(mark.segment)")
    )
    .interpolationMethod(.monotone)
    .foregroundStyle(Color.zen(.chartLine))
    .lineStyle(StrokeStyle(lineWidth: bare ? 2.5 : 2, lineCap: .round, lineJoin: .round))
  }

  /// The two ends of each gap, joined by a dashed line: no balance was recorded there. `segment` numbers the gap.
  private func bridges(_ marks: [Mark]) -> [Mark] {
    zip(marks, marks.dropFirst()).filter { $0.segment != $1.segment }.enumerated().flatMap { gap, ends in
      [ends.0, ends.1].enumerated().map { end, mark in
        Mark(id: "gap \(gap).\(end)", date: mark.date, value: mark.value, segment: gap)
      }
    }
  }

  private func bridge(_ mark: Mark) -> some ChartContent {
    LineMark(x: .value("Date", mark.date), y: .value("Balance", mark.value), series: .value("Run", "gap \(mark.segment)"))
      .foregroundStyle(Color.zen(.chartLine).opacity(0.5))
      .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 5]))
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
