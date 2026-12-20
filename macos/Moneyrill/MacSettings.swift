import MoneyrillKit
import SwiftUI

/// The iPhone app's settings pages, laid out for a Mac window: the list of pages on the left, the page on the right, and
/// who and what this is (server, version, sign out) under the list. (The iPhone shows the same pages as a sheet.)
struct MacSettings: View {
  @Environment(AppModel.self) private var model

  enum Page: String, CaseIterable, Identifiable {
    case connections = "Connections", data = "Data", categories = "Categories", rules = "Rules"
    case sync = "Sync", display = "Display", signIn = "Sign-in"
    var id: String { rawValue }
    var icon: String {
      switch self {
      case .connections: "building.columns"
      case .data: "externaldrive"
      case .categories: "square.on.circle"
      case .rules: "line.3.horizontal.decrease"
      case .sync: "arrow.triangle.2.circlepath"
      case .display: "rectangle.grid.1x2"
      case .signIn: "key"
      }
    }
  }

  @State private var page: Page = .connections

  var body: some View {
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        List(Page.allCases, selection: $page) { item in
          Label(item.rawValue, systemImage: item.icon).tag(item)
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        Divider()
        VStack(alignment: .leading, spacing: 6) {
          LabeledContent("Server", value: model.serverOrigin ?? "").lineLimit(1).truncationMode(.middle)
          if let version = model.health?.version { LabeledContent("Version", value: versionLabel(version)) }
          Button("Sign out", role: .destructive) { Task { await model.signOut() } }
            .padding(.top, 4)
        }
        .font(.footnote)
        .foregroundStyle(.mutedText)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(width: 240)
      Divider()
      NavigationStack {
        content
          // A settings page is a form: it reads best at the width of a form, not of the window.
          .frame(maxWidth: 760)
          .frame(maxWidth: .infinity)
      }
      .id(page)
    }
    .background(.page)
  }

  @ViewBuilder private var content: some View {
    switch page {
    case .connections: ConnectionsPage()
    case .data: DataPage()
    case .categories: CategoriesPage()
    case .rules: RulesPage()
    case .sync: SyncPage()
    case .display: DisplayPage()
    case .signIn: SignInPage()
    }
  }
}
