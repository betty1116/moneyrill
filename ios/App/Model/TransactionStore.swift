import MoneyrillKit
import SwiftUI

/// The Transactions page's rows and categories.
@MainActor @Observable
final class TransactionStore {
  var filters = TransactionFilters()
  private(set) var paging = TransactionPaging()
  private(set) var categories: [MoneyrillKit.Category] = []
  private(set) var loading = true
  private(set) var error: String?

  func load(_ model: AppModel, debounce: Bool = true) async {
    let ticket = paging.begin()
    loading = true
    // Typing in the search box waits for a pause.
    if debounce, (try? await Task.sleep(for: .milliseconds(250))) == nil { return }
    guard let client = model.client else { return }
    do {
      let page = try await client.transactions(filters.request(today: CalendarMath.todayIso()))
      if paging.first(page, ticket: ticket) { error = nil }
    } catch {
      if ticket == paging.ticket { fail(error, model) }
    }
    if ticket == paging.ticket { loading = false }
  }

  func more(_ model: AppModel) async {
    guard let client = model.client, let cursor = paging.cursor else { return }
    let ticket = paging.ticket
    var request = filters.request(today: CalendarMath.todayIso())
    request.cursor = cursor
    do {
      paging.more(try await client.transactions(request), ticket: ticket, after: cursor)
    } catch {
      fail(error, model)
    }
  }

  func loadCategories(_ model: AppModel) async {
    guard let client = model.client else { return }
    do {
      categories = try await client.categories().categories
    } catch {
      fail(error, model)
    }
  }

  func replace(_ transaction: MoneyrillKit.Transaction) { paging.replace(transaction) }

  func remove(_ id: String) { paging.remove(id) }

  private func fail(_ failure: any Error, _ model: AppModel) {
    if failure is CancellationError || Task.isCancelled { return }
    if let api = failure as? APIError, api.signedOut { model.handle(api) } else { error = failure.localizedDescription }
  }
}
