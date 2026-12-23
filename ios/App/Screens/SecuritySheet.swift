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

#if os(macOS)
  /// The web's security drawer on the Mac: the symbol, name, price and its change, the ranges, the chart, then the
  /// summary and the accounts that hold it.
  struct SecurityPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.money) private var money

    var body: some View {
      if let detail = model.derived?.securityDetail {
        content(detail)
      } else {
        EmptyNote(text: "This security is no longer held.").padding(28)
      }
    }

    private func content(_ detail: SecurityDetail) -> some View {
      @Bindable var model = model
      let period = model.input.investmentPeriod
      let points = detail.points.compactMap { point in
        point.change.map { SeriesPoint(date: point.date, value: $0, missing: 0) }
      }
      return ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          Text((detail.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "Security").uppercased())
            .font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(.mutedText)
          Text(detail.name).font(.serif(26))
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(money.price(detail.price)).font(.system(size: 26, weight: .semibold)).monospacedDigit()
            if let change = detail.change {
              HStack(spacing: 3) {
                Image(systemName: change < 0 ? "arrow.down.right" : "arrow.up.right")
                Text(changeText((change < 0 ? "−" : "+") + money.price(abs(detail.amount ?? 0)), change, isPrivate: false))
              }
              .font(.caption)
              .foregroundStyle(change < 0 ? Color.negative : Color.positive)
            }
            Text(period == "ALL" ? "All time" : period == "YTD" ? "Year to date" : "Past \(period)")
              .font(.caption).foregroundStyle(.mutedText)
          }
          RangePicker(selection: $model.input.investmentPeriod, choices: Periods.all).fixedSize()
          if points.count > 1 {
            LineAreaChart(points: points, percent: true, height: 200)
          } else {
            Text("Price history needs at least two saved snapshots in this period.")
              .font(.caption).foregroundStyle(.mutedText)
          }
          Text("Summary").font(.headline).padding(.top, 14)
          VStack(spacing: 0) {
            LabeledContent("Quantity", value: money.shares(detail.quantity))
            LabeledContent("Value", value: money.cash(detail.value))
          }
          .labeledContentStyle(SettingsRow())
          Text("Accounts").font(.headline).padding(.top, 14)
          VStack(spacing: 0) {
            ForEach(detail.accounts) { holding in
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  Text(holding.accountName ?? "").font(.subheadline.weight(.medium))
                  Text("\(money.shares(holding.quantity)) shares").font(.caption).foregroundStyle(.mutedText)
                }
                Spacer()
                Text(money.cash(holding.value)).font(.subheadline.weight(.medium)).wholeAmount()
              }
              .padding(.vertical, 12)
              .overlay(alignment: .top) { Rectangle().fill(.hairline).frame(height: 1) }
            }
          }
        }
        .padding(.horizontal, 28).padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
#endif
