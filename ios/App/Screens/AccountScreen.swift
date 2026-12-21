import MoneyrillKit
import SwiftUI

/// One account: balance and history, its transactions or holdings, and where the data comes from.
struct AccountScreen: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  let id: String
  @State private var transactions: [MoneyrillKit.Transaction]?
  @State private var cursor: String?
  @State private var listError: String?
  @State private var balance = ""
  @State private var saving = false
  @State private var editingHoldings = false
  @State private var reconnecting = false
  @State private var open: MoneyrillKit.Transaction?
  @State private var categories: [MoneyrillKit.Category] = []
  @State private var windowWidth: CGFloat = 0

  var body: some View {
    Group {
      if let data = model.overview, let derived = model.derived, let account = data.accounts.first(where: { $0.id == id })
      {
        Group {
          #if os(macOS)
            wide(account, data, derived)
          #else
            page(account, data, derived)
          #endif
        }
          .navigationTitle(account.name + (account.mask.map { " …\($0)" } ?? ""))
          .sheet(isPresented: $editingHoldings) {
            HoldingsEditor(account: account, current: data.holdings.filter { $0.accountID == id && $0.provenance == "manual" })
          }
      } else {
        EmptyNote(text: "This account was not found.", title: "No account")
      }
    }
    .background(.page)
    .navigationBarTitleDisplayMode(.inline)
    #if os(macOS)
      // The breadcrumb goes back, as on the web.
      .navigationBarBackButtonHidden(true)
    #endif
    .modifier(ConnectInWebApp(isPresented: $reconnecting, connection: model.overview?.accounts.first { $0.id == id }?.connectionID))
  }

  private func page(_ account: Account, _ data: Overview, _ derived: Derived) -> some View {
    let rows = Holdings.buildHoldingRows([account], data.holdings, derived.start, data.prices)
    return List {
      Section { summaryCard(account, data, derived) }
        .listRowBackground(Color.surface)
      if let error = model.error {
        ErrorBanner(message: error).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
      }
      if account.kind == .investment {
        holdings(account, data, rows)
      } else {
        transactionList
      }
      Section("Summary") { summaryRows(account, rows) }
      .listRowBackground(Color.surface)
      Section("Connection status") { connectionRows(account) }
      .listRowBackground(Color.surface)
      if Accounts.balanceEditable(account) { balanceForm }
    }
    .scrollContentBackground(.hidden)
    .refreshable { await model.load() }
    .modifier(Loading(screen: self, account: account))
  }

  /// Loads the transactions and opens one; on both layouts.
  private struct Loading: ViewModifier {
    let screen: AccountScreen
    let account: Account
    func body(content: Content) -> some View { screen.loading(content, account) }
  }

  private func loading(_ content: some View, _ account: Account) -> some View {
    content
    .task(id: model.loaded) {
      balance = account.balance.map { "\($0.value)" } ?? "0"
      if account.kind != .investment {
        await loadTransactions(more: false)
        categories = (try? await model.client?.categories().categories) ?? []
      }
    }
    .sheet(item: $open) { transaction in
      TransactionDetailSheet(
        transaction: transaction, categories: categories,
        onSaved: { saved in transactions = transactions.map { list in list.map { $0.id == saved.id ? saved : $0 } } },
        onDeleted: { gone in transactions?.removeAll { $0.id == gone } })
    }
  }

  #if os(macOS)
    /// The web's account page: a breadcrumb, the balance and its chart in one card, then the transactions (or
    /// holdings) beside the summary and the connection.
    private func wide(_ account: Account, _ data: Overview, _ derived: Derived) -> some View {
      let rows = Holdings.buildHoldingRows([account], data.holdings, derived.start, data.prices)
      let side = windowWidth >= 900
      return ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          breadcrumb(account)
          if let error = model.error { ErrorBanner(message: error) }
          ZenCard { balanceCard(account, data, derived) }
          let columns = side ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
          columns {
            ZenCard(spacing: 0) {
              if account.kind == .investment { holdingsTable(account, data, rows) } else { transactionTable }
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 16) {
              ZenCard(spacing: 0) {
                Text("Summary").font(.serif(20)).padding(.bottom, 12)
                summaryRows(account, rows)
              }
              ZenCard(spacing: 0) {
                Text("Connection status").font(.serif(20)).padding(.bottom, 12)
                connectionRows(account)
              }
              if Accounts.balanceEditable(account) {
                ZenCard(spacing: 10) {
                  Text("Edit this account").font(.serif(20))
                  balanceFields
                  Text("You keep this account by hand, so you can change its balance.")
                    .font(.caption2).foregroundStyle(.mutedText)
                }
              }
            }
            .frame(width: side ? max(280, (windowWidth - 110) / 3.4) : nil)
            .frame(maxWidth: side ? nil : .infinity)
          }
          PageFooter()
        }
        .labeledContentStyle(SettingsRow())
        .toggleStyle(.switch)
        .padding(.top, 8)
        .pagePadding(windowWidth)
        .pageWidth()
      }
      .background(.page)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
      .modifier(Loading(screen: self, account: account))
    }

    @Environment(\.dismiss) private var dismiss

    private func breadcrumb(_ account: Account) -> some View {
      HStack(spacing: 8) {
        Button { dismiss() } label: { Label("Accounts", systemImage: "chevron.left") }
          .buttonStyle(.plain).foregroundStyle(.mutedText)
        Text("/").foregroundStyle(.mutedText)
        Text(account.name).fontWeight(.semibold)
        if let mask = account.mask { Text("…\(mask)").font(.caption2).foregroundStyle(.mutedText) }
      }
      .font(.caption)
    }

    @ViewBuilder private func balanceCard(_ account: Account, _ data: Overview, _ derived: Derived) -> some View {
      @Bindable var model = model
      let history = History.balanceHistory([(account.id, account.kind)], data.balances, from: derived.start, signed: false)
      let points = history.map {
        SeriesPoint(date: $0.date, value: $0.value.map { NSDecimalNumber(decimal: $0).doubleValue }, missing: $0.missing)
      }
      let first = points.count > 1 ? points[0].value : nil
      let current = account.balance?.double
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 6) {
          Text("CURRENT BALANCE").font(.caption2.weight(.medium)).kerning(1.2).foregroundStyle(.mutedText)
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(balanceText(account, money)).font(.system(size: 30, weight: .semibold)).wholeAmount()
            if let current {
              TrendLabel(value: MoneyFormat.pct(current, first), amount: MoneyFormat.delta(current, first))
            }
          }
          Text(account.balanceDate.map { "As of \(MoneyFormat.dateLabel($0.iso))" } ?? "Balance unavailable")
            .font(.caption).foregroundStyle(.mutedText)
        }
        Spacer()
        RangePicker(selection: $model.input.period, choices: Periods.all).fixedSize()
      }
      if let adjustment = account.balanceAdjustment?.double, adjustment != 0, let current {
        Text(
          "Your bank reported \(money.cash(current - adjustment)); the holdings priced at the latest closes add \(adjustment > 0 ? "+" : "−")\(money.cash(abs(adjustment)))."
        )
        .font(.caption).foregroundStyle(.mutedText)
      }
      if points.count > 1 {
        LineAreaChart(points: points, height: 200)
      } else {
        EmptyNote(text: "Your chart will grow as balance snapshots accumulate.", title: "Waiting for history")
      }
    }

    @ViewBuilder private var transactionTable: some View {
      Text("Transactions").font(.serif(20)).padding(.bottom, 12)
      if let listError {
        Text(listError).font(.caption).foregroundStyle(.mutedText)
      } else if let transactions {
        if transactions.isEmpty {
          Text("No transactions for this account yet.").font(.caption).foregroundStyle(.mutedText)
        }
        TransactionTable(rows: transactions) { open = $0 }
        if cursor != nil {
          Button("Load more") { Task { await loadTransactions(more: true) } }
            .buttonStyle(.plain).foregroundStyle(.sage).padding(.top, 10)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity)
      }
    }

    @ViewBuilder private func holdingsTable(_ account: Account, _ data: Overview, _ rows: [HoldingRow]) -> some View {
      let classes = rows.map(\.assetClass).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
      Text("Holdings").font(.serif(20)).padding(.bottom, 12)
      if rows.isEmpty { Text("No holdings for this account.").font(.caption).foregroundStyle(.mutedText) }
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
        GridRow {
          Text("Security")
          Text("Price").gridColumnAlignment(.trailing)
          Text("Shares").gridColumnAlignment(.trailing)
          Text("Value").gridColumnAlignment(.trailing)
        }
        .font(.caption2).foregroundStyle(.mutedText).padding(.vertical, 10)
        ForEach(classes, id: \.self) { assetClass in
          GridRow {
            Text(assetClass == "Unreported" ? "Not explained by holdings" : assetClass)
              .font(.caption2).foregroundStyle(.mutedText)
              .gridCellColumns(4)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.vertical, 9).padding(.horizontal, 12)
              .background(Color.mutedSurface.opacity(0.6))
          }
          ForEach(rows.filter { $0.assetClass == assetClass }) { holding in
            GridRow {
              VStack(alignment: .leading, spacing: 2) {
                Text(holding.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "—").fontWeight(.semibold)
                Text(holding.name).font(.caption2).foregroundStyle(.mutedText)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              Text(money.price(holding.price))
              Text(money.shares(holding.quantity))
              Text(money.cash(holding.value)).wholeAmount()
            }
            .font(.caption)
            .padding(.vertical, 10)
            Divider().overlay(Color.hairline)
          }
        }
      }
      if !rows.isEmpty {
        LabeledContent("Total", value: money.cash(rows.reduce(0) { $0 + ($1.value ?? 0) }))
      }
      if Accounts.holdingsEditable(account, data.holdings) && !money.isPrivate {
        let typed = data.holdings.contains { $0.accountID == id && $0.provenance == "manual" }
        Button(typed ? "Edit holdings" : "Add holdings") { editingHoldings = true }.padding(.top, 10)
      }
      if let priced = rows.compactMap(\.priceDate).max() {
        Text(
          "Prices are closing prices from Yahoo Finance (latest \(MoneyFormat.dateLabel(priced))), the same for every account. The balance above comes from your bank."
        )
        .font(.caption2).foregroundStyle(.mutedText).padding(.top, 10)
      }
    }
  #endif

  /// Institution, type, currency, holdings and whether it counts: in the iPhone's list and the Mac's card.
  @ViewBuilder private func summaryRows(_ account: Account, _ rows: [HoldingRow]) -> some View {
    LabeledContent("Institution", value: account.institution)
    LabeledContent("Account type", value: AccountText.kindName(account.kind))
    LabeledContent("Currency", value: account.currency)
    if account.kind == .investment {
      LabeledContent("Total holdings", value: "\(rows.filter { $0.assetClass != "Unreported" }.count)")
    }
    Toggle(
      "Include in net worth",
      isOn: Binding(
        get: { account.included },
        set: { included in
          Task {
            await model.perform("Net worth recalculated") { try await $0.setIncluded(included, account: id) }
          }
        }))
  }

  @ViewBuilder private func connectionRows(_ account: Account) -> some View {
    LabeledContent("Last update", value: lastUpdate(account))
    LabeledContent("Status") {
      Badge(text: AccountText.connectionStatus(account), kind: account.lastError?.isEmpty == false ? .danger : .success)
    }
    LabeledContent("Data provider", value: AccountText.provider(account))
    if AccountText.isFailing(account) { Button("Reconnect") { reconnecting = true } }
  }

  private func lastUpdate(_ account: Account) -> String {
    let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let date = account.lastSynced.flatMap { try? Date($0, strategy: style) }
    return date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—"
  }

  @ViewBuilder private func summaryCard(_ account: Account, _ data: Overview, _ derived: Derived) -> some View {
    @Bindable var model = model
    let history = History.balanceHistory([(account.id, account.kind)], data.balances, from: derived.start, signed: false)
    let points = history.map {
      SeriesPoint(date: $0.date, value: $0.value.map { NSDecimalNumber(decimal: $0).doubleValue }, missing: $0.missing)
    }
    let first = points.count > 1 ? points[0].value : nil
    let current = account.balance?.double
    VStack(alignment: .leading, spacing: 10) {
      CardTitle("Current balance")
      if account.currency == "USD" {
        AmountText(value: current)
      } else {
        Text(balanceText(account, money)).font(.bigNumber).foregroundStyle(.textColor)
      }
      if let current {
        TrendLabel(value: MoneyFormat.pct(current, first), amount: MoneyFormat.delta(current, first))
      }
      Text(account.balanceDate.map { "As of \(MoneyFormat.dateLabel($0.iso))" } ?? "Balance unavailable")
        .font(.caption).foregroundStyle(.mutedText)
      if let adjustment = account.balanceAdjustment?.double, adjustment != 0, let current {
        Text(
          "Your bank reported \(money.cash(current - adjustment)); the holdings priced at the latest closes add \(adjustment > 0 ? "+" : "−")\(money.cash(abs(adjustment)))."
        )
        .font(.caption).foregroundStyle(.mutedText)
      }
      if points.count > 1 {
        LineAreaChart(points: points)
      } else {
        EmptyNote(text: "Your chart will grow as balance snapshots accumulate.", title: "Waiting for history")
      }
      RangePicker(selection: $model.input.period).padding(.top, 4)
    }
    .padding(.vertical, 6)
  }

  private var transactionList: some View {
    Section("Transactions") {
      if let listError {
        Text(listError).font(.caption).foregroundStyle(.mutedText)
      } else if let transactions {
        if transactions.isEmpty {
          Text("No transactions for this account yet.").font(.caption).foregroundStyle(.mutedText)
        }
        ForEach(Transactions.groupByDate(transactions)) { day in
          Text(Transactions.dayHeading(day.date)).font(.caption).foregroundStyle(.mutedText)
          ForEach(day.rows) { row in
            Button {
              open = row
            } label: {
              TransactionRow(transaction: row, showsAccount: false)
            }
          }
        }
        if cursor != nil {
          Button("Load more") { Task { await loadTransactions(more: true) } }
        }
      } else {
        ProgressView().frame(maxWidth: .infinity)
      }
    }
    .listRowBackground(Color.surface)
  }

  private func loadTransactions(more: Bool) async {
    guard let client = model.client else { return }
    var filter = TransactionFilter()
    filter.account = id
    if more { filter.cursor = cursor }
    do {
      let page = try await client.transactions(filter)
      transactions = more ? (transactions ?? []) + page.transactions : page.transactions
      cursor = page.nextCursor
      listError = nil
    } catch is CancellationError {
    } catch let error as APIError where error.signedOut {
      model.handle(error)
    } catch {
      listError = error.localizedDescription
    }
  }

  @ViewBuilder private func holdings(_ account: Account, _ data: Overview, _ rows: [HoldingRow]) -> some View {
    let classes = rows.map(\.assetClass).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    let priced = rows.compactMap(\.priceDate).max()
    Section("Holdings") {
      if rows.isEmpty {
        Text("No holdings for this account.").font(.caption).foregroundStyle(.mutedText)
      }
      ForEach(classes, id: \.self) { assetClass in
        Text(assetClass == "Unreported" ? "Not explained by holdings" : assetClass)
          .font(.caption).foregroundStyle(.mutedText)
        ForEach(rows.filter { $0.assetClass == assetClass }) { holding in
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(holding.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "—").fontWeight(.medium)
              Text(holding.name).font(.caption).foregroundStyle(.mutedText)
              Text("\(money.shares(holding.quantity)) × \(money.price(holding.price))")
                .font(.caption).foregroundStyle(.mutedText)
            }
            Spacer(minLength: 8)
            Text(money.cash(holding.value)).fontWeight(.medium).wholeAmount()
          }
          .font(.subheadline)
          .accessibilityElement(children: .combine)
        }
      }
      if !rows.isEmpty {
        LabeledContent("Total", value: money.cash(rows.reduce(0) { $0 + ($1.value ?? 0) }))
      }
      if Accounts.holdingsEditable(account, data.holdings) && !money.isPrivate {
        let typed = data.holdings.contains { $0.accountID == id && $0.provenance == "manual" }
        Button(typed ? "Edit holdings" : "Add holdings") { editingHoldings = true }
      }
      if let priced {
        Text(
          "Prices are closing prices from Yahoo Finance (latest \(MoneyFormat.dateLabel(priced))), the same for every account. The balance above comes from your bank."
        )
        .font(.caption2).foregroundStyle(.mutedText)
      }
    }
    .listRowBackground(Color.surface)
  }

  private var balanceForm: some View {
    Section {
      balanceFields
    } header: {
      Text("Edit this account")
    } footer: {
      Text("You keep this account by hand, so you can change its balance.")
    }
    .listRowBackground(Color.surface)
  }

  @ViewBuilder private var balanceFields: some View {
    if money.isPrivate {
      Text("Turn off private mode to edit this balance.").font(.caption).foregroundStyle(.mutedText)
    } else {
      TextField("Update current balance", text: $balance)
        .keyboardType(.numbersAndPunctuation)
        .accessibilityIdentifier("balance")
      Button("Save balance") {
        saving = true
        Task {
          await model.perform("Balance saved and net worth recalculated") {
            try await $0.setBalance(balance, account: id)
          }
          saving = false
        }
      }
      .disabled(saving || balance.wholeMatch(of: /-?\d+(\.\d{1,2})?/) == nil)
    }
  }
}
