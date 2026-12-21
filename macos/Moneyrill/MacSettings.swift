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
    /// The web's names for the pages.
    var title: String {
      switch self {
      case .sync: "Sync settings & activity"
      case .display: "Display and navigation"
      default: rawValue
      }
    }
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

  @State private var page: Page = Self.firstPage

  /// Development only: MONEYRILL_SETTINGS_PAGE opens a page by name (Data, Rules…).
  private static var firstPage: Page {
    #if DEBUG
      if let name = ProcessInfo.processInfo.environment["MONEYRILL_SETTINGS_PAGE"], let page = Page(rawValue: name) { return page }
    #endif
    return .connections
  }

  @State private var windowWidth: CGFloat = 0
  private static let tagline: Sentence =
    (try? JSONDecoder().decode(
      Sentence.self, from: Data(#"[{"text":"Everything stays on this machine, in your own database."}]"#.utf8))) ?? []

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      PageHeading(
        title: "Settings",
        sentence: Self.tagline)
      HStack(alignment: .top, spacing: 24) {
        VStack(spacing: 16) {
          nav
          keep
        }
        .frame(width: 270)
        // A settings page is a form; it sits in one card, as on the web.
        NavigationStack { content }
          .environment(\.settingsBackground, AnyShapeStyle(.surface))
          .id(page)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(.surface, in: RoundedRectangle(cornerRadius: 26))
          .clipShape(RoundedRectangle(cornerRadius: 26))
      }
      PageFooter()
    }
    .pagePadding(windowWidth)
    .padding(.top, 8)
    .pageWidth()
    .background(.page)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
  }

  private var nav: some View {
    VStack(spacing: 6) {
      ForEach(Page.allCases) { item in
        Button { page = item } label: {
          HStack(spacing: 12) {
            Image(systemName: item.icon).frame(width: 32, height: 32)
              .background(page == item ? Color.page.opacity(0.4) : Color.mutedSurface, in: RoundedRectangle(cornerRadius: 9))
            Text(item.title)
            Spacer()
          }
          .padding(8)
          .foregroundStyle(page == item ? Color.sage : Color.textColor)
          .background(page == item ? Color.sage.opacity(0.16) : .clear, in: Capsule())
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(12)
    .background(.surface, in: RoundedRectangle(cornerRadius: 26))
  }

  private var keep: some View {
    VStack(alignment: .leading, spacing: 10) {
      Image(systemName: "checkmark.shield").foregroundStyle(Color.sage).font(.title3)
      Text("Yours to keep.").font(.serif(26))
      Text("Local storage.\nPrivate database.\nYour financial picture.").font(.footnote).foregroundStyle(.mutedText)
        .fixedSize(horizontal: false, vertical: true)
      Divider().overlay(Color.hairline)
      LabeledContent("Server", value: model.serverOrigin ?? "").lineLimit(1).truncationMode(.middle)
      if let version = model.health?.version { LabeledContent("Version", value: versionLabel(version)) }
      Button("Sign out", role: .destructive) { Task { await model.signOut() } }
    }
    .font(.footnote)
    .foregroundStyle(.mutedText)
    .padding(20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.surface, in: RoundedRectangle(cornerRadius: 26))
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
