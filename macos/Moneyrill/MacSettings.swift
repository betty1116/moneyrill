import MoneyrillKit
import SwiftUI

/// The iPhone app's settings pages, laid out for a Mac window: the list of pages on the left, the page on the right, and
/// who and what this is (server, version, sign out) under the list. (The iPhone shows the same pages as a sheet.)
/// The pages under "This Mac" are about the app and its server on this Mac: neither the iPhone nor the web has them.
struct MacSettings: View {
  @Environment(AppModel.self) private var model
  @EnvironmentObject private var thisMac: ThisMac

  enum Page: String, CaseIterable, Identifiable {
    case connections = "Connections", data = "Data", categories = "Categories", rules = "Rules"
    case sync = "Sync", display = "Display", signIn = "Sign-in"
    case general = "General", iPhone = "iPhone", backups = "Backups", moveIn = "Move in"
    static let yourMoney: [Page] = [.connections, .data, .categories, .rules, .sync, .display, .signIn]
    static let thisMac: [Page] = [.general, .iPhone, .backups, .moveIn]
    /// Where the sheet starts (development: MONEYRILL_SETTINGS_PAGE, as in Settings).
    static var firstOfThisMac: Page { thisMac.contains(MacSettings.firstPage) ? MacSettings.firstPage : .general }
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
      case .general: "desktopcomputer"
      case .iPhone: "iphone"
      case .backups: "clock.arrow.circlepath"
      case .moveIn: "square.and.arrow.down"
      }
    }
  }

  @State private var page: Page = Self.firstPage

  /// Development only: MONEYRILL_SETTINGS_PAGE opens a page by name (Data, Rules…).
  fileprivate static var firstPage: Page {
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
        ScrollView {
          VStack(spacing: 16) {
            nav
            keep
          }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 270)
        // Each page is a column of cards, as on the web (SettingsCards); a page it opens (a connection) is pushed.
        NavigationStack { content }
          .id(page)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      }
      PageFooter()
    }
    .pagePadding(windowWidth)
    .padding(.top, 8)
    .pageWidth()
    .background(.page)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    .onChange(of: thisMac.openAt, initial: true) { _, next in
      guard let next else { return }
      page = next
      thisMac.openAt = nil
    }
  }

  private var nav: some View {
    VStack(alignment: .leading, spacing: 6) {
      group("Your money", Page.yourMoney)
      group("This Mac", Page.thisMac).padding(.top, 10)
    }
    .padding(12)
    .background(.surface, in: RoundedRectangle(cornerRadius: 26))
  }

  private func group(_ title: String, _ pages: [Page]) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.mutedText)
        .padding(.horizontal, 12).padding(.top, 6)
        .accessibilityAddTraits(.isHeader)
      ForEach(pages) { item in SettingsNavButton(page: item, selected: page == item) { page = item } }
    }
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
    case .general, .iPhone, .backups, .moveIn: ThisMacPage(page: page)
    }
  }
}

/// A page in the list: its icon and name, tinted when it is the one shown.
struct SettingsNavButton: View {
  let page: MacSettings.Page
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(systemName: page.icon).frame(width: 30, height: 30)
          .background(selected ? Color.page.opacity(0.4) : Color.mutedSurface, in: RoundedRectangle(cornerRadius: 9))
        Text(page.title)
        Spacer()
      }
      .padding(.horizontal, 8).padding(.vertical, 5)
      .foregroundStyle(selected ? Color.sage : Color.textColor)
      .background(selected ? Color.sage.opacity(0.16) : .clear, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
