import MoneyrillKit
import SwiftUI

/// One security: its price over the range, and which accounts hold it.
struct SecuritySheet: View {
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
    #if os(macOS)
      // A Mac sheet takes the size of its content, and a List has none: give it the web drawer's room.
      .frame(minWidth: 560, idealWidth: 600, minHeight: 640, idealHeight: 760)
    #endif
  }

  private func content(_ detail: SecurityDetail) -> some View {
    @Bindable var model = model
    let period = model.input.investmentPeriod
    let points = detail.points.compactMap { point in
      point.change.map { SeriesPoint(date: point.date, value: $0, missing: 0) }
    }
    return List {
      Section {
        VStack(alignment: .leading, spacing: 6) {
          CardTitle(detail.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "Security")
          Text(money.price(detail.price)).font(.bigNumber)
          if let change = detail.change {
            HStack(spacing: 3) {
              Image(systemName: change < 0 ? "arrow.down.right" : "arrow.up.right")
              // A price per share says nothing about what is held, so it stays in Private mode.
              Text(changeText((change < 0 ? "−" : "+") + money.price(abs(detail.amount ?? 0)), change, isPrivate: false))
            }
            .font(.caption)
            .foregroundStyle(change < 0 ? Color.negative : Color.positive)
          }
          Text(period == "ALL" ? "All time" : period == "YTD" ? "Year to date" : "Past \(period)")
            .font(.caption).foregroundStyle(.mutedText)
        }
        if points.count > 1 {
          LineAreaChart(points: points, percent: true).listRowSeparator(.hidden)
        } else {
          Text("Price history needs at least two saved snapshots in this period.")
            .font(.caption).foregroundStyle(.mutedText)
        }
        RangePicker(selection: $model.input.investmentPeriod).listRowSeparator(.hidden)
      }
      Section("Summary") {
        LabeledContent("Quantity", value: money.shares(detail.quantity))
        LabeledContent("Value", value: money.cash(detail.value))
      }
      Section("Accounts") {
        ForEach(detail.accounts) { holding in
          LabeledContent {
            Text(money.cash(holding.value)).wholeAmount()
          } label: {
            Text(holding.accountName ?? "")
            Text("\(money.shares(holding.quantity)) shares")
          }
        }
      }
    }
    .sheetPage()
    .navigationTitle(detail.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
  }
}
