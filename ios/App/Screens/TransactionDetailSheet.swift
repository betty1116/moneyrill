import MoneyrillKit
import SwiftUI

/// One transaction: its figures and what can be changed. Everything saves as you go.
struct TransactionDetailSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dismiss) private var dismiss
  let categories: [MoneyrillKit.Category]
  let onSaved: (MoneyrillKit.Transaction) -> Void
  let onDeleted: (String) -> Void
  @State private var transaction: MoneyrillKit.Transaction
  @State private var notes: NotesDraft
  @State private var error: String?
  @State private var saving: Task<Void, Never>?
  @State private var count: Int?
  @State private var picking = false
  @State private var changed = false
  @State private var splitting = false
  @State private var deleting = false
  @FocusState private var writing: Bool

  init(
    transaction: MoneyrillKit.Transaction, categories: [MoneyrillKit.Category],
    onSaved: @escaping (MoneyrillKit.Transaction) -> Void, onDeleted: @escaping (String) -> Void
  ) {
    self.categories = categories
    self.onSaved = onSaved
    self.onDeleted = onDeleted
    _transaction = State(initialValue: transaction)
    _notes = State(initialValue: NotesDraft(transaction.notes))
  }

  var body: some View {
    let t = transaction
    NavigationStack {
      Form {
        head
        if let error { ErrorSection(message: error) }
        facts
        if t.pending {
          Section { Text("This transaction is pending, so it can't be edited until it posts.").font(.footnote) }
        }
        if t.source == .manual && !t.pending { ManualFields(transaction: t) { await save($0) } }
        editable
        notesSection
        if t.source == .manual {
          Section {
            Button("Delete transaction", role: .destructive) { deleting = true }
              .confirmationDialog(
                "Delete \"\(t.name)\"? This cannot be undone.", isPresented: $deleting, titleVisibility: .visible
              ) {
                Button("Delete", role: .destructive) { Task { await delete() } }
              }
          }
        }
      }
      .navigationTitle(Transactions.merchantOf(t))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            Task {
              await saveNotes()
              if !notes.isDirty { dismiss() }
            }
          }
        }
        if notes.failure != nil {
          ToolbarItem(placement: .cancellationAction) { Button("Discard", role: .destructive) { dismiss() } }
        }
      }
    }
    .tint(.sage)
    // Unsaved notes are saved by Done, which stays open if the server refuses.
    .interactiveDismissDisabled(notes.isDirty)
    .onChange(of: writing) { _, focused in
      if !focused { Task { await saveNotes() } }
    }
    .sheet(isPresented: $picking) {
      CategorySheet(categories: categories, transaction: t) { id in
        var change = TransactionChange()
        change.categoryID = id.map { .set($0) } ?? .clear
        Task { await save(change) }
      }
    }
    .sheet(isPresented: $splitting) {
      SplitEditorSheet(transaction: t, categories: categories) { apply($0) }
    }
    // Home and the headings read these figures.
    .onDisappear { if changed { Task { await model.load() } } }
    .task {
      guard t.activity != .investment, let client = model.client else { return }
      var filter = TransactionFilter()
      filter.merchant = Transactions.merchantOf(t)
      filter.limit = 1
      count = try? await client.transactions(filter).total
    }
  }

  private var head: some View {
    let t = transaction
    let merchant = Transactions.merchantOf(t)
    return Section {
      VStack(alignment: .leading, spacing: 8) {
        SignedAmount(value: t.amount.double).font(.bigNumber)
        Text(
          "\(t.accountName)\(t.accountMask.map { " (…\($0))" } ?? "") · \(t.institution)\(t.pending ? " · Pending" : "")"
        )
        .font(.caption).foregroundStyle(.mutedText)
      }
      if let count {
        NavigationLink("View \(count) transaction\(count == 1 ? "" : "s")") {
          MerchantTransactions(merchant: merchant)
        }
      }
    }
  }

  private var facts: some View {
    let t = transaction
    return Section {
      if t.activity == .investment, let i = t.investment {
        LabeledContent("Activity", value: Transactions.activityLabel(t))
        if let security = i.security {
          LabeledContent(
            "Security", value: [security.symbol, security.name].compactMap { $0 }.joined(separator: " · "))
        }
        if i.quantity.value != 0 {
          LabeledContent("Shares", value: money.isPrivate ? "•••" : "\(i.quantity.value)")
        }
        if let price = i.price, price.value != 0 { LabeledContent("Price", value: money.cash(price.double)) }
        if let fees = i.fees, fees.value != 0 { LabeledContent("Fees", value: money.cash(fees.double)) }
      }
      if t.source == .manual {
        LabeledContent("Source", value: "Added by you")
      } else {
        LabeledContent("Original statement") {
          HStack {
            Text(t.name)
            Button("Copy original statement", systemImage: "doc.on.doc") { UIPasteboard.general.string = t.name }
              .labelStyle(.iconOnly)
              .buttonStyle(.borderless)
          }
        }
      }
    }
  }

  @ViewBuilder private var editable: some View {
    let t = transaction
    Section {
      if TransactionText.canEditDate(t) {
        DatePicker(
          "Date",
          selection: Binding(
            get: { dateOf(t.date.iso) },
            set: { value in
              guard let day = Day(CalendarMath.todayIso(now: value)), day != t.date else { return }
              var change = TransactionChange()
              change.date = .set(day)
              Task { await save(change) }
            }),
          in: ...dateOf(CalendarMath.addDays(CalendarMath.todayIso(), 365)), displayedComponents: .date)
      } else {
        LabeledContent("Date", value: Transactions.longDate(t.date.iso))
      }
      if !t.pending && t.userDate != nil {
        Button("Reset to bank date (\(t.providerDate.iso))") {
          var change = TransactionChange()
          change.date = .clear
          Task { await save(change) }
        }
      }
      if TransactionText.canEditCategory(t) {
        Button {
          picking = true
        } label: {
          LabeledContent("Category") {
            Text(
              t.categorySource == .user
                ? "\(t.category?.emoji ?? "") \(t.category?.name ?? "")" : TransactionText.automaticCategory(t))
          }
        }
        .foregroundStyle(.textColor)
        .accessibilityIdentifier("category")
      } else if t.splits.isEmpty {
        LabeledContent("Category", value: t.category.map { "\($0.emoji ?? "") \($0.name)" } ?? "—")
      }
    } footer: {
      if t.activity == .investment {
        Text("Activity in a brokerage counts in Reports only once it has a category, yours or a rule's.")
      }
    }
    if !t.pending && t.splits.isEmpty && t.activity != .investment && t.amount.value != 0 && !money.isPrivate {
      Section { Button("Split") { splitting = true } }
    }
    if !t.splits.isEmpty {
      Section("Split into \(t.splits.count) parts") {
        if !t.splitBalanced { Badge(text: "Amount changed", kind: .warning) }
        ForEach(t.splits) { part in
          LabeledContent {
            SignedAmount(value: part.amount.double)
          } label: {
            Text("\(part.category.emoji ?? "") \(part.category.name)")
            if !part.notes.isEmpty { Text(part.notes) }
          }
        }
        if !t.pending && !money.isPrivate { Button("Edit split") { splitting = true } }
      }
    }
  }

  private var notesSection: some View {
    Section {
      if TransactionText.canEditNotes(transaction) {
        TextField("Add notes to this transaction…", text: $notes.text, axis: .vertical)
          .lineLimit(3...8)
          .focused($writing)
          .accessibilityIdentifier("notes")
          .onChange(of: notes.text) { _, text in
            if text.count > 2000 { notes.text = String(text.prefix(2000)) }
          }
      } else {
        Text(transaction.notes.isEmpty ? "—" : transaction.notes)
      }
    } header: {
      Text("Notes")
    } footer: {
      if TransactionText.canEditNotes(transaction) {
        Text(notes.status).foregroundStyle(notes.failure == nil ? Color.mutedText : Color.negative)
      }
    }
  }

  private func save(_ change: TransactionChange) async {
    guard let client = model.client else { return }
    do {
      apply(try await client.updateTransaction(transaction.id, change))
      error = nil
    } catch {
      fail(error)
    }
  }

  private func delete() async {
    guard let client = model.client else { return }
    do {
      try await client.deleteTransaction(transaction.id)
      changed = true
      onDeleted(transaction.id)
      dismiss()
    } catch {
      fail(error)
    }
  }

  /// One save at a time: losing focus and Done can both ask.
  private func saveNotes() async {
    await saving?.value
    guard notes.isDirty, let client = model.client else { return }
    let text = notes.text
    let task = Task {
      do {
        let saved = try await client.updateTransaction(transaction.id, TransactionChange(notes: text))
        notes.succeeded(saved.notes)
        apply(saved)
      } catch {
        notes.failed(error.localizedDescription)
        fail(error)
      }
    }
    saving = task
    await task.value
    saving = nil
  }

  private func apply(_ saved: MoneyrillKit.Transaction) {
    transaction = saved
    changed = true
    onSaved(saved)
  }

  private func fail(_ failure: any Error) {
    if let api = failure as? APIError, api.signedOut { model.handle(api) } else { error = failure.localizedDescription }
  }
}

/// Every transaction of one merchant. The Reports step replaces this with the merchant's report.
private struct MerchantTransactions: View {
  @Environment(AppModel.self) private var model
  let merchant: String
  @State private var paging = TransactionPaging()
  @State private var error: String?

  var body: some View {
    List {
      if let error { Text(error).font(.caption) }
      ForEach(paging.rows) { TransactionRow(transaction: $0) }
      if paging.cursor != nil { Button("Load more") { Task { await load(more: true) } } }
    }
    .navigationTitle(merchant)
    .task { await load(more: false) }
  }

  private func load(more: Bool) async {
    guard let client = model.client else { return }
    let ticket = more ? paging.ticket : paging.begin()
    var filter = TransactionFilter()
    filter.merchant = merchant
    if more { filter.cursor = paging.cursor }
    do {
      let page = try await client.transactions(filter)
      if more, let cursor = filter.cursor {
        paging.more(page, ticket: ticket, after: cursor)
      } else {
        paging.first(page, ticket: ticket)
      }
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }
}
