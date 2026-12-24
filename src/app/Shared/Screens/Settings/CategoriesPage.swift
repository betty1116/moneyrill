import MoneyrillKit
import SwiftUI

/// Groups and categories under income, expenses and transfers.
struct CategoriesPage: View {
  private struct CategoryEdit: Identifiable {
    let category: MoneyrillKit.Category?
    let group: CategoryGroup
    var id: String { category.map { "c\($0.id)" } ?? "new in \(group.id)" }
  }

  private struct GroupEdit: Identifiable {
    let group: CategoryGroup?
    let type: CategoryType
    var id: String { group.map { "g\($0.id)" } ?? "new \(type.rawValue)" }
  }

  private static let types: [(type: CategoryType, label: String)] = [
    (.income, "Income"), (.expense, "Expenses"), (.transfer, "Transfers"),
  ]

  @Environment(AppModel.self) private var model
  @State private var list: CategoryList?
  @State private var error: String?
  @State private var category: CategoryEdit?
  @State private var group: GroupEdit?

  var body: some View {
    #if os(macOS)
      sheets(mac)
    #else
      sheets(phone)
    #endif
  }

  #if os(macOS)
    /// The web's card: each type with its groups as boxes of category rows.
    private var mac: some View {
      SettingsCards {
        SettingsCard(
          icon: "tag", title: "Categories",
          description:
            "Changes here apply everywhere in Moneyrill. Deleting a category sends its transactions back to their automatic category."
        ) {
          if let error { Fineprint(error) }
          if let list {
            ForEach(Self.types, id: \.type) { type, label in
              HStack(alignment: .firstTextBaseline) {
                Text(label).font(.headline)
                Spacer()
                Button("Create group") { group = GroupEdit(group: nil, type: type) }
                  .buttonStyle(.plain).font(.caption).underline().foregroundStyle(.sage)
              }
              .padding(.top, 26)
              .padding(.bottom, 10)
              ForEach(list.groups.filter { $0.type == type }) { box($0, list) }
            }
          }
        }
      }
    }

    private func box(_ item: CategoryGroup, _ list: CategoryList) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(item.name).font(.subheadline.weight(.semibold))
          Button("Edit") { group = GroupEdit(group: item, type: item.type) }
            .buttonStyle(.plain).font(.caption2).foregroundStyle(.mutedText)
            .accessibilityLabel("Edit group \(item.name)")
        }
        .padding(.horizontal, 6)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(.hairline).frame(height: 1) }
        .padding(.bottom, 2)
        ForEach(list.categories.filter { $0.groupID == item.id }) { row in
          Button {
            category = CategoryEdit(category: row, group: item)
          } label: {
            HStack(spacing: 12) {
              Text(row.emoji ?? "·").frame(width: 22)
              Text(row.name).foregroundStyle(.textColor)
              Spacer()
              Text("\(row.key == nil ? "Custom · " : "")\(row.transactionCount) used")
                .font(.caption2).foregroundStyle(.mutedText)
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(.surface, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        Button("Create category", systemImage: "plus") { category = CategoryEdit(category: nil, group: item) }
          .padding(.top, 4)
      }
      .padding(.horizontal, 10)
      .padding(.bottom, 10)
      .background(Color.mutedSurface.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
      .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.hairline) }
      .padding(.bottom, 14)
    }
  #endif

  private func sheets(_ content: some View) -> some View {
    content
      .task(id: model.loaded) { await load() }
      .sheet(item: $category) { edit in
        CategoryForm(
          category: edit.category, group: edit.group, groups: list?.groups.filter { $0.type == edit.group.type } ?? [])
      }
      .sheet(item: $group) { edit in
        GroupForm(
          group: edit.group, type: edit.type,
          empty: !(list?.categories.contains { $0.groupID == edit.group?.id } ?? false))
      }
  }

  private var phone: some View {
    List {
      if let error { ErrorSection(message: error) }
      if let list {
        ForEach(Self.types, id: \.type) { type, label in
          Section {
            Button("Create group", systemImage: "folder.badge.plus") { group = GroupEdit(group: nil, type: type) }
          } header: {
            Text(label).font(.headline).foregroundStyle(.textColor).textCase(nil)
          }
          ForEach(list.groups.filter { $0.type == type }) { section($0, list) }
        }
      }
    }
    .settingsStyle("Categories")
  }

  private func section(_ item: CategoryGroup, _ list: CategoryList) -> some View {
    Section {
      ForEach(list.categories.filter { $0.groupID == item.id }) { row in
        Button {
          category = CategoryEdit(category: row, group: item)
        } label: {
          HStack {
            Text(row.emoji ?? "·").frame(width: 28)
            Text(row.name).foregroundStyle(.textColor)
            Spacer()
            Text("\(row.key == nil ? "Custom · " : "")\(row.transactionCount) used")
              .font(.caption2)
              .foregroundStyle(.mutedText)
          }
        }
      }
      Button("Create category", systemImage: "plus") { category = CategoryEdit(category: nil, group: item) }
    } header: {
      HStack {
        Text(item.name)
        Spacer()
        Button("Edit") { group = GroupEdit(group: item, type: item.type) }
          .accessibilityLabel("Edit group \(item.name)")
      }
      .textCase(nil)
    }
  }

  private func load() async {
    guard let client = model.client else { return }
    do {
      list = try await client.categories()
      error = nil
    } catch {
      model.handle(error)
      self.error = error.localizedDescription
    }
  }
}

private struct CategoryForm: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let category: MoneyrillKit.Category?
  let groups: [CategoryGroup]
  @State private var name: String
  @State private var emoji: String
  @State private var groupID: Int
  @State private var confirming = false
  @State private var busy = false

  init(category: MoneyrillKit.Category?, group: CategoryGroup, groups: [CategoryGroup]) {
    self.category = category
    self.groups = groups
    _name = State(initialValue: category?.name ?? "")
    _emoji = State(initialValue: category?.emoji ?? "")
    _groupID = State(initialValue: category?.groupID ?? group.id)
  }

  var body: some View {
    NavigationStack {
      Form {
        if let error = model.error { ErrorSection(message: error) }
        Section {
          TextField("Category name", text: $name).accessibilityIdentifier("categoryName")
          TextField("Icon (an emoji)", text: $emoji)
            // The last emoji typed replaces the one before.
            .onChange(of: emoji) { _, text in
              if text.count > 1, let last = text.last { emoji = String(last) }
            }
          Picker("Group", selection: $groupID) {
            ForEach(groups) { Text($0.name).tag($0.id) }
          }
        }
        ForEach(EmojiSuggestions.tabs, id: \.label) { tab in
          Section(tab.label) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 6) {
              ForEach(tab.emojis.split(separator: " ").map(String.init), id: \.self) { option in
                Button(option) { emoji = option }
                  .font(.title2)
                  .frame(minWidth: 44, minHeight: 44)
                  .background(option == emoji ? Color.sage.opacity(0.25) : .clear, in: Circle())
                  .buttonStyle(.plain)
              }
            }
          }
        }
        if let category, category.key != "uncategorized" {
          Section {
            Button("Delete category", role: .destructive) { confirming = true }
              .confirmationDialog(SettingsText.deleteCategory(category), isPresented: $confirming, titleVisibility: .visible)
            {
              Button("Delete", role: .destructive) {
                run("Category deleted") { try await $0.deleteCategory(category.id) }
              }
            }
          }
        }
      }
      .settingsStyle(category == nil ? "Create category" : "Edit category")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let id = category?.id
            let (name, emoji, groupID) = (name, emoji, groupID)
            run("Category saved") {
              if let id {
                try await $0.updateCategory(id, name: name, groupID: groupID, emoji: emoji)
              } else {
                _ = try await $0.createCategory(name: name, groupID: groupID, emoji: emoji)
              }
            }
          }
          .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        }
      }
    }
    .tint(.sage)
    .onAppear { model.error = nil }
  }

  private func run(_ done: String, _ work: @escaping (APIClient) async throws -> Void) {
    busy = true
    Task {
      if await model.perform(done, work) { dismiss() }
      busy = false
    }
  }
}

private struct GroupForm: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let group: CategoryGroup?
  let type: CategoryType
  let empty: Bool
  @State private var name: String
  @State private var confirming = false
  @State private var busy = false

  init(group: CategoryGroup?, type: CategoryType, empty: Bool) {
    self.group = group
    self.type = type
    self.empty = empty
    _name = State(initialValue: group?.name ?? "")
  }

  var body: some View {
    NavigationStack {
      Form {
        if let error = model.error { ErrorSection(message: error) }
        Section {
          TextField("Group name", text: $name).accessibilityIdentifier("groupName")
        }
        if let group {
          Section {
            Button("Delete group", role: .destructive) { confirming = true }
              .disabled(!empty)
              .confirmationDialog(
                "Delete the group \"\(group.name)\"?", isPresented: $confirming, titleVisibility: .visible
              ) {
                Button("Delete", role: .destructive) {
                  run("Group deleted") { try await $0.deleteCategoryGroup(group.id) }
                }
              }
          } footer: {
            if !empty { Text("Move or delete its categories first.") }
          }
        }
      }
      .settingsStyle(group == nil ? "Create group" : "Edit group")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let (id, name, type) = (group?.id, name, type)
            run("Group saved") {
              if let id {
                try await $0.renameCategoryGroup(id, name: name)
              } else {
                _ = try await $0.createCategoryGroup(name: name, type: type)
              }
            }
          }
          .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        }
      }
    }
    .tint(.sage)
    .presentationDetents([.medium, .large])
    .onAppear { model.error = nil }
  }

  private func run(_ done: String, _ work: @escaping (APIClient) async throws -> Void) {
    busy = true
    Task {
      if await model.perform(done, work) { dismiss() }
      busy = false
    }
  }
}
