import MoneyrillKit
import SwiftUI

/// The list of settings pages.
struct SettingsSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  /// Apple requires a link in the app.
  private static let privacyPolicy = URL(string: "https://github.com/betty1116/moneyrill/blob/main/PRIVACY.md")!

  var body: some View {
    NavigationStack {
      Form {
        Section {
          page("Connections", "building.columns") { ConnectionsPage() }
          page("Data", "externaldrive") { DataPage() }
          page("Categories", "square.on.circle") { CategoriesPage() }
          page("Rules", "line.3.horizontal.decrease") { RulesPage() }
          page("Sync", "arrow.triangle.2.circlepath") { SyncPage() }
          page("Display", "rectangle.grid.1x2") { DisplayPage() }
          page("Sign-in", "key") { SignInPage() }
        }
        Section {
          LabeledContent("Server", value: model.serverOrigin ?? "")
          if let version = model.health?.version { LabeledContent("Version", value: versionLabel(version)) }
          Link("Privacy policy", destination: Self.privacyPolicy)
          Button("Sign out", role: .destructive) {
            Task {
              await model.signOut()
              dismiss()
            }
          }
        } footer: {
          Text("Yours to keep. Your data stays in your own database.")
        }
      }
      .settingsStyle("Settings")
      .toolbar { Button("Done") { dismiss() } }
    }
    // A sheet does not inherit these from the window.
    .preferredColorScheme(model.appearance.colorScheme)
    .tint(.sage)
    .modifier(NoticeToast())
  }

  private func page<Destination: View>(
    _ title: String, _ image: String, @ViewBuilder destination: @escaping () -> Destination
  ) -> some View {
    NavigationLink {
      destination()
    } label: {
      Label(title, systemImage: image)
    }
  }
}

private struct SettingsBackground: EnvironmentKey {
  static let defaultValue = AnyShapeStyle(.page)
}

extension EnvironmentValues {
  /// What a settings page is drawn on: the page, or the card it sits in on a wide window.
  var settingsBackground: AnyShapeStyle {
    get { self[SettingsBackground.self] }
    set { self[SettingsBackground.self] = newValue }
  }
}

private struct SettingsPageStyle: ViewModifier {
  @Environment(\.settingsBackground) private var background
  func body(content: Content) -> some View { content.background(background) }
}

extension View {
  func settingsStyle(_ title: String) -> some View {
    formStyle(.grouped)
      // A macOS grouped form draws its text fields without a border: show where to type.
      #if os(macOS)
        .textFieldStyle(.roundedBorder)
      #endif
      .scrollContentBackground(.hidden)
      .modifier(SettingsPageStyle())
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
  }
}
