import MoneyrillKit
import SwiftUI

/// Rules in the order they apply; the last match wins.
struct RulesPage: View {
  private struct Editing: Identifiable {
    let rule: Rule?
    var id: Int { rule?.id ?? -1 }
  }

  @Environment(AppModel.self) private var model
  @State private var rules: [Rule] = []
  @State private var categories: [MoneyrillKit.Category] = []
  @State private var loaded = false
  @State private var error: String?
  @State private var search = ""
  @State private var editing: Editing?

  private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

  private var shown: [Rule] {
    if !searching { return rules }
    let term = search.trimmingCharacters(in: .whitespaces)
    return rules.filter { matches($0, term) }
  }

  private func matches(_ rule: Rule, _ term: String) -> Bool {
    let words: [String] = lines(rule) + [rule.category.name]
    return words.joined(separator: " ").localizedCaseInsensitiveContains(term)
  }

  var body: some View {
    #if os(macOS)
      mac
        .task { await load() }
        #if DEBUG
          // Development only: MONEYRILL_OPEN_SHEET=newRule opens the rule editor on a new rule.
          .task {
            if ProcessInfo.processInfo.environment["MONEYRILL_OPEN_SHEET"] == "newRule" {
              try? await Task.sleep(for: .seconds(3))
              editing = Editing(rule: nil)
            }
          }
        #endif
        .sheet(item: $editing, onDismiss: { Task { await load() } }) { edit in
          RuleEditor(rule: edit.rule, categories: categories)
        }
    #else
      phone
    #endif
  }

  #if os(macOS)
    /// The web's card: the count, the search and Create rule on one line, then the rules in order. Right-click a
    /// rule to move it up or down.
    private var mac: some View {
      SettingsCards {
        SettingsCard(
          icon: "line.3.horizontal.decrease", title: "Rules",
          description:
            "Rules put transactions in the right category as they arrive. If several rules match, they apply in the order listed here (top to bottom) and the last match wins. Your own category choice always wins over a rule."
        ) {
          if let error { Text(error).font(.caption).foregroundStyle(.negative) }
          HStack(spacing: 10) {
            Text("\(rules.count) rule\(rules.count == 1 ? "" : "s")").font(.caption.weight(.semibold))
            Spacer()
            TextField("Search", text: $search).frame(width: 180)
            Button("Create rule", systemImage: "plus") { editing = Editing(rule: nil) }.buttonStyle(.settingsPrimary)
          }
          .padding(.bottom, 12)
          if loaded && rules.isEmpty {
            Text("No rules yet. Create one, or change a transaction's category and make a rule from it.")
              .font(.caption).foregroundStyle(.mutedText)
          }
          ForEach(shown) { (rule: Rule) in
            row(rule)
              .buttonStyle(.plain)
              .padding(.vertical, 12)
              .overlay(alignment: .top) { Rectangle().fill(.hairline).frame(height: 1) }
              .contextMenu {
                if let index = rules.firstIndex(where: { $0.id == rule.id }), !searching {
                  Button("Move up") { move(from: [index], to: index - 1) }.disabled(index == 0)
                  Button("Move down") { move(from: [index], to: index + 2) }.disabled(index == rules.count - 1)
                }
              }
          }
        }
      }
    }
  #endif

  private var phone: some View {
    List {
      if let error { ErrorSection(message: error) }
      Section {
        if loaded && rules.isEmpty {
          Text("No rules yet. Create one here.").font(.caption).foregroundStyle(.mutedText)
        }
        ForEach(shown) { (rule: Rule) in row(rule) }
          .onMove(perform: reorder)
      } header: {
        Text("\(rules.count) rule\(rules.count == 1 ? "" : "s")")
      } footer: {
        Text(
          "Rules put transactions in the right category as they arrive. If several rules match, they apply from top to bottom and the last match wins. Your own category choice always wins over a rule."
        )
      }
    }
    .settingsStyle("Rules")
    #if os(iOS)
      .searchable(text: $search, prompt: "Search rules")
      .toolbar {
        EditButton()
        Button("Create rule", systemImage: "plus") { editing = Editing(rule: nil) }
      }
    #endif
    .task { await load() }
    .sheet(item: $editing, onDismiss: { Task { await load() } }) { edit in
      RuleEditor(rule: edit.rule, categories: categories)
    }
  }

  private func row(_ rule: Rule) -> some View {
    Button {
      editing = Editing(rule: rule)
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(lines(rule), id: \.self) { Text("If \($0)") }
        Text("Recategorize to \(rule.category.emoji ?? "") \(rule.category.name)").fontWeight(.medium)
        Text(SettingsText.ruleApplied(rule)).font(.caption2.italic()).foregroundStyle(.mutedText)
      }
      .font(.subheadline)
      .foregroundStyle(.textColor)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityIdentifier("rule")
  }

  private func lines(_ rule: Rule) -> [String] {
    Rules.describeConditions(
      rule.conditions,
      category: { id in categories.first { $0.id == id }?.name ?? "a deleted category" },
      account: { id in model.overview?.accounts.first { $0.id == id }?.name ?? "an unknown account" })
  }

  /// Not while searching: the rows shown are not the whole order.
  private var reorder: ((IndexSet, Int) -> Void)? {
    searching ? nil : { move(from: $0, to: $1) }
  }

  private func move(from source: IndexSet, to destination: Int) {
    var next = rules
    next.move(fromOffsets: source, toOffset: destination)
    rules = next
    Task {
      do {
        if let saved = try await model.client?.reorderRules(next.map(\.id)) { rules = saved.rules }
      } catch {
        model.handle(error)
        await load()
        self.error = error.localizedDescription
      }
    }
  }

  private func load() async {
    guard let client = model.client else { return }
    do {
      categories = try await client.categories().categories
      rules = try await client.rules().rules
      error = nil
      loaded = true
    } catch {
      model.handle(error)
      self.error = error.localizedDescription
    }
  }
}
