import MoneyrillKit
import SwiftUI

struct InvestmentsScreen: View {
  private static let sorts = [
    ("symbol", "Security"), ("quantity", "Shares"), ("price", "Price"), ("value", "Value"), ("change", "Change"),
  ]

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .caption) private var shareWidth = 42.0
  @ScaledMetric(relativeTo: .caption) private var changeWidth = 64.0
  @State private var windowWidth: CGFloat = 0
  private var size: PageSize { PageSize(width: windowWidth) }

  var body: some View {
    Group {
      if let derived = model.derived {
        if size == .compact || derived.investments.isEmpty { list(derived) } else { wide(derived) }
      } else if model.loading {
        LoadingView()
      } else {
        ScrollView {
          ErrorBanner(message: model.error ?? "Nothing could be loaded.") { Task { await model.load() } }.padding(16)
        }
      }
    }
    .background(.page)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    #if os(iOS)
      .navigationTitle("Investments")
      .toolbar {
        ToolbarItem(placement: .principal) { Text("") }
        if let derived = model.derived, !derived.investments.isEmpty {
          ToolbarItem(placement: .topBarTrailing) { picker(derived) }
        }
      }
    #endif
    #if os(iOS)
      // On the Mac the window opens it in a drawer (NativeRoot).
      .sheet(isPresented: securityOpen) { SecuritySheet() }
    #endif
  }

  private var securityOpen: Binding<Bool> {
    Binding(get: { model.input.openSecurity != nil }, set: { if !$0 { model.input.openSecurity = nil } })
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
        holdings(derived)
      }
    }
    .pageList()
    .refreshable { await model.load() }
  }

  /// The web's wide page: the value card across the top, then the allocation beside the holdings.
  private func wide(_ derived: Derived) -> some View {
    let positions = derived.positions
    return ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        #if os(macOS)
          PageHeading(title: "Investments", sentence: sentence(derived))
          ZenCard { wideValue(derived) }
          if let error = model.error { ErrorBanner(message: error) { Task { await model.load() } } }
          DenseGrid(size: size, spacing: 20) {
            ZenCard(spacing: 14) { allocation(derived) }.gridSpan(medium: 1, wide: 5)
            ZenCard(spacing: 0) { holdingsTable(derived) }.gridSpan(medium: 1, wide: 7)
          }
        #else
        PageHeading(title: "Investments", sentence: sentence(derived)) { picker(derived) }
        ZenCard { value(derived) }
        if let error = model.error { ErrorBanner(message: error) { Task { await model.load() } } }
        DenseGrid(size: size, spacing: 20) {
          ZenCard(spacing: 12) {
            CardTitle("Allocation")
            let total = derived.allocations.reduce(0) { $0 + $1.value }
            ForEach(Array(derived.allocations.enumerated()), id: \.offset) { index, slice in
              HStack(spacing: 10) {
                Circle().fill(Self.dots[index % Self.dots.count]).frame(width: 9, height: 9)
                Text(slice.name).lineLimit(1)
                Spacer()
                Text(InvestmentText.share(slice.value, total)).foregroundStyle(.mutedText)
                Text(money.cash(slice.value)).fontWeight(.medium).wholeAmount()
              }
              .font(.subheadline).padding(.vertical, 6)
            }
          }
          .gridSpan(medium: 1, wide: 4)
          ZenCard(spacing: 0) {
            HStack {
              CardTitle("Holdings")
              Spacer()
              Menu {
                ForEach(Self.sorts, id: \.0) { key, label in
                  Button(label) { model.input.holdingSort = Holdings.nextSort(model.input.holdingSort, key) }
                }
              } label: {
                Label(Self.sorts.first { $0.0 == model.input.holdingSort.key }?.1 ?? "Sort", systemImage: "arrow.up.arrow.down")
              }
              .menuStyle(.button).fixedSize()
            }
            .padding(.bottom, 8)
            ForEach(Array(positions.enumerated()), id: \.element.securityID) { index, holding in
              if index > 0 { Divider().overlay(Color.hairline) }
              Button {
                if holding.assetClass != Holdings.unreported { model.input.openSecurity = holding.securityKey }
              } label: {
                row(holding, of: derived.portfolio).padding(.vertical, 6)
              }
              .buttonStyle(.plain)
            }
          }
          .gridSpan(medium: 1, wide: 8)
        }
        #endif
        PageFooter()
      }
      .pagePadding(windowWidth)
      .padding(.top, 8).padding(.bottom, 16)
      .pageWidth()
    }
    .refreshable { await model.load() }
  }

  private static let dots: [Color] = [.sage, .sage.opacity(0.6), .clay, .mutedText]

  #if os(macOS)
    /// The web's portfolio card: the accounts to count beside the title and the ranges at the top right, the value
    /// with its return, gain and contributions beside it, then the chart.
    @ViewBuilder private func wideValue(_ derived: Derived) -> some View {
      @Bindable var model = model
      let returns = derived.returns
      let ret: Double? =
        if let returns { returns.ret.map { $0 * 100 } } else { MoneyFormat.pct(derived.portfolio, derived.portfolioStart) }
      let gain = returns?.gain ?? MoneyFormat.delta(derived.portfolio, derived.portfolioStart)
      let points =
        returns.map { Performance.valueSeries($0).map { SeriesPoint(date: $0.date, value: $0.value, missing: 0) } }
        ?? derived.investmentHistory
      HStack(spacing: 12) {
        Text("Portfolio value").font(.caption).foregroundStyle(.mutedText)
        accountMenu(derived)
        Spacer()
        RangePicker(selection: $model.input.investmentPeriod, choices: ["1M", "3M", "6M", "YTD", "1Y", "ALL"]).fixedSize()
      }
      HStack(alignment: .firstTextBaseline, spacing: 28) {
        AmountText(value: derived.portfolio).accessibilityIdentifier("portfolio")
        stat(
          InvestmentText.returnLabel(period: derived.activePeriod, hasReturn: returns != nil),
          InvestmentText.signedPercent(ret), tone: ret)
        stat("Gain", InvestmentText.signedCash(gain, format: money), tone: money.isPrivate ? nil : gain)
        if let returns { stat("Contributed", money.cash(returns.flow), tone: nil) }
      }
      if derived.investmentHistory.count > 1 {
        if let returns {
          Text(InvestmentText.countedFrom(returns, format: money))
            .font(.caption).foregroundStyle(.mutedText)
            .accessibilityIdentifier("countedFrom")
        }
        LineAreaChart(points: points, height: 220)
      } else {
        EmptyNote(text: "A period comparison needs at least two dated snapshots.", title: "Waiting for history")
      }
    }

    /// "All investment accounts", or how many are counted, as the web's menu button.
    private func accountMenu(_ derived: Derived) -> some View {
      let count = derived.selected.count
      return Menu {
        Toggle("All accounts", isOn: Binding(get: { count == 0 }, set: { _ in model.input.selected = [] }))
        Divider()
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
      } label: {
        Label(
          count == 0 ? "All investment accounts" : "\(count) of \(derived.investments.count) accounts",
          systemImage: "slider.horizontal.3")
      }
      .menuStyle(.button)
      .buttonStyle(SettingsButtonStyle())
      .fixedSize()
      .menuActionDismissBehavior(.disabled)
      .accessibilityIdentifier("accountPicker")
    }

    /// The web's allocation card: by asset class, account or security, a sentence, one stacked bar, then the list.
    @ViewBuilder private func allocation(_ derived: Derived) -> some View {
      @Bindable var model = model
      let total = derived.allocationTotal
      let top = derived.positiveAllocation.first.map { (name: $0.name, share: total > 0 ? $0.value / total * 100 : 0) }
      HStack {
        Text("Allocation").font(.caption).foregroundStyle(.mutedText)
        Spacer()
        HStack(spacing: 4) {
          ForEach([("asset", "Asset class"), ("account", "Account"), ("security", "Security")], id: \.0) { key, label in
            Button(label) { model.input.allocation = key }
              .buttonStyle(PillStyle(selected: model.input.allocation == key))
          }
        }
      }
      SentenceView(sentence: Summary(format: money).allocationSentence(top), size: 22)
      GeometryReader { geo in
        HStack(spacing: 3) {
          ForEach(Array(derived.positiveAllocation.enumerated()), id: \.offset) { index, slice in
            Capsule().fill(Self.dots[index % Self.dots.count])
              .frame(width: max(2, (geo.size.width - 3 * CGFloat(derived.positiveAllocation.count - 1)) * slice.value / max(total, 1)))
          }
        }
      }
      .frame(height: 10)
      ForEach(Array(derived.allocations.enumerated()), id: \.offset) { index, slice in
        HStack(spacing: 10) {
          Circle().fill(Self.dots[index % Self.dots.count]).frame(width: 8, height: 8)
          Text(slice.name).lineLimit(1)
          Spacer()
          Text(InvestmentText.share(slice.value, total)).foregroundStyle(.mutedText)
          Text(money.cash(slice.value)).fontWeight(.medium).wholeAmount().frame(minWidth: 100, alignment: .trailing)
        }
        .font(.subheadline)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(.hairline).frame(height: 1) }
      }
    }

    /// The web's holdings table: a column for each figure, sorted by the column clicked, and Export CSV.
    @ViewBuilder private func holdingsTable(_ derived: Derived) -> some View {
      let sort = model.input.holdingSort
      let positions = derived.positions
      HStack {
        Text("Holdings").font(.caption).foregroundStyle(.mutedText)
        Spacer()
        ShareLink(
          item: CSVFile(name: "holdings.csv") { InvestmentText.holdingsCSV(positions, portfolio: derived.portfolio) },
          preview: SharePreview("Holdings")
        ) { Text("Export CSV") }
          .buttonStyle(.plain).font(.caption).foregroundStyle(.sage)
      }
      .padding(.bottom, 14)
      Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 0) {
        GridRow {
          ForEach(Self.sorts, id: \.0) { key, label in
            Button {
              model.input.holdingSort = Holdings.nextSort(sort, key)
            } label: {
              Text(label + (sort.key == key ? (sort.dir == .asc ? " ▲" : " ▼") : ""))
                .foregroundStyle(sort.key == key ? Color.textColor : Color.mutedText)
            }
            .buttonStyle(.plain)
            .gridColumnAlignment(key == "symbol" ? .leading : .trailing)
          }
        }
        .font(.caption2)
        .padding(.bottom, 10)
        ForEach(positions, id: \.securityID) { holding in
          Divider().overlay(Color.hairline)
          let symbol = holding.symbol.flatMap { $0.isEmpty ? nil : $0 }
          let change = holding.change.flatMap { $0 == 0 ? nil : $0 }
          GridRow {
            HStack(spacing: 8) {
              Text(symbol ?? holding.name).fontWeight(.semibold)
              if symbol != nil { Text(holding.name).font(.caption2).foregroundStyle(.mutedText).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(holding.quantity.map { money.shares($0) } ?? "—")
            Text(money.price(holding.price))
            Text(money.cash(holding.value)).wholeAmount()
            Text(change.map { percentText($0) } ?? "")
              .foregroundStyle((change ?? 0) < 0 ? Color.negative : Color.positive)
          }
          .font(.caption)
          .padding(.vertical, 12)
          .contentShape(Rectangle())
          .onTapGesture {
            if holding.assetClass != Holdings.unreported { model.input.openSecurity = holding.securityKey }
          }
        }
      }
    }
  #endif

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
      CardTitle(
        derived.selected.isEmpty
          ? "Portfolio value" : "Portfolio value · \(derived.selected.count) of \(derived.investments.count) accounts")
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
      RangePicker(selection: $model.input.investmentPeriod).padding(.top, 4)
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
      Toggle("All accounts", isOn: Binding(get: { count == 0 }, set: { _ in model.input.selected = [] }))
      Divider()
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
    } label: {
      FilterIcon(on: count > 0, inBar: true, label: "Accounts to count")
    }
    .menuActionDismissBehavior(.disabled)
    .accessibilityIdentifier("accountPicker")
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
    let total = portfolio ?? 0
    // Cash has no price to change.
    let change = holding.change.flatMap { $0 == 0 ? nil : $0 }
    return VStack(alignment: .leading, spacing: 7) {
      SideBySide {
        VStack(alignment: .leading, spacing: 2) {
          Text("\(Text(symbol ?? holding.name).fontWeight(.semibold)) \(Text(symbol == nil ? "" : holding.name).font(.footnote).foregroundStyle(.mutedText))")
            .lineLimit(1)
          if let account = holding.accountName {
            Text(account).font(.caption2).foregroundStyle(.mutedText)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(money.cash(holding.value)).fontWeight(.medium).wholeAmount()
      }
      let share = InvestmentText.share(holding.value ?? 0, total)
      let bar = ShareBar(fraction: total > 0 ? (holding.value ?? 0) / total : 0)
      let part = Text(share).foregroundStyle(.mutedText).accessibilityLabel("\(share) of the portfolio")
      let price = Text(change.map { percentText($0) } ?? "")
        .foregroundStyle((change ?? 0) < 0 ? Color.negative : Color.positive)
      Group {
        if typeSize.isAccessibilitySize {
          bar
          HStack(spacing: 16) { part; price }
        } else {
          // The same widths in every row, so the bars can be compared.
          HStack(spacing: 8) {
            bar
            part.frame(width: shareWidth, alignment: .leading)
            price.frame(width: changeWidth, alignment: .trailing)
          }
        }
      }
      .font(.caption)
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.7)
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .padding(.vertical, 3)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}
