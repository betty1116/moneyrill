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
        page(account, data, derived)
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
    .modifier(ConnectInWebApp(isPresented: $reconnecting, connection: model.overview?.accounts.first { $0.id == id }?.connectionID))
  }

  private func page(_ account: Account, _ data: Overview, _ derived: Derived) -> some View {
    let rows = Holdings.buildHoldingRows([account], data.holdings, derived.start, data.prices)
    return List {
      #if os(macOS)
        // The Mac hides the navigation title: the name is the page's heading, as on the web.
        PageHeading(title: account.name + (account.mask.map { " …\($0)" } ?? ""))
      #endif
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
      Section("Summary") {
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
      .listRowBackground(Color.surface)
      Section("Connection status") {
        LabeledContent("Last update", value: lastUpdate(account))
        LabeledContent("Status") {
          Badge(text: AccountText.connectionStatus(account), kind: account.lastError?.isEmpty == false ? .danger : .success)
        }
        LabeledContent("Data provider", value: AccountText.provider(account))
        if AccountText.isFailing(account) { Button("Reconnect") { reconnecting = true } }
      }
      .listRowBackground(Color.surface)
      if Accounts.balanceEditable(account) { balanceForm }
    }
    .scrollContentBackground(.hidden)
    #if os(macOS)
      // The web's side margins and widest page.
      .pagePadding(windowWidth)
      .contentMargins(.top, 8, for: .scrollContent)
      .pageWidth()
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    #endif
    .refreshable { await model.load() }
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
    } header: {
      Text("Edit this account")
    } footer: {
      Text("You keep this account by hand, so you can change its balance.")
    }
    .listRowBackground(Color.surface)
  }
}
