import MoneyrillKit
import SwiftUI

/// The picker in a sheet of its own, so its search field and keyboard close with it.
struct CategorySheet: View {
  @Environment(\.dismiss) private var dismiss
  let categories: [MoneyrillKit.Category]
  let transaction: MoneyrillKit.Transaction
  let pick: (Int?) -> Void

  var body: some View {
    NavigationStack {
      CategoryPicker(categories: categories, transaction: transaction) { id in
        pick(id)
        dismiss()
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
    }
    .tint(.sage)
  }
}

/// The automatic choice, then every category by group. Picking one applies it.
struct CategoryPicker: View {
  let categories: [MoneyrillKit.Category]
  let transaction: MoneyrillKit.Transaction
  let pick: (Int?) -> Void
  @State private var search = ""

  private var chosen: Int? { transaction.categorySource == .user ? transaction.category?.id : nil }

  var body: some View {
    let found = categories.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    List {
      if search.isEmpty { choice(TransactionText.automaticCategory(transaction), id: nil) }
      ForEach(Transactions.groupCategories(found), id: \.group) { group in
        Section(group.group) {
          ForEach(group.categories) { choice("\($0.emoji ?? "") \($0.name)", id: $0.id) }
        }
      }
    }
    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a category")
    .sheetPage()
    .navigationTitle("Category")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func choice(_ label: String, id: Int?) -> some View {
    Button {
      pick(id)
    } label: {
      HStack {
        Text(label).foregroundStyle(.textColor)
        Spacer()
        if chosen == id { Image(systemName: "checkmark") }
      }
    }
  }
}
