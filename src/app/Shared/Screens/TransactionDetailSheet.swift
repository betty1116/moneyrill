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
  #if os(macOS)
    @Environment(\.dismissPanel) private var dismissPanel
    @State private var choosingDate = false
  #endif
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
    #if os(macOS)
      panel
    #else
      sheet
    #endif
  }

  #if os(iOS)
  private var sheet: some View {
    let t = transaction
    return NavigationStack {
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
          more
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
      CategorySheet(categories: categories, transaction: t) { setCategory($0) }
    }
    .sheet(isPresented: $splitting) {
      SplitEditorSheet(transaction: t, categories: categories) { apply($0) }
    }
    // Home and the headings read these figures.
    .onDisappear { if changed { Task { await model.load() } } }
    .task { await countOthers() }
  }
  #endif

  private func countOthers() async {
    guard transaction.activity != .investment, let client = model.client else { return }
    var filter = TransactionFilter()
    filter.merchant = Transactions.merchantOf(transaction)
    filter.limit = 1
    count = try? await client.transactions(filter).total
  }

  #if os(macOS)
    /// The web's detail: the figures, then each field labelled above its control. Shown in a drawer or docked.
    private var panel: some View {
      let t = transaction
      return ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          heading
          if let error { Text(error).font(.caption).foregroundStyle(.negative) }
          facts
          if t.source == .manual && !t.pending { ManualFields(transaction: t) { await save($0) } }
          if t.pending { note("This transaction is pending, so it can't be edited until it posts.") }
          dateField
          categoryField
          if t.activity == .investment {
            note("Activity in a brokerage counts in Reports only once it has a category, yours or a rule's.")
          }
          notesField
          if t.source == .manual {
            Button("Delete transaction", role: .destructive) { deleting = true }
              .buttonStyle(DialogButtonStyle()).foregroundStyle(.negative)
              .confirmationDialog(
                "Delete \"\(t.name)\"? This cannot be undone.", isPresented: $deleting, titleVisibility: .visible
              ) {
                Button("Delete", role: .destructive) { Task { await delete() } }
              }
          }
        }
        .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
      .foregroundStyle(.textColor)
      .tint(.sage)
      .onChange(of: writing) { _, focused in
        if !focused { Task { await saveNotes() } }
      }
      .sheet(isPresented: $splitting) {
        SplitEditorSheet(transaction: t, categories: categories) { apply($0) }
      }
      .onDisappear { leave() }
      .task { await countOthers() }
    }

    /// Closing the panel while still typing: a click outside does not end the typing first, so save what is there.
    private func leave() {
      let unsaved = notes.isDirty && notes.failure == nil ? notes.text : nil
      guard changed || unsaved != nil, let client = model.client else { return }
      Task {
        if let unsaved {
          do {
            onSaved(try await client.updateTransaction(transaction.id, TransactionChange(notes: unsaved)))
          } catch {
            model.handle(error)
            return
          }
        }
        await model.load()
      }
    }

    private var heading: some View {
      let t = transaction
      return VStack(alignment: .leading, spacing: 10) {
        Text("TRANSACTION").font(.caption2.weight(.semibold)).tracking(1.6).foregroundStyle(.mutedText)
        Text(Transactions.merchantOf(t)).font(.serif(28)).accessibilityAddTraits(.isHeader)
        SignedAmount(value: t.amount.double).font(.serif(50, relativeTo: .largeTitle))
        if let count {
          link("View \(count.formatted()) transaction\(count == 1 ? "" : "s")") { showHistory() }
            .accessibilityIdentifier("history")
        }
        Text(
          ["\(t.accountName)\(t.accountMask.map { " (…\($0))" } ?? "")", t.institution, t.pending ? "Pending" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        )
        .font(.caption).foregroundStyle(.mutedText)
      }
    }

    /// The merchant's history is a page of Reports, so the panel closes. Money in opens it as income.
    private func showHistory() {
      let target = HistoryTarget(
        merchant: Transactions.merchantOf(transaction), type: transaction.amount.double < 0 ? .income : .expense,
        scope: ReportScope(date: .all))
      dismissPanel()
      model.tab = .reports
      model.historyTarget = target
    }

    private var facts: some View {
      VStack(alignment: .leading, spacing: 10) {
        activity
        if transaction.source == .manual {
          LabeledContent("Source", value: "Added by you")
        } else {
          LabeledContent("Original statement") {
            HStack(spacing: 6) {
              Text(transaction.name).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.trailing)
              Button { UIPasteboard.general.string = transaction.name } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.plain).foregroundStyle(.mutedText)
                .accessibilityLabel("Copy original statement")
            }
          }
        }
      }
      .labeledContentStyle(SettingsRow())
    }

    @ViewBuilder private var dateField: some View {
      let t = transaction
      field("Date") {
        if TransactionText.canEditDate(t) {
          Button { choosingDate = true } label: {
            HStack {
              Text(Transactions.longDate(t.date.iso))
              Spacer()
              Image(systemName: "calendar").foregroundStyle(.mutedText)
            }
            .boxed()
          }
          .buttonStyle(.plain)
          .popover(isPresented: $choosingDate, arrowEdge: .bottom) {
            DatePicker(
              "Date",
              selection: Binding(
                get: { dateOf(t.date.iso) },
                set: { value in
                  choosingDate = false
                  setDate(value)
                }),
              in: ...dateOf(CalendarMath.addDays(CalendarMath.todayIso(), 365)), displayedComponents: .date
            )
            .datePickerStyle(.graphical).labelsHidden().padding(14)
          }
          .accessibilityLabel("Date, \(Transactions.longDate(t.date.iso))")
        } else {
          Text(Transactions.longDate(t.date.iso)).font(.system(size: 13))
        }
      }
      if !t.pending && t.userDate != nil {
        link("Reset to bank date (\(t.providerDate.iso))") { resetDate() }
      }
    }

    @ViewBuilder private var categoryField: some View {
      let t = transaction
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Text("Category").font(.caption).foregroundStyle(.mutedText)
          Spacer()
          if canSplit { link("Split") { splitting = true } }
          if !t.splits.isEmpty && !t.pending && !money.isPrivate { link("Edit split") { splitting = true } }
        }
        if !t.splits.isEmpty {
          HStack(spacing: 8) {
            Text("Split into \(t.splits.count) parts").font(.system(size: 13, weight: .semibold))
            if !t.splitBalanced { Badge(text: "Amount changed", kind: .warning) }
          }
          ForEach(t.splits) { part in
            HStack {
              Text("\(part.category.emoji ?? "") \(part.category.name)")
              if !part.notes.isEmpty { Text(part.notes).foregroundStyle(.mutedText).lineLimit(1) }
              Spacer()
              SignedAmount(value: part.amount.double)
            }
            .font(.caption)
          }
        } else if TransactionText.canEditCategory(t) {
          Menu {
            Button(automatic) { setCategory(nil) }
            ForEach(Transactions.groupCategories(categories), id: \.group) { group in
              Section(group.group) {
                ForEach(group.categories) { category in
                  Button("\(category.emoji ?? "") \(category.name)") { setCategory(category.id) }
                }
              }
            }
          } label: {
            HStack {
              Text(t.categorySource == .user ? "\(t.category?.emoji ?? "") \(t.category?.name ?? "")" : automatic)
              Spacer()
              Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(.mutedText)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 14).frame(height: 38)
            .background(Color.mutedSurface, in: Capsule())
            .contentShape(Capsule())
          }
          .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
          .accessibilityIdentifier("category")
        } else {
          Text(t.category.map { "\($0.emoji ?? "") \($0.name)" } ?? "—").font(.system(size: 13))
        }
      }
    }

    private var automatic: String {
      // "Auto" is the choice; the automatic category itself is known only while it is in use.
      transaction.categorySource == .user ? "Auto" : TransactionText.automaticCategory(transaction)
    }

    @ViewBuilder private var notesField: some View {
      if TransactionText.canEditNotes(transaction) {
        field("Notes") {
          TextField(
            "Notes", text: $notes.text, prompt: Text("Add notes to this transaction…").foregroundStyle(.mutedText),
            axis: .vertical
          )
            .textFieldStyle(.plain)
            .lineLimit(4...8)
            .focused($writing)
            .boxed()
            .accessibilityLabel("Notes")
            .accessibilityIdentifier("notes")
            .onChange(of: notes.text) { _, text in
              if text.count > 2000 { notes.text = String(text.prefix(2000)) }
            }
        }
        Text(notes.status).font(.caption2).foregroundStyle(notes.failure == nil ? Color.mutedText : Color.negative)
      } else {
        field("Notes") { Text(transaction.notes.isEmpty ? "—" : transaction.notes).font(.system(size: 13)) }
      }
    }

    private func field(_ label: String, @ViewBuilder _ control: () -> some View) -> some View {
      VStack(alignment: .leading, spacing: 7) {
        Text(label).font(.caption).foregroundStyle(.mutedText)
        control()
      }
    }

    private func note(_ text: String) -> some View {
      Text(text).font(.caption).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
      Button(action: action) { Text(title).underline() }
        .buttonStyle(.plain).font(.caption).foregroundStyle(.sage)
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

  #if os(iOS)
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
            set: { setDate($0) }), // not `set: setDate`: it crashes the compiler of Xcode 26.6
          in: ...dateOf(CalendarMath.addDays(CalendarMath.todayIso(), 365)), displayedComponents: .date)
      } else {
        LabeledContent("Date", value: Transactions.longDate(t.date.iso))
      }
      if !t.pending && t.userDate != nil {
        Button("Reset to bank date (\(t.providerDate.iso))") { resetDate() }
      }
      if canSplit {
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

  #endif

  private var canSplit: Bool {
    let t = transaction
    return !t.pending && t.splits.isEmpty && t.activity != .investment && t.amount.value != 0 && !money.isPrivate
  }

  private func setDate(_ value: Date) {
    guard let day = Day(CalendarMath.todayIso(now: value)), day != transaction.date else { return }
    var change = TransactionChange()
    change.date = .set(day)
    Task { await save(change) }
  }

  private func resetDate() {
    var change = TransactionChange()
    change.date = .clear
    Task { await save(change) }
  }

  private func setCategory(_ id: Int?) {
    var change = TransactionChange()
    change.categoryID = id.map { .set($0) } ?? .clear
    Task { await save(change) }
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
      #if os(macOS)
        dismissPanel()
      #else
        dismiss()
      #endif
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

#if os(macOS)
  extension View {
    /// The web's input box: the page's colour, a thin edge.
    fileprivate func boxed() -> some View {
      font(.system(size: 13))
        .padding(.horizontal, 12).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.hairline) }
        .contentShape(Rectangle())
    }
  }
#endif
