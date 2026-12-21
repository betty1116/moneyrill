import MoneyrillKit
import SwiftUI

/// The rows behind a report, held by the screen that shows them.
@MainActor @Observable
final class ReportList {
  private(set) var paging = TransactionPaging()
  private(set) var error: String?
  var open: MoneyrillKit.Transaction?

  func replace(_ transaction: MoneyrillKit.Transaction) { paging.replace(transaction) }
  func remove(_ id: String) { paging.remove(id) }

  func load(_ filter: TransactionFilter, _ model: AppModel, more: Bool = false) async {
    guard let client = model.client else { return }
    let ticket = more ? paging.ticket : paging.begin()
    var request = filter
    if more { request.cursor = paging.cursor }
    do {
      let page = try await client.transactions(request)
      if more, let cursor = request.cursor {
        paging.more(page, ticket: ticket, after: cursor)
      } else {
        paging.first(page, ticket: ticket)
      }
      error = nil
    } catch let failure as APIError where failure.signedOut {
      model.handle(failure)
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }
}

/// The transactions behind a report, a page at a time; a row opens the usual editor. The screen needs
/// `.reportList(...)` on its list: a modifier on a section would be copied onto every row.
struct ReportTransactions: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  let list: ReportList
  let filter: TransactionFilter

  var body: some View {
    Section("Transactions") {
      if let error = list.error { Text(error).font(.caption) }
      if list.error == nil && list.paging.rows.isEmpty {
        Text("No transactions.").font(.caption).foregroundStyle(.mutedText)
      }
      ForEach(Transactions.groupByDate(list.paging.rows)) { day in
        HStack {
          Text(Transactions.dayHeading(day.date))
          Spacer()
          Text(TransactionText.dayTotal(day.net, format: money)).wholeAmount()
        }
        .font(.caption)
        .foregroundStyle(.mutedText)
        ForEach(day.rows) { row in
          Button {
            list.open = row
          } label: {
            TransactionRow(transaction: row)
          }
          .accessibilityIdentifier("transaction")
        }
      }
      if list.paging.cursor != nil { Button("Load more") { Task { await list.load(filter, model, more: true) } } }
    }
    .listRowBackground(Color.surface)
  }
}

/// The same transactions as cards' content for the wide page, which is not a List.
struct ReportTransactionsCard: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  let list: ReportList
  let filter: TransactionFilter

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      #if os(macOS)
        Text("Transactions").font(.serif(22))
      #else
        Text("Transactions").font(.headline)
      #endif
      if let error = list.error { Text(error).font(.caption) }
      if list.error == nil && list.paging.rows.isEmpty {
        Text("No transactions.").font(.caption).foregroundStyle(.mutedText)
      }
      #if os(macOS)
        // The web's table on a wide page.
        TransactionTable(rows: list.paging.rows) { list.open = $0 }
      #else
        days
      #endif
      if list.paging.cursor != nil {
        Button("Load more") { Task { await list.load(filter, model, more: true) } }
          .buttonStyle(.plain).foregroundStyle(.sage)
      }
    }
  }

  private var days: some View {
    ForEach(Transactions.groupByDate(list.paging.rows)) { day in
      HStack {
        Text(Transactions.dayHeading(day.date))
        Spacer()
        Text(TransactionText.dayTotal(day.net, format: money)).wholeAmount()
      }
      .font(.caption)
      .foregroundStyle(.mutedText)
      .padding(.top, 6)
      ForEach(day.rows) { row in
        Button { list.open = row } label: { TransactionRow(transaction: row) }
          .buttonStyle(.plain)
          .accessibilityIdentifier("transaction")
      }
    }
  }
}

private struct ReportListLoader: ViewModifier {
  private struct Key: Equatable {
    let filter: TransactionFilter?
    let loaded: Int
  }

  @Environment(AppModel.self) private var model
  @Bindable var list: ReportList
  let filter: TransactionFilter?
  let categories: [MoneyrillKit.Category]

  func body(content: Content) -> some View {
    content
      .task(id: Key(filter: filter, loaded: model.loaded)) {
        if let filter { await list.load(filter, model) }
      }
      .sheet(item: $list.open) { transaction in
        TransactionDetailSheet(
          transaction: transaction, categories: categories, onSaved: { list.replace($0) },
          onDeleted: { list.remove($0) })
      }
  }
}

extension View {
  func reportList(_ list: ReportList, _ filter: TransactionFilter?, categories: [MoneyrillKit.Category]) -> some View {
    modifier(ReportListLoader(list: list, filter: filter, categories: categories))
  }
}

/// Count, largest, average, total and first and last date.
struct ReportSummary: View {
  @Environment(\.money) private var money
  let type: CategoryType
  let report: CategoryReport

  var body: some View {
    let s = report.summary
    Section("Summary") {
      LabeledContent("Total transactions", value: s.count.formatted())
      LabeledContent("Largest transaction", value: money.cash(s.largest.double))
      LabeledContent("Average transaction", value: money.cash(s.average.double))
      LabeledContent(
        "Total \(type == .expense ? "spending" : "income")",
        value: (type == .income ? "+" : "") + money.cash(report.total.double))
      LabeledContent("First transaction", value: s.firstDate.map { Transactions.longDate($0.iso) } ?? "—")
      LabeledContent("Last transaction", value: s.lastDate.map { Transactions.longDate($0.iso) } ?? "—")
    }
    .listRowBackground(Color.surface)
  }
}

/// The summary as a card's content for the wide page.
struct ReportSummaryCard: View {
  @Environment(\.money) private var money
  let type: CategoryType
  let report: CategoryReport

  var body: some View {
    let s = report.summary
    VStack(alignment: .leading, spacing: 10) {
      Text("Summary").font(.headline)
      row("Total transactions", s.count.formatted())
      row("Largest transaction", money.cash(s.largest.double))
      row("Average transaction", money.cash(s.average.double))
      row(
        "Total \(type == .expense ? "spending" : "income")",
        (type == .income ? "+" : "") + money.cash(report.total.double))
      row("First transaction", s.firstDate.map { Transactions.longDate($0.iso) } ?? "—")
      row("Last transaction", s.lastDate.map { Transactions.longDate($0.iso) } ?? "—")
    }
  }

  private func row(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).foregroundStyle(.mutedText)
      Spacer()
      Text(value).wholeAmount()
    }
    .font(.subheadline)
  }
}

func reportFilter(_ query: ReportQuery, type: CategoryType) -> TransactionFilter {
  var filter = TransactionFilter()
  filter.from = query.from
  filter.to = query.to
  filter.type = type
  filter.categories = query.categories
  filter.accounts = query.accounts
  filter.merchant = query.merchant
  return filter
}

/// About four labels, so a year of months does not crowd the axis.
func periodAxis(_ labels: [String]) -> [String] {
  let step = max(1, (labels.count + 3) / 4)
  return labels.enumerated().filter { $0.offset % step == 0 }.map(\.element)
}

/// The "…" menu of a chart card.
func csvLink(_ name: String, _ header: [String], _ rows: [[String?]]) -> some View {
  #if os(macOS)
    // The web's CSV button.
    ShareLink(item: CSVFile(name: name) { Reports.toCsv(header, rows) }, preview: SharePreview(name)) {
      Label("CSV", systemImage: "arrow.down.to.line")
    }
    .buttonStyle(SettingsButtonStyle())
  #else
    Menu("More", systemImage: "ellipsis") {
      ShareLink(item: CSVFile(name: name) { Reports.toCsv(header, rows) }, preview: SharePreview(name)) {
        Label("Export CSV", systemImage: "square.and.arrow.up")
      }
    }
    .labelStyle(.iconOnly)
  #endif
}
