import MoneyrillKit
import SwiftUI

/// The parts of a split: each has its own amount, date, category and notes, and they must add up.
struct SplitEditorSheet: View {
  private static let maxParts = 20

  private struct Part: Identifiable {
    let id = UUID()
    var draft: DraftPart
  }

  @Environment(AppModel.self) private var model
  @Environment(\.money) private var money
  @Environment(\.dismiss) private var dismiss
  let transaction: MoneyrillKit.Transaction
  let categories: [MoneyrillKit.Category]
  let onSaved: (MoneyrillKit.Transaction) -> Void
  @State private var parts: [Part]
  @State private var count = 2
  @State private var spacing = DateSpacing.same
  @State private var busy = false
  @State private var error: String?
  @State private var removing = false

  private var total: Int? { Splits.totalCents("\(transaction.amount.value)") }
  private var lastDay: String { CalendarMath.addDays(CalendarMath.todayIso(), 365) }

  init(
    transaction: MoneyrillKit.Transaction, categories: [MoneyrillKit.Category],
    onSaved: @escaping (MoneyrillKit.Transaction) -> Void
  ) {
    self.transaction = transaction
    self.categories = categories
    self.onSaved = onSaved
    let category = transaction.category?.id
    let total = Splits.totalCents("\(transaction.amount.value)")
    let existing = transaction.splits.map {
      DraftPart(
        amount: Splits.formatCents(Int((abs($0.amount.double) * 100).rounded())), categoryID: $0.category.id,
        notes: $0.notes, date: $0.date?.iso)
    }
    let fresh = [
      DraftPart(amount: total.map { $0 == 0 ? "" : Splits.formatCents($0) } ?? "", categoryID: category),
      DraftPart(amount: "", categoryID: category),
    ]
    _parts = State(initialValue: (existing.isEmpty ? fresh : existing).map { Part(draft: $0) })
  }

  private var problem: String? {
    guard let total else { return nil }
    let drafts = parts.map(\.draft)
    return Splits.draftProblem(total, drafts)
      ?? (drafts.contains { ($0.date ?? "") > lastDay } ? "A part is dated more than a year ahead" : nil)
  }

  var body: some View {
    NavigationStack {
      Form {
        if money.isPrivate {
          Text("Turn off Private mode to split or edit a split.")
        } else if let total {
          editor(total)
        } else {
          Text("This amount is not a whole number of cents and cannot be split.")
        }
      }
      .sheetPage()
      .navigationTitle("Split")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }
            .disabled(busy || money.isPrivate || total == nil || problem != nil)
            .accessibilityIdentifier("saveSplit")
        }
      }
    }
    .tint(.sage)
  }

  @ViewBuilder private func editor(_ total: Int) -> some View {
    if let error { ErrorSection(message: error) }
    if !transaction.splits.isEmpty && !transaction.splitBalanced {
      Text("The bank changed this amount after it was split. Adjust the parts so they add up again.")
    }
    Section {
      Stepper("Split evenly into \(count)", value: $count, in: 2...Self.maxParts)
        .accessibilityIdentifier("partCount")
      Picker("Dates", selection: $spacing) {
        Text("All on the same day").tag(DateSpacing.same)
        Text("One per week").tag(DateSpacing.weekly)
        Text("One per month").tag(DateSpacing.monthly)
      }
      Button("Split evenly") { splitEvenly(total) }.disabled(count > total)
    } footer: {
      Text(problem ?? "All \(money.cash(Double(total) / 100)) is assigned")
        .foregroundStyle(problem == nil ? Color.positive : Color.warningText)
        .accessibilityIdentifier("splitStatus")
    }
    ForEach($parts) { $part in
      let number = (parts.firstIndex { $0.id == part.id } ?? 0) + 1
      Section("Part \(number)") {
        TextField("Amount", text: $part.draft.amount)
          .keyboardType(.decimalPad)
          .accessibilityLabel("Amount of part \(number)")
        DatePicker(
          "Date",
          selection: Binding(
            get: { dateOf(part.draft.date ?? transaction.date.iso) },
            set: {
              let day = CalendarMath.todayIso(now: $0)
              part.draft.date = day == transaction.date.iso ? nil : day
            }),
          in: ...dateOf(lastDay), displayedComponents: .date)
        if part.draft.date != nil { Button("Same as transaction") { part.draft.date = nil } }
        Picker("Category", selection: $part.draft.categoryID) {
          Text("Uncategorized").tag(Int?.none)
          ForEach(Transactions.groupCategories(categories), id: \.group) { group in
            Section(group.group) {
              ForEach(group.categories) { Text("\($0.emoji ?? "") \($0.name)").tag(Int?.some($0.id)) }
            }
          }
        }
        TextField("Notes for this part", text: $part.draft.notes)
        if parts.count > 2 {
          Button("Remove part \(number)", role: .destructive) { parts.removeAll { $0.id == part.id } }
        }
      }
    }
    Section {
      Button("Add part", systemImage: "plus") {
        let left = Splits.remainingCents(total, parts.map(\.draft))
        parts.append(
          Part(
            draft: DraftPart(
              amount: left > 0 ? Splits.formatCents(left) : "", categoryID: transaction.category?.id)))
      }
      .disabled(parts.count >= Self.maxParts)
      if !transaction.splits.isEmpty {
        Button("Remove split", role: .destructive) { removing = true }
          .disabled(busy)
          .confirmationDialog(
            "Remove the split? The transaction goes back to one category.", isPresented: $removing,
            titleVisibility: .visible
          ) {
            Button("Remove split", role: .destructive) {
              run { try await $0.removeSplits(transaction: transaction.id) }
            }
          }
      }
    }
  }

  /// Equal parts, keeping what was typed for the parts that remain.
  private func splitEvenly(_ total: Int) {
    let shares = Splits.evenShares(total, count)
    let dates = Splits.spreadDates(transaction.date.iso, count, spacing)
    let old = parts.map(\.draft)
    parts = shares.enumerated().map { index, cents in
      let kept = index < old.count ? old[index] : nil
      return Part(
        draft: DraftPart(
          amount: Splits.formatCents(cents),
          categoryID: kept?.categoryID ?? old.first?.categoryID ?? transaction.category?.id,
          notes: kept?.notes ?? "", date: spacing == .same ? kept?.date : dates[index]))
    }
  }

  private func save() {
    let body = Splits.splitBody("\(transaction.amount.value)", parts.map(\.draft))
    run { try await $0.setSplits(body, transaction: transaction.id) }
  }

  private func run(_ work: @escaping (APIClient) async throws -> MoneyrillKit.Transaction) {
    guard let client = model.client else { return }
    busy = true
    Task {
      do {
        onSaved(try await work(client))
        dismiss()
      } catch let failure as APIError where failure.signedOut {
        model.handle(failure)
      } catch {
        self.error = error.localizedDescription
        busy = false
      }
    }
  }
}
