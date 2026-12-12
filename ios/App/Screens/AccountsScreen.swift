import MoneyrillKit
import SwiftUI
import UniformTypeIdentifiers

/// The balances as a CSV file, fetched only when it is shared.
private struct BalancesFile: Transferable {
  let client: APIClient

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .commaSeparatedText) { try await $0.client.exportAccountsCSV() }
      .suggestedFileName("moneyrill-accounts.csv")
  }
}

/// The balance of an account in its own currency, masked in Private mode.
func balanceText(_ account: Account, _ money: MoneyFormat) -> String {
  if account.currency == "USD" { return money.cash(account.balance?.double) }
  if money.isPrivate { return "\(MoneyFormat.mask) \(account.currency)" }
  return "\(account.balance.map { "\($0.value)" } ?? "—") \(account.currency)"
}

struct AccountsScreen: View {
  private static let ranges = ["1M", "2M", "3M", "6M", "YTD", "1Y", "ALL"]

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var collapsed: Set<AccountKind> = []
  @State private var byName = false
  @State private var adding = false

  var body: some View {
    @Bindable var model = model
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
    // The serif heading is the title; this names the back button.
    .navigationTitle("Accounts")
    .toolbar {
      ToolbarItem(placement: .principal) { Text("") }
      ToolbarItem(placement: .topBarTrailing) {
        Menu("Options", systemImage: "ellipsis") {
          Picker("Sort accounts", selection: $byName) {
            Text("Balance ↓").tag(false)
            Text("Name A–Z").tag(true)
          }
          Button("Add an account", systemImage: "plus") { adding = true }
          if let client = model.client {
            ShareLink(item: BalancesFile(client: client), preview: SharePreview("Account balances")) {
              Label("Export account balances", systemImage: "square.and.arrow.up")
            }
          }
        }
      }
    }
    .searchable(text: $model.input.search, prompt: "Find an account")
    .navigationDestination(for: String.self) { AccountScreen(id: $0) }
    .modifier(ConnectInWebApp(isPresented: $adding))
  }

  private func list(_ derived: Derived) -> some View {
    List {
      Section {
        PageHeading(title: "Accounts", sentence: sentence(derived))
          .listRowBackground(Color.clear)
          // The serif's first letter overhangs its box; a list row would clip it.
          .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
      }
      Section {
        netWorth(derived)
      }
      .listRowBackground(Color.surface)
      if let error = model.error {
        ErrorBanner(message: error) { Task { await model.load() } }
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets())
      }
      ForEach(AccountText.groupOrder, id: \.self) { kind in
        group(kind, derived)
      }
    }
    .scrollContentBackground(.hidden)
    .refreshable { await model.load() }
  }

  private func sentence(_ derived: Derived) -> Sentence {
    let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let synced = derived.base.filter { $0.source != .manual }
      .compactMap { $0.lastSynced.flatMap { try? Date($0, strategy: style) } }
    return Summary(format: money).accountsSentence(
      count: derived.base.count, problems: derived.base.filter { $0.lastError?.isEmpty == false }.count,
      syncedHoursAgo: synced.min().map { Date().timeIntervalSince($0) / 3600 })
  }

  @ViewBuilder private func netWorth(_ derived: Derived) -> some View {
    @Bindable var model = model
    let total = derived.assets + derived.liabilities
    VStack(alignment: .leading, spacing: 12) {
      CardTitle("Total net worth")
      AmountText(value: derived.net).accessibilityIdentifier("accountsNet")
      HStack(spacing: 8) {
        TrendLabel(value: derived.netPercent, amount: derived.netChange)
        Text("change in tracked net worth").font(.caption).foregroundStyle(.mutedText)
      }
      Meter(fraction: total > 0 ? derived.assets / total : 0, debtTrack: true)
      Figures(items: [("Assets", money.cash(derived.assets)), ("Liabilities", money.cash(derived.liabilities))])
      RangePicker(label: "Chart range", options: Self.ranges, selection: $model.input.period)
      if derived.chart.count > 1 {
        LineAreaChart(points: derived.chart)
      } else {
        EmptyNote(text: "Your chart will grow as balance snapshots accumulate.", title: "Waiting for history")
      }
      Text(footnote(derived)).font(.caption2).foregroundStyle(.mutedText)
    }
    .padding(.vertical, 6)
  }

  private func footnote(_ derived: Derived) -> String {
    var text = "Assets minus debts. Investment balances already include holdings and brokerage cash."
    if derived.unknown > 0 { text += " \(derived.unknown) unknown balances excluded." }
    if derived.accounts.contains(where: { $0.currency != "USD" }) { text += " Non-USD balances excluded." }
    if let first = derived.chart.first, let last = derived.chart.last {
      let kind = !derived.production && model.input.dataset == "simulated" ? "simulated history" : "recorded balances"
      text += "\n\(MoneyFormat.dateLabel(first.date)) – \(MoneyFormat.dateLabel(last.date)) · \(kind)"
    }
    return text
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
            NavigationLink(value: account.id) { row(account) }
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
      ? MoneyFormat.percent(MoneyFormat.pct(total, history[0].value.map { NSDecimalNumber(decimal: $0).doubleValue }))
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

  private func detail(_ account: Account) -> String {
    let mask = account.mask.map { "…\($0) · " } ?? ""
    return "\(mask)\(account.institution) · \(AccountText.source(account))\(account.included ? "" : " · Excluded")"
  }

  private func row(_ account: Account) -> some View {
    SideBySide {
      InstitutionCircle(name: account.institution.isEmpty ? account.name : account.institution)
      VStack(alignment: .leading, spacing: 2) {
        Text(account.name).lineLimit(2)
        if AccountText.isFailing(account) { Badge(text: "Reconnect", kind: .warning) }
        Text(detail(account)).font(.caption).foregroundStyle(.mutedText).lineLimit(2)
      }
      if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
      VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
        Text(balanceText(account, money)).fontWeight(.medium).monospacedDigit()
        Text(AccountText.rowStatus(account))
          .font(.caption2)
          .foregroundStyle(account.lastError?.isEmpty == false ? Color.warningText : Color.mutedText)
      }
    }
    .font(.subheadline)
    .foregroundStyle(.textColor)
    .opacity(account.included ? 1 : 0.55)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("account")
  }
}

/// Connecting and reconnecting banks happens in the web app.
struct ConnectInWebApp: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @Binding var isPresented: Bool

  func body(content: Content) -> some View {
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
