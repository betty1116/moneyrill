import Foundation

/// Round amounts for a chart's dotted lines.
public enum ChartScale {
  /// Two to six marks between two values. They are never closer together than the labels can tell apart
  /// ("$10.001M" is the finest a label gets), and the lowest keeps clear of the bottom.
  public static func marks(from low: Double, to high: Double) -> [Double] {
    guard low.isFinite, high.isFinite, high > low else { return [] }
    let span = high - low
    let largest = max(abs(low), abs(high))
    let finest = largest >= 1_000 ? pow(1_000, floor(log10(largest) / 3)) / 1_000 : 0.01
    let raw = max(span / 6, finest)
    let unit = pow(10, floor(log10(raw)))
    let step = ([1, 2, 2.5, 5, 10].first { $0 * unit >= raw * 0.999 } ?? 10) * unit
    let first = ((low + span * 0.04) / step).rounded(.up)
    let last = (high / step).rounded(.down)
    return first > last ? [] : stride(from: first, through: last, by: 1).map { $0 * step }
  }
}
