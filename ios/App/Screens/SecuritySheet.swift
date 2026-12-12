import Charts
import MoneyrillKit
import SwiftUI

/// One security: its price over the range, and which accounts hold it.
struct SecuritySheet: View {
  private static let ranges = ["1M", "3M", "6M", "YTD", "1Y", "ALL"]

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      if let detail = model.derived?.securityDetail {
        content(detail)
      } else {
        EmptyNote(text: "This security is no longer held.")
      }
    }
    .tint(.sage)
  }

  private func content(_ detail: SecurityDetail) -> some View {
    @Bindable var model = model
    let period = model.input.investmentPeriod
    let points = detail.points.compactMap { point in
      point.change.map { (date: dateOf(point.date), change: $0) }
    }
    return List {
      Section {
        VStack(alignment: .leading, spacing: 6) {
          CardTitle(detail.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "Security")
          Text(money.price(detail.price)).font(.bigNumber)
          if let change = detail.change {
            Label(
              "\(money.price(abs(detail.amount ?? 0))) (\(String(format: "%.1f", abs(change)))%)",
              systemImage: change < 0 ? "arrow.down.right" : "arrow.up.right"
            )
            .font(.caption)
            .foregroundStyle(change < 0 ? Color.negative : Color.positive)
          }
          Text(period == "ALL" ? "All time" : period == "YTD" ? "Year to date" : "Past \(period)")
            .font(.caption).foregroundStyle(.mutedText)
        }
        RangePicker(label: "Chart range", options: Self.ranges, selection: $model.input.investmentPeriod)
        if points.count > 1 {
          Chart(points, id: \.date) {
            LineMark(x: .value("Date", $0.date), y: .value("Price change", $0.change))
              .interpolationMethod(.monotone)
              .foregroundStyle(Color.sage)
          }
          .frame(height: 200)
          .accessibilityLabel("Price change over the range")
        } else {
          Text("Price history needs at least two saved snapshots in this period.")
            .font(.caption).foregroundStyle(.mutedText)
        }
      }
      Section("Summary") {
        LabeledContent("Quantity", value: money.shares(detail.quantity))
        LabeledContent("Value", value: money.cash(detail.value))
      }
      Section("Accounts") {
        ForEach(detail.accounts) { holding in
          LabeledContent {
            Text(money.cash(holding.value))
          } label: {
            Text(holding.accountName ?? "")
            Text("\(money.shares(holding.quantity)) shares")
          }
        }
      }
    }
    .navigationTitle(detail.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
  }
}
