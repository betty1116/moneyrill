import Charts
import MoneyrillKit
import SwiftUI

/// The balance of an account in its own currency, masked in Private mode.
func balanceText(_ account: Account, _ money: MoneyFormat) -> String {
  if account.currency == "USD" { return money.cash(account.balance?.double) }
  if money.isPrivate { return "\(MoneyFormat.mask) \(account.currency)" }
  return "\(account.balance.map { "\($0.value)" } ?? "—") \(account.currency)"
}

struct AccountsScreen: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var collapsed: Set<AccountKind> = []
  @State private var byName = false
  @State private var only: AccountKind?
  @State private var adding = false
  /// The window's width: a wide page is laid out like the web's (header card, groups in two columns).
  @State private var windowWidth: CGFloat = 0
  private var size: PageSize { PageSize(width: windowWidth) }

  var body: some View {
    Group {
      if let derived = model.derived {
        if size == .compact { list(derived) } else { wide(derived) }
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
    // The serif heading is the title; this names the back button.
    #if os(iOS)
      .navigationTitle("Accounts")
      .toolbar {
        ToolbarItem(placement: .principal) { Text("") }
      }
    #endif
    .navigationDestination(for: String.self) { AccountScreen(id: $0) }
    .modifier(ConnectInWebApp(isPresented: $adding, connection: nil))
    #if DEBUG
      // Development only: MONEYRILL_OPEN_ACCOUNT=<kind> (checking, credit, investment…) opens the first such account.
      .navigationDestination(item: $debugAccount) { AccountScreen(id: $0) }
      .task(id: model.derived?.base.count) {
        guard debugAccount == nil, let kind = ProcessInfo.processInfo.environment["MONEYRILL_OPEN_ACCOUNT"] else { return }
        debugAccount = model.derived?.base.first { $0.id == kind || $0.kind.rawValue == kind }?.id
      }
    #endif
  }

  #if DEBUG
    @State private var debugAccount: String?
  #endif

  /// The kinds there is an account of.
  private var kinds: [AccountKind] {
    let held = Set((model.derived?.base ?? []).map(\.kind))
    return AccountText.groupOrder.filter(held.contains)
  }

  /// The picked kind, unless its last account has gone.
  private var shown: AccountKind? { only.flatMap { kinds.contains($0) ? $0 : nil } }

  private func list(_ derived: Derived) -> some View {
    @Bindable var model = model
    return List {
      Section {
        PageHeading(title: "Accounts", sentence: sentence(derived))
        HStack(alignment: .top, spacing: 10) {
          SearchField(prompt: "Find an account", text: $model.input.search)
          Menu {
            Picker("Show", selection: $only) {
              Text("All accounts").tag(AccountKind?.none)
              ForEach(kinds, id: \.self) { Text(AccountText.groupLabel($0)).tag(AccountKind?.some($0)) }
            }
            Picker("Sort by", selection: $byName) {
              Text("Balance ↓").tag(false)
              Text("Name A–Z").tag(true)
            }
          } label: {
            FilterIcon(on: shown != nil, label: "Filter and sort")
          }
          .accessibilityIdentifier("accountFilter")
        }
        .clearRow()
      }
      .listSectionSpacing(12)
      Section {
        netWorth(derived)
      }
      .listRowBackground(Color.surface)
      if let error = model.error {
        ErrorBanner(message: error) { Task { await model.load() } }
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets())
      }
      ForEach(shown.map { [$0] } ?? AccountText.groupOrder, id: \.self) { kind in
        group(kind, derived)
      }
      Section {
        Button("Add an account", systemImage: "plus") { adding = true }
      }
      .listRowBackground(Color.surface)
    }
    .pageList()
    .scrollDismissesKeyboard(.immediately)
    .refreshable { await model.load() }
  }

  // MARK: The wide page (the web's layout), from the same pieces as the phone's list

  private func wide(_ derived: Derived) -> some View {
    @Bindable var model = model
    return ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        PageHeading(title: "Accounts", sentence: sentence(derived)) {
          Button { adding = true } label: { Label("Add an account", systemImage: "plus").fontWeight(.medium) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        headerCard(derived)
        if let error = model.error { ErrorBanner(message: error) { Task { await model.load() } } }
        HStack(alignment: .center, spacing: 10) {
          Text("Your accounts").font(.serif(34))
          Text("\(derived.base.count)").font(.caption).foregroundStyle(.mutedText)
            .padding(.horizontal, 9).padding(.vertical, 3).background(.mutedSurface, in: Capsule())
          Spacer()
          SearchField(prompt: "Find an account", text: $model.input.search).frame(maxWidth: 240)
          Menu {
            Picker("Show", selection: $only) {
              Text("All accounts").tag(AccountKind?.none)
              ForEach(kinds, id: \.self) { Text(AccountText.groupLabel($0)).tag(AccountKind?.some($0)) }
            }
            Picker("Sort by", selection: $byName) {
              Text("Balance ↓").tag(false)
              Text("Name A–Z").tag(true)
            }
          } label: {
            #if os(macOS)
              // The web's button names the order.
              Text(byName ? "Name A–Z" : "Balance ↓") + Text(shown.map { " · \(AccountText.groupLabel($0))" } ?? "")
            #else
              FilterIcon(on: shown != nil, label: "Filter and sort")
            #endif
          }
          .menuStyle(.button).fixedSize()
        }
        DenseGrid(size: size, spacing: 20) {
          ForEach(shown.map { [$0] } ?? AccountText.groupOrder, id: \.self) { kind in
            groupCard(kind, derived).gridSpan(medium: 1, wide: 6)
          }
        }
        PageFooter()
      }
      .pagePadding(windowWidth)
      .padding(.top, 8).padding(.bottom, 16)
      .pageWidth()
    }
    .refreshable { await model.load() }
  }

  /// Net worth, assets and debt on the left, the chart with its range on the right (the web's header card).
  private func headerCard(_ derived: Derived) -> some View {
    @Bindable var model = model
    let total = derived.assets + derived.liabilities
    return ZenCard(spacing: 18) {
      HStack(alignment: .top, spacing: 36) {
        VStack(alignment: .leading, spacing: 14) {
          CardTitle("Total net worth")
          AmountText(value: derived.net, size: 56).accessibilityIdentifier("accountsNet")
          HStack(spacing: 10) {
            TrendLabel(value: derived.netPercent, amount: derived.netChange)
              .padding(.horizontal, 12).padding(.vertical, 6).background(.mutedSurface, in: Capsule())
            Text("change in tracked net worth").font(.caption).foregroundStyle(.mutedText)
          }
          Meter(fraction: total > 0 ? derived.assets / total : 0)
          Figures(items: [("Assets", money.cash(derived.assets)), ("Liabilities", money.cash(derived.liabilities))])
          Text("Assets minus debts. Investment balances already include holdings and brokerage cash.")
            .font(.footnote).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
          if let excluded = excluded(derived) { Text(excluded).font(.caption).foregroundStyle(.mutedText) }
        }
        .frame(width: 340, alignment: .leading)
        VStack(alignment: .trailing, spacing: 12) {
          #if os(macOS)
            RangePicker(selection: $model.input.period, compact: true, choices: Periods.all).fixedSize()
          #else
            RangePicker(selection: $model.input.period, compact: true)
          #endif
          if derived.chart.count > 1 {
            LineAreaChart(points: derived.chart, bare: true, height: 250)
            #if os(macOS)
              HStack(spacing: 6) {
                Circle().fill(Color.sage).frame(width: 6, height: 6)
                Text("Net worth")
                Spacer()
                Text(rangeText(derived.chart))
              }
              .font(.caption2).foregroundStyle(.mutedText)
            #endif
          } else {
            EmptyNote(text: "Your chart will grow as balance snapshots accumulate.", title: "Waiting for history")
          }
        }
        .frame(maxWidth: .infinity)
      }
    }
  }

  /// One group of accounts as a card: its header, then its rows.
  @ViewBuilder private func groupCard(_ kind: AccountKind, _ derived: Derived) -> some View {
    let list = AccountText.sorted(derived.accounts.filter { $0.kind == kind }, byName: byName)
    if !list.isEmpty || kind != .loan {
      ZenCard(spacing: 6) {
        header(kind, list, derived)
        if !collapsed.contains(kind) {
          if list.isEmpty { Text(AccountText.emptyGroup(kind)).font(.caption).foregroundStyle(.mutedText) }
          ForEach(Array(list.enumerated()), id: \.element.id) { index, account in
            if index > 0 { Divider().overlay(Color.hairline) }
            NavigationLink(value: account.id) {
              #if os(macOS)
                wideRow(account, among: derived).padding(.vertical, 10).contentShape(Rectangle())
              #else
                row(account, among: derived.base).padding(.vertical, 10).contentShape(Rectangle())
              #endif
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private func sentence(_ derived: Derived) -> Sentence {
    let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let synced = derived.base.filter { $0.source != .manual }
      .compactMap { $0.lastSynced.flatMap { try? Date($0, strategy: style) } }
    return Summary(format: money).accountsSentence(
      count: derived.base.count, problems: derived.base.filter { $0.lastError?.isEmpty == false }.count,
      syncedHoursAgo: synced.min().map { Date().timeIntervalSince($0) / 3600 })
  }

  /// Only the total and a small line: Home has the full chart, and the accounts come first here.
  private func netWorth(_ derived: Derived) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      SideBySide {
        VStack(alignment: .leading, spacing: 4) {
          CardTitle("Total net worth")
          AmountText(value: derived.net, size: 34).accessibilityIdentifier("accountsNet")
          TrendLabel(value: derived.netPercent, amount: derived.netChange)
          Text(Summary.changePhrase(derived.activePeriod, derived.span)).font(.caption).foregroundStyle(.mutedText)
        }
        if derived.chart.count > 1 {
          if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
          LineAreaChart(points: derived.chart, bare: true, height: 64).frame(width: 110).allowsHitTesting(false)
        }
      }
      if let excluded = excluded(derived) { Text(excluded).font(.caption2).foregroundStyle(.mutedText) }
    }
    .padding(.vertical, 4)
  }

  private func excluded(_ derived: Derived) -> String? {
    var notes: [String] = []
    if derived.unknown > 0 { notes.append("\(derived.unknown) unknown balances excluded.") }
    if derived.accounts.contains(where: { $0.currency != "USD" }) { notes.append("Non-USD balances excluded.") }
    return notes.isEmpty ? nil : notes.joined(separator: " ")
  }

  @ViewBuilder private func group(_ kind: AccountKind, _ derived: Derived) -> some View {
    let list = AccountText.sorted(derived.accounts.filter { $0.kind == kind }, byName: byName)
    if !list.isEmpty || kind != .loan {
      Section {
        if !collapsed.contains(kind) {
          if list.isEmpty {
            Text(AccountText.emptyGroup(kind)).font(.caption).foregroundStyle(.mutedText)
          }
          ForEach(list) { account in
            NavigationLink(value: account.id) { row(account, among: derived.base) }
          }
        }
      } header: {
        header(kind, list, derived)
      }
      .listRowBackground(Color.surface)
    }
  }

  private func header(_ kind: AccountKind, _ list: [Account], _ derived: Derived) -> some View {
    let counted = list.filter { $0.included && $0.currency == "USD" }
    let total = counted.reduce(0) { $0 + ($1.balance?.double ?? 0) }
    let history = History.balanceHistory(
      counted.map { ($0.id, $0.kind) }, model.overview?.balances ?? [], from: derived.start, signed: false)
    let change =
      history.count > 1
      ? percentText(MoneyFormat.pct(total, history[0].value.map { NSDecimalNumber(decimal: $0).doubleValue }))
      : ""
    let open = !collapsed.contains(kind)
    return Button {
      if open { collapsed.insert(kind) } else { collapsed.remove(kind) }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 14)
        Text("\(AccountText.groupLabel(kind)) \(list.count)")
        Spacer()
        Text(change).font(.caption2)
        Text(money.cash(total)).fontWeight(.medium).monospacedDigit().foregroundStyle(.textColor)
          .lineLimit(1)
          .minimumScaleFactor(0.6)
      }
      .foregroundStyle(.mutedText)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(open ? "Expanded" : "Collapsed")
    .accessibilityIdentifier("group \(AccountText.groupLabel(kind))")
  }

  #if os(macOS)
    /// The first and last day the chart covers, as the web writes under it.
    private func rangeText(_ points: [SeriesPoint]) -> String {
      guard let first = points.first?.date, let last = points.last?.date else { return "" }
      return "\(MoneyFormat.dateLabel(first)) – \(MoneyFormat.dateLabel(last))"
    }

    /// The web's account row: the name and its last digits, where it is from, a sparkline of the range, the balance
    /// and its date, and a chevron.
    private func wideRow(_ account: Account, among derived: Derived) -> some View {
      let history = History.balanceHistory(
        [(account.id, account.kind)], model.overview?.balances ?? [], from: derived.start, signed: false)
      let points = history.compactMap { point in point.value.map { NSDecimalNumber(decimal: $0).doubleValue } }
      return HStack(spacing: 14) {
        InstitutionCircle(name: account.institution.isEmpty ? account.name : account.institution)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(account.name).fontWeight(.medium).lineLimit(1)
            if let mask = account.mask { Text("…\(mask)").font(.caption).foregroundStyle(.mutedText) }
            if AccountText.isFailing(account) { Badge(text: "Reconnect", kind: .warning) }
          }
          Text(AccountText.rowDetail(account, among: derived.base))
            .font(.caption).foregroundStyle(.mutedText).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if points.count > 1 {
          Sparkline(values: points).frame(width: 56, height: 18).accessibilityHidden(true)
        }
        VStack(alignment: .trailing, spacing: 3) {
          Text(balanceText(account, money)).fontWeight(.semibold).wholeAmount()
          Text(AccountText.rowStatus(account)).font(.caption2)
            .foregroundStyle(
              AccountText.rowNote(account) == nil || account.source == .manual ? Color.mutedText : Color.warningText)
        }
        .frame(minWidth: 110, alignment: .trailing)
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedText)
      }
      .font(.subheadline)
      .foregroundStyle(.textColor)
      .opacity(account.included ? 1 : 0.55)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("account")
    }
  #endif

  private func row(_ account: Account, among all: [Account]) -> some View {
    SideBySide {
      InstitutionCircle(name: account.institution.isEmpty ? account.name : account.institution)
      VStack(alignment: .leading, spacing: 2) {
        Text(account.name).lineLimit(2)
        if AccountText.isFailing(account) { Badge(text: "Reconnect", kind: .warning) }
        Text(AccountText.rowDetail(account, among: all))
          .font(.caption).foregroundStyle(.mutedText).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
        Text(balanceText(account, money)).fontWeight(.medium).wholeAmount()
        if let note = AccountText.rowNote(account) {
          // A balance kept by hand is expected to be old.
          Text(note).font(.caption2).foregroundStyle(account.source == .manual ? Color.mutedText : Color.warningText)
        }
      }
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .opacity(account.included ? 1 : 0.55)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("account")
  }
}

/// What starts connecting (`nil`) or reconnecting (a connection id) a bank. The iPhone app leaves it unset and sends you to
/// the web app; the Mac app sets it and shows Plaid Link in a sheet of its own.
struct ConnectBankAction: Sendable {
  var run: @MainActor @Sendable (String?) -> Void
}

private struct ConnectBankKey: EnvironmentKey {
  static let defaultValue: ConnectBankAction? = nil
}

extension EnvironmentValues {
  var connectBank: ConnectBankAction? {
    get { self[ConnectBankKey.self] }
    set { self[ConnectBankKey.self] = newValue }
  }
}

/// Connecting and reconnecting banks: in the web app on the iPhone, in the app's own Link sheet where one is provided.
/// `connection` is the connection to reconnect, `nil` to add a new one.
struct ConnectInWebApp: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @Environment(\.connectBank) private var connectBank
  @Binding var isPresented: Bool
  var connection: String?

  func body(content: Content) -> some View {
    if let connectBank {
      content.onChange(of: isPresented) { _, now in
        if now {
          isPresented = false
          connectBank.run(connection)
        }
      }
    } else {
      content.alert("Use the web app", isPresented: $isPresented) {
        Button("Open web app") {
          if let url = model.serverOrigin.flatMap(URL.init) { openURL(url) }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Connecting and reconnecting banks is done in the web app.")
      }
    }
  }
}

#if os(macOS)
  /// A line with no axes: how a balance moved over the range.
  private struct Sparkline: View {
    let values: [Double]

    var body: some View {
      let low = values.min() ?? 0
      let high = values.max() ?? 1
      let pad = max(abs(high) * 0.03 - (high - low) / 2, 1)
      Chart(Array(values.enumerated()), id: \.offset) { index, value in
        LineMark(x: .value("Day", index), y: .value("Balance", value))
          .interpolationMethod(.monotone)
          .lineStyle(StrokeStyle(lineWidth: 1.5))
          .foregroundStyle(Color.sage)
      }
      .chartXAxis(.hidden)
      .chartYAxis(.hidden)
      // A small move stays small: the scale is at least a few percent of the balance.
      .chartYScale(domain: (low - pad)...(high + pad))
      .chartLegend(.hidden)
    }
  }
#endif
