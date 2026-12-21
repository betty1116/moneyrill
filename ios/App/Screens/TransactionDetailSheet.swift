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
  /// Docked beside a list (the wide Transactions page) instead of in a sheet: no Done button, and the page closes it.
  let docked: Bool
  @State private var transaction: MoneyrillKit.Transaction
  @State private var notes: NotesDraft
  @State private var error: String?
  @State private var saving: Task<Void, Never>?
  @State private var count: Int?
  @State private var picking = false
  @State private var changed = false
  @State private var splitting = false
  @State private var deleting = false
  @State private var historyOpen = false
  @FocusState private var writing: Bool

  init(
    transaction: MoneyrillKit.Transaction, categories: [MoneyrillKit.Category],
    onSaved: @escaping (MoneyrillKit.Transaction) -> Void, onDeleted: @escaping (String) -> Void, docked: Bool = false
  ) {
    self.docked = docked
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
        Group {
          if t.activity == .investment { activity }
          if t.pending {
            Section { Text("This transaction is pending, so it can't be edited until it posts.").font(.footnote) }
          }
          editable
          if t.source == .manual && !t.pending { ManualFields(transaction: t) { await save($0) } }
          notesSection
          #if os(iOS)
            // On the Mac the heading has these.
            more
          #endif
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
        .listRowBackground(Color.surface)
      }
      .formStyle(.grouped)
      #if os(macOS)
        // A destination inside a form's row is not seen: it goes on the form.
        .navigationDestination(isPresented: $historyOpen) {
          HistoryScreen(
            target: HistoryTarget(
              merchant: Transactions.merchantOf(t), type: t.amount.double < 0 ? .income : .expense,
              scope: ReportScope(date: .all)),
            categories: categories)
        }
      #endif
      .sheetPage()
      .listSectionSpacing(16)
      .contentMargins(.top, 0, for: .scrollContent)
      .navigationTitle(Transactions.merchantOf(t))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        // The name is in the heading below.
        ToolbarItem(placement: .principal) { Text("") }
        ToolbarItem(placement: .confirmationAction) {
          if !docked { Button("Done") {
            Task {
              await saveNotes()
              if !notes.isDirty { dismiss() }
            }
          } }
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

  #if os(macOS)
    /// The web's panel heading: what it was and how much, left-aligned, the link to the others like it, where it came
    /// from, and the original statement.
    private var head: some View {
      let t = transaction
      let merchant = Transactions.merchantOf(t)
      return Section {
        VStack(alignment: .leading, spacing: 10) {
          Text("TRANSACTION").font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(.mutedText)
          Text(merchant).font(.serif(28)).accessibilityAddTraits(.isHeader)
          SignedAmount(value: t.amount.double).font(.serif(46, relativeTo: .largeTitle))
          if let count {
            // A button, not a NavigationLink: a link in a form row draws a chevron at the far side.
            Button {
              historyOpen = true
            } label: {
              Text("View \(count.formatted()) transaction\(count == 1 ? "" : "s")").underline()
            }
            .buttonStyle(.plain)
            .font(.caption).foregroundStyle(.sage)
            .accessibilityIdentifier("history")
          }
          Text(
            [
              "\(t.accountName)\(t.accountMask.map { " (…\($0))" } ?? "")", t.institution,
              t.pending ? "Pending" : nil,
            ].compactMap { $0 }.joined(separator: " · ")
          )
          .font(.caption).foregroundStyle(.mutedText)
          if t.source == .manual {
            LabeledContent("Source", value: "Added by you").labeledContentStyle(SettingsRow())
          } else {
            LabeledContent("Original statement") {
              HStack(spacing: 6) {
                Text(t.name).fontWeight(.medium).lineLimit(1)
                Button("Copy original statement", systemImage: "doc.on.doc") { UIPasteboard.general.string = t.name }
                  .labelStyle(.iconOnly).buttonStyle(.borderless)
              }
            }
            .labeledContentStyle(SettingsRow())
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
        .clearRow()
      }
    }
  #else
  /// What it was, how much, when and where from.
  private var head: some View {
    let t = transaction
    return Section {
      VStack(spacing: 6) {
        EmojiCircle(emoji: t.category?.emoji ?? "•", large: true).padding(.bottom, 4)
        Text(Transactions.merchantOf(t)).font(.headline).multilineTextAlignment(.center)
          .accessibilityAddTraits(.isHeader)
        SignedAmount(value: t.amount.double).font(.serif(54, relativeTo: .largeTitle))
        Text("\(Transactions.weekdayDate(t.date.iso)) · \(t.accountName)\(t.accountMask.map { " (…\($0))" } ?? "")")
          .font(.footnote).foregroundStyle(.mutedText).multilineTextAlignment(.center)
        if t.pending { Badge(text: "Pending", kind: .warning) }
      }
      .frame(maxWidth: .infinity)
      .padding(.bottom, 8)
      .accessibilityElement(children: .combine)
      .clearRow()
    }
  }
  #endif

  @ViewBuilder private var activity: some View {
    let t = transaction
    if let i = t.investment {
      Section {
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
    }
  }

  /// Where it came from, and the others like it.
  private var more: some View {
    let t = transaction
    let merchant = Transactions.merchantOf(t)
    return Section {
      if let count {
        NavigationLink {
          // Money in opens the merchant as income, money out as spending.
          HistoryScreen(
            target: HistoryTarget(
              merchant: merchant, type: t.amount.double < 0 ? .income : .expense, scope: ReportScope(date: .all)),
            categories: categories)
        } label: {
          LabeledContent("\(merchant) history", value: count.formatted())
        }
        .accessibilityIdentifier("history")
      }
      LabeledContent("Institution", value: t.institution)
      if t.source == .manual {
        LabeledContent("Source", value: "Added by you")
      } else {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text("Original statement")
            Text(t.name).font(.footnote).foregroundStyle(.mutedText)
          }
          Spacer()
          Button("Copy original statement", systemImage: "doc.on.doc") { UIPasteboard.general.string = t.name }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
      }
    }
  }

  @ViewBuilder private var editable: some View {
    let t = transaction
    Section {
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
      if !t.pending && t.splits.isEmpty && t.activity != .investment && t.amount.value != 0 && !money.isPrivate {
        Button {
          splitting = true
        } label: {
          LabeledContent("Split") { Text("Add").foregroundStyle(.sage) }
        }
        .foregroundStyle(.textColor)
        .accessibilityLabel("Split")
      }
    } footer: {
      if t.activity == .investment {
        Text("Activity in a brokerage counts in Reports only once it has a category, yours or a rule's.")
      }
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
          .accessibilityLabel("Notes")
          .accessibilityIdentifier("notes")
          .onChange(of: notes.text) { _, text in
            if text.count > 2000 { notes.text = String(text.prefix(2000)) }
          }
      } else {
        LabeledContent("Notes", value: transaction.notes.isEmpty ? "—" : transaction.notes)
      }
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
