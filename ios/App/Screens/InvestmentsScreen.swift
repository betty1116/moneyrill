import MoneyrillKit
import SwiftUI

struct InvestmentsScreen: View {
  private static let groupings = [("asset", "Asset class"), ("account", "Account"), ("security", "Security")]
  private static let sorts = [
    ("symbol", "Security"), ("quantity", "Shares"), ("price", "Price"), ("value", "Value"), ("change", "Change"),
  ]
  private static let palette: [ThemeColor] = [.cat1, .cat2, .cat3, .cat4, .cat5, .cat6, .cat7, .cat8]

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Group {
      if let derived = model.derived {
        list(derived)
      } else if model.loading {
        LoadingView()
      } else {
        ScrollView {
          ErrorBanner(message: model.error ?? "Nothing could be loaded.") { Task { await model.load() } }.padding(16)
        }
      }
    }
    .background(.page)
    .navigationTitle("Investments")
    .toolbar { ToolbarItem(placement: .principal) { Text("") } }
    .sheet(
      isPresented: Binding(
        get: { model.input.openSecurity != nil }, set: { if !$0 { model.input.openSecurity = nil } })
    ) { SecuritySheet() }
  }

  private func list(_ derived: Derived) -> some View {
    List {
      Section {
        PageHeading(title: "Investments", sentence: sentence(derived))
      }
      .listSectionSpacing(16)
      if let error = model.error {
        ErrorBanner(message: error) { Task { await model.load() } }
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets())
      }
      if derived.investments.isEmpty {
        EmptyNote(text: "Add an investment account or choose a different dataset.")
      } else {
        Section { value(derived) }.listRowBackground(Color.surface)
        allocation(derived)
        holdings(derived)
      }
    }
    .pageList()
    .refreshable { await model.load() }
  }

  private func sentence(_ derived: Derived) -> Sentence {
    let change: Double? =
      if let returns = derived.returns {
        returns.ret.map { $0 * 100 }
      } else {
        MoneyFormat.pct(derived.portfolio, derived.portfolioStart)
      }
    return Summary(format: money).investmentsSentence(
      hasAccounts: !derived.investmentAccounts.isEmpty, value: derived.portfolio, change: change,
      kind: derived.returns == nil ? .value : .return, period: derived.activePeriod)
  }

  @ViewBuilder private func value(_ derived: Derived) -> some View {
    @Bindable var model = model
    let returns = derived.returns
    let ret: Double? =
      if let returns {
        returns.ret.map { $0 * 100 }
      } else {
        MoneyFormat.pct(derived.portfolio, derived.portfolioStart)
      }
    let gain = returns?.gain ?? MoneyFormat.delta(derived.portfolio, derived.portfolioStart)
    let points =
      returns.map { Performance.valueSeries($0).map { SeriesPoint(date: $0.date, value: $0.value, missing: 0) } }
      ?? derived.investmentHistory
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        CardTitle("Portfolio value")
        Spacer()
        picker(derived)
      }
      AmountText(value: derived.portfolio).accessibilityIdentifier("portfolio")
      let stats = Group {
        stat(
          InvestmentText.returnLabel(period: derived.activePeriod, hasReturn: returns != nil),
          InvestmentText.signedPercent(ret), tone: ret)
        stat("Gain", InvestmentText.signedCash(gain, format: money), tone: money.isPrivate ? nil : gain)
        if let returns { stat("Contributed", money.cash(returns.flow), tone: nil) }
      }
      // Six and seven figures do not fit three across at full size.
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 20) { stats }
        HStack(alignment: .top, spacing: 14) { stats }.font(.subheadline)
        VStack(alignment: .leading, spacing: 8) { stats }
      }
      .font(.body)
      RangePicker(selection: $model.input.investmentPeriod)
      if derived.investmentHistory.count > 1 {
        if let returns {
          Text(InvestmentText.countedFrom(returns, format: money))
            .font(.caption).foregroundStyle(.mutedText)
            .accessibilityIdentifier("countedFrom")
        }
        LineAreaChart(points: points)
      } else {
        EmptyNote(text: "A period comparison needs at least two dated snapshots.", title: "Waiting for history")
      }
    }
    .padding(.vertical, 6)
  }

  private func stat(_ label: String, _ value: String, tone: Double?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(.mutedText)
      Text(value)
        .fontWeight(.medium).wholeAmount()
        .foregroundStyle(tone.map { $0 < 0 ? Color.negative : Color.positive } ?? Color.textColor)
    }
    .accessibilityElement(children: .combine)
  }

  private func picker(_ derived: Derived) -> some View {
    let count = derived.selected.count
    return Menu {
      ForEach(derived.investments) { account in
        Toggle(
          account.name + (account.mask.map { " …\($0)" } ?? ""),
          isOn: Binding(
            get: { derived.selected.contains(account.id) },
            set: { on in
              model.input.selected =
                on ? derived.selected + [account.id] : derived.selected.filter { $0 != account.id }
            }))
      }
      if count > 0 { Button("Clear", systemImage: "xmark") { model.input.selected = [] } }
    } label: {
      Label(
        count > 0 ? "\(count) account\(count == 1 ? "" : "s")" : "All accounts",
        systemImage: "slider.horizontal.3")
        .font(.caption)
    }
    .buttonStyle(.bordered)
    .menuActionDismissBehavior(.disabled)
    .accessibilityIdentifier("accountPicker")
  }

  @ViewBuilder private func allocation(_ derived: Derived) -> some View {
    @Bindable var model = model
    let positive = derived.positiveAllocation
    let top = positive.max { $0.value < $1.value }
    Section("Allocation") {
      Picker("Allocation grouping", selection: $model.input.allocation) {
        ForEach(Self.groupings, id: \.0) { Text($0.1).tag($0.0) }
      }
      .pickerStyle(.segmented)
      SentenceView(
        sentence: Summary(format: money).allocationSentence(
          top.flatMap {
            derived.allocationTotal > 0 ? ($0.name, $0.value / derived.allocationTotal * 100) : nil
          }),
        size: 22)
      if derived.negativeAllocation {
        Text("A bar cannot represent negative positions. Review the weights below.")
          .font(.caption).foregroundStyle(.mutedText)
      } else {
        GeometryReader { space in
          let width = space.size.width - CGFloat(max(positive.count - 1, 0)) * 3
          let sum = positive.reduce(0) { $0 + $1.value }
          HStack(spacing: 3) {
            ForEach(Array(positive.enumerated()), id: \.element.name) { index, part in
              Color.zen(Self.palette[index % Self.palette.count])
                .frame(width: max(4, width * (sum > 0 ? part.value / sum : 0)))
            }
          }
          .clipShape(Capsule())
        }
        .frame(height: 14)
        .accessibilityHidden(true)
      }
      ForEach(Array(derived.allocations.enumerated()), id: \.element.name) { index, part in
        HStack(spacing: 10) {
          Circle().fill(Color.zen(Self.palette[index % Self.palette.count])).frame(width: 10, height: 10)
          Text(part.name).lineLimit(2)
          Spacer()
          Text(MoneyFormat.share(part.value, derived.allocationTotal)).foregroundStyle(.mutedText)
          Text(money.cash(part.value)).wholeAmount()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
      }
    }
    .listRowBackground(Color.surface)
  }

  private func holdings(_ derived: Derived) -> some View {
    let sort = model.input.holdingSort
    let positions = derived.positions
    let portfolio = derived.portfolio
    return Section {
      ForEach(positions, id: \.securityID) { holding in
        Button {
          if holding.assetClass != Holdings.unreported { model.input.openSecurity = holding.securityKey }
        } label: {
          row(holding, of: portfolio)
        }
        .accessibilityIdentifier("holding")
      }
    } header: {
      HStack {
        Text("Holdings")
        Spacer()
        Menu {
          ForEach(Self.sorts, id: \.0) { key, label in
            Button {
              model.input.holdingSort = Holdings.nextSort(sort, key)
            } label: {
              if sort.key == key {
                Label(label, systemImage: sort.dir == .asc ? "arrow.up" : "arrow.down")
              } else {
                Text(label)
              }
            }
          }
        } label: {
          Label(Self.sorts.first { $0.0 == sort.key }?.1 ?? "Sort", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort by")
        .accessibilityValue(Self.sorts.first { $0.0 == sort.key }?.1 ?? "")
        ShareLink(
          item: CSVFile(name: "holdings.csv") { InvestmentText.holdingsCSV(positions, portfolio: portfolio) },
          preview: SharePreview("Holdings")
        ) {
          Label("Export CSV", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
        }
      }
      .textCase(nil)
    }
    .listRowBackground(Color.surface)
  }

  /// The share count is on the security's own page; the bar is this holding's part of the portfolio.
  private func row(_ holding: HoldingRow, of portfolio: Double?) -> some View {
    let symbol = holding.symbol.flatMap { $0.isEmpty ? nil : $0 }
    let share = MoneyFormat.share(holding.value ?? 0, portfolio ?? 0)
    return SideBySide {
      VStack(alignment: .leading, spacing: 7) {
        Text("\(Text(symbol ?? holding.name).fontWeight(.semibold)) \(Text(symbol == nil ? "" : holding.name).font(.footnote).foregroundStyle(.mutedText))")
          .lineLimit(1)
        if let account = holding.accountName {
          Text(account).font(.caption2).foregroundStyle(.mutedText)
        }
        Meter(fraction: (portfolio ?? 0) > 0 ? (holding.value ?? 0) / portfolio! : 0)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
        Text(money.cash(holding.value)).fontWeight(.medium).wholeAmount()
        // Cash has no price to change.
        if let change = holding.change, change != 0 {
          Text(MoneyFormat.percent(change))
            .font(.caption)
            .foregroundStyle(change < 0 ? Color.negative : Color.positive)
        } else {
          Text("\(share) of total").font(.caption).foregroundStyle(.mutedText)
        }
      }
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}
