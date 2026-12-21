import MoneyrillKit
import SwiftUI

/// One rule: what must match, the category to set, and what it would change before it is saved.
struct RuleEditor: View {
  private struct Key: Equatable {
    let conditions: RuleConditions
    let category: Int
  }

  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.money) private var money
  let rule: Rule?
  let categories: [MoneyrillKit.Category]
  @State private var draft: RuleDraft
  @State private var showingPreview = false
  @State private var preview: RulePreview?
  @State private var apply = false
  @State private var busy = false
  @State private var deleting = false
  @State private var error: String?

  init(rule: Rule?, categories: [MoneyrillKit.Category]) {
    self.rule = rule
    self.categories = categories
    _draft = State(initialValue: rule.map(RuleDraft.of) ?? RuleDraft())
  }

  private var built: RuleBodyResult { Rules.bodyOf(draft) }
  private var key: Key? {
    if case .body(let conditions, let category) = built { Key(conditions: conditions, category: category) } else { nil }
  }
  private var problem: String? {
    if case .problem(let text) = built { text } else { nil }
  }

  var body: some View {
    #if os(macOS)
      wide
    #else
      form
    #endif
  }

  #if os(macOS)
    /// The web's editor: Settings and Preview as tabs, the criteria on the left and the update on the right, then
    /// whether to update existing transactions.
    private var wide: some View {
      NavigationStack {
        VStack(alignment: .leading, spacing: 0) {
          if let error { Text(error).font(.caption).foregroundStyle(.negative).padding(.horizontal, 20) }
          Picker("View", selection: $showingPreview) {
            Text("Settings").tag(false)
            Text("Preview changes \(preview?.total ?? 0)").tag(true)
          }
          .pickerStyle(.segmented).labelsHidden().fixedSize()
          .padding(.horizontal, 20).padding(.top, 12)
          if showingPreview {
            Form { changes }.settingsStyle(rule == nil ? "Create rule" : "Edit rule")
          } else {
            HStack(alignment: .top, spacing: 0) {
              Form {
                Section {} header: { Text("If transaction matches criteria…") }
                criteria
              }
              .settingsStyle(rule == nil ? "Create rule" : "Edit rule")
              Form { update }.settingsStyle(rule == nil ? "Create rule" : "Edit rule")
            }
          }
          Divider().overlay(Color.hairline)
          HStack(spacing: 12) {
            Toggle("Update existing transactions", isOn: $apply).toggleStyle(.checkbox)
            Spacer()
            Text(preview.map { Rules.matchSummary(matching: $0.matching, skipped: $0.skipped) } ?? problem ?? "")
              .font(.caption).foregroundStyle(.mutedText)
            if rule != nil {
              Button("Delete rule", role: .destructive) { deleting = true }
                .confirmationDialog("Delete this rule?", isPresented: $deleting, titleVisibility: .visible) {
                  Button("Delete and restore automatic categories", role: .destructive) { remove(revert: true) }
                  Button("Delete and keep the categories", role: .destructive) { remove(revert: false) }
                }
            }
          }
          .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(.page)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(key == nil || busy) }
        }
        .task(id: key) { await loadPreview() }
      }
      .frame(minWidth: 820, idealWidth: 860, minHeight: 600, idealHeight: 640)
      .tint(.sage)
    }
  #endif

  private func loadPreview() async {
    guard let key else {
      preview = nil
      return
    }
    // A short pause, so typing does not ask on every letter.
    try? await Task.sleep(for: .milliseconds(300))
    if Task.isCancelled { return }
    let found = try? await model.client?.previewRule(key.conditions, categoryID: key.category, ruleID: rule?.id)
    if !Task.isCancelled { preview = found }
  }

  private var form: some View {
    NavigationStack {
      Form {
        if let error { ErrorSection(message: error) }
        Picker("View", selection: $showingPreview) {
          Text("Settings").tag(false)
          Text("Preview changes \(preview?.total ?? 0)").tag(true)
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
        if showingPreview { changes } else { conditions }
        Section {
          Toggle("Update existing transactions", isOn: $apply)
        } footer: {
          Text(
            preview.map { Rules.matchSummary(matching: $0.matching, skipped: $0.skipped) } ?? problem ?? "")
        }
        if rule != nil {
          Section {
            Button("Delete rule", role: .destructive) { deleting = true }
              .confirmationDialog("Delete this rule?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete and restore automatic categories", role: .destructive) { remove(revert: true) }
                Button("Delete and keep the categories", role: .destructive) { remove(revert: false) }
              }
          }
        }
      }
      .settingsStyle(rule == nil ? "Create rule" : "Edit rule")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(key == nil || busy) }
      }
      .task(id: key) { await loadPreview() }
    }
    .tint(.sage)
  }

  @ViewBuilder private var changes: some View {
    Section {
      if let preview {
        if preview.total == 0 {
          Text("No changes. This rule would not change any existing transaction.")
        }
        ForEach(preview.changes) { change in
          VStack(alignment: .leading, spacing: 2) {
            HStack {
              Text(change.merchant).lineLimit(1)
              Spacer()
              SignedAmount(value: change.amount.double)
            }
            Text(
              "\(change.date.iso) · \(change.from.emoji ?? "") \(change.from.name) → \(change.to.emoji ?? "") \(change.to.name)"
            )
            .font(.caption)
            .foregroundStyle(.mutedText)
          }
        }
        if preview.total > preview.changes.count {
          Text("…and \(preview.total - preview.changes.count) more.").font(.caption)
        }
      } else {
        Text(problem ?? "Loading…").foregroundStyle(.mutedText)
      }
    }
  }

  @ViewBuilder private var conditions: some View {
    criteria
    update
  }

  @ViewBuilder private var criteria: some View {
    TextConditionSection(
      title: "Merchant name", prompt: "e.g. costco", on: $draft.merchantOn, op: $draft.merchantOp,
      values: $draft.merchantValues)
    TextConditionSection(
      title: "Original statement", prompt: "e.g. PAYROLL", on: $draft.statementOn, op: $draft.statementOp,
      values: $draft.statementValues)
    Section {
      Toggle("Amount", isOn: $draft.amountOn)
      if draft.amountOn {
        Picker("Debit or credit", selection: $draft.direction) {
          Text("Debit").tag(AmountDirection.debit)
          Text("Credit").tag(AmountDirection.credit)
        }
        Picker("Comparison", selection: $draft.amountOp) {
          ForEach(Rules.amountOperators, id: \.op) { Text($0.label).tag($0.op) }
        }
        TextField("Amount", text: $draft.amount).keyboardType(.decimalPad)
        if draft.amountOp == .between {
          TextField("Upper amount", text: $draft.amount2).keyboardType(.decimalPad)
        }
      }
    }
    Section {
      Toggle("Categories", isOn: $draft.categoriesOn)
      if draft.categoriesOn {
        NavigationLink {
          ChecklistPage(
            title: "Categories",
            options: categories.map { (value: $0.id, label: "\($0.emoji ?? "") \($0.name)") },
            chosen: $draft.categories)
        } label: {
          LabeledContent("Chosen", value: "\(draft.categories.count)")
        }
      }
    }
    Section {
      Toggle("Accounts", isOn: $draft.accountsOn)
      if draft.accountsOn {
        NavigationLink {
          ChecklistPage(
            title: "Accounts",
            options: Rules.ruleAccounts(model.overview?.accounts ?? []).map {
              (value: $0.id, label: $0.name + ($0.mask.map { " ···\($0)" } ?? ""))
            },
            chosen: $draft.accounts)
        } label: {
          LabeledContent("Chosen", value: "\(draft.accounts.count)")
        }
      }
    }
  }

  private var update: some View {
    Section {
      Picker("Category to apply", selection: $draft.categoryId) {
        Text("Choose a category").tag(Int?.none)
        ForEach(categories) { Text("\($0.emoji ?? "") \($0.name)").tag(Int?.some($0.id)) }
      }
      .pickerStyle(.navigationLink)
    } header: {
      Text("Then update the category")
    } footer: {
      Text(
        "A rule never changes a transaction you categorised yourself, a split one or one you added. Brokerage activity has no merchant: its name is matched as both merchant name and original statement."
      )
    }
  }

  private func save() {
    guard let key else { return }
    let (id, apply) = (rule?.id, apply)
    run("Rule saved") {
      if let id {
        _ = try await $0.updateRule(id, key.conditions, categoryID: key.category, apply: apply)
      } else {
        _ = try await $0.createRule(key.conditions, categoryID: key.category, apply: apply)
      }
    }
  }

  private func remove(revert: Bool) {
    guard let id = rule?.id else { return }
    run("Rule deleted") { _ = try await $0.deleteRule(id, revert: revert) }
  }

  private func run(_ done: String, _ work: @escaping (APIClient) async throws -> Void) {
    busy = true
    Task {
      model.error = nil
      if await model.perform(done, work) {
        dismiss()
      } else {
        error = model.error
      }
      busy = false
    }
  }
}

private struct TextConditionSection: View {
  let title: String
  let prompt: String
  @Binding var on: Bool
  @Binding var op: TextOperator
  @Binding var values: [String]

  var body: some View {
    Section {
      Toggle(title, isOn: $on)
      if on {
        Picker("Match", selection: $op) {
          ForEach(Rules.textOperators, id: \.op) { Text($0.label).tag($0.op) }
        }
        ForEach(values.indices, id: \.self) { index in
          TextField(
            prompt,
            text: Binding(
              get: { values.indices.contains(index) ? values[index] : "" },
              set: { if values.indices.contains(index) { values[index] = String($0.prefix(200)) } })
          )
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityLabel("\(title) text \(index + 1)")
          .deleteDisabled(values.count == 1)
        }
        .onDelete { values.remove(atOffsets: $0) }
        if values.count < 20 { Button("Or another", systemImage: "plus") { values.append("") } }
      }
    }
  }
}

private struct ChecklistPage<Value: Hashable>: View {
  let title: String
  let options: [(value: Value, label: String)]
  @Binding var chosen: [Value]

  var body: some View {
    List(options, id: \.value) { option in
      Button {
        if let at = chosen.firstIndex(of: option.value) {
          chosen.remove(at: at)
        } else {
          chosen.append(option.value)
        }
      } label: {
        HStack {
          Text(option.label).foregroundStyle(.textColor)
          Spacer()
          if chosen.contains(option.value) { Image(systemName: "checkmark") }
        }
      }
      .accessibilityAddTraits(chosen.contains(option.value) ? .isSelected : [])
    }
    .settingsStyle(title)
  }
}
