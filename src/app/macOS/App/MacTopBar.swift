import MoneyrillKit
import SwiftUI

/// The web app's top bar (src/web/components/Topbar.tsx, MainNav.tsx) in the Mac window: the wordmark at the left, the pages in
/// a capsule in the middle (the current one in a dark pill; icons only below 1000 wide), and round buttons at the right:
/// sign out, the environment badge or the sync button, search, private mode, and settings at the far edge.
struct MacTopBar: View {
  @Environment(AppModel.self) private var model
  @Binding var section: MacSection?
  @State private var width: CGFloat = 1200
  @State private var syncing = false

  private let pages: [MacSection] = [.home, .accounts, .investments, .transactions, .reports]
  private var iconsOnly: Bool { width <= 1000 }

  var body: some View {
    ZStack {
      HStack {
        Button { section = .home } label: { Wordmark(size: 29).fixedSize() }
          .buttonStyle(.plain)
          .accessibilityLabel("Moneyrill")
        Spacer()
      }
      nav
      HStack(spacing: 10) {
        Spacer()
        Button("Sign out") { Task { await model.signOut() } }
          .buttonStyle(.plain)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.textColor)
          .padding(.horizontal, 14).padding(.vertical, 8)
          .background(.surface, in: Capsule())
          .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
        if model.isStaging {
          Badge(text: model.health.map { $0.mode == "production" ? "PRODUCTION" : "STAGING" } ?? "STAGING", kind: .warning)
        } else {
          round("arrow.clockwise", "Sync accounts", spinning: syncing) { sync() }
        }
        round("magnifyingglass", "Search transactions") {
          section = .transactions
        }
        round(model.isPrivate ? "eye.slash" : "eye", model.isPrivate ? "Private mode on" : "Private mode", tint: model.isPrivate ? .positive : nil) {
          model.isPrivate.toggle()
        }
        round("gearshape", "Settings", selected: section == .settings) { section = .settings }
      }
    }
    .padding(.horizontal, width < 1150 ? 25 : width >= 1600 ? 55 : 38)
    .padding(.vertical, 12)
    .frame(maxWidth: 1700)
    .frame(maxWidth: .infinity)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .background(.page)
  }

  private var nav: some View {
    HStack(spacing: 4) {
      ForEach(pages) { page in
        let selected = section == page
        Button { section = page } label: {
          Group {
            if iconsOnly {
              Image(systemName: page.icon).frame(width: 26, height: 22)
            } else {
              Text(page.rawValue)
            }
          }
          .font(.subheadline.weight(.medium))
          .padding(.horizontal, iconsOnly ? 12 : 16)
          .padding(.vertical, 7)
          .foregroundStyle(selected ? Color.onInk : Color.mutedText)
          .background { if selected { Capsule().fill(Color.ink) } }
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(5)
    .background(.surface, in: Capsule())
    .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
  }

  /// A round button like the web's: the card colour with a soft shadow.
  private func round(
    _ symbol: String, _ label: String, spinning: Bool = false, selected: Bool = false, tint: Color? = nil,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      ZStack {
        Image(systemName: symbol).opacity(spinning ? 0 : 1)
        if spinning { ProgressView().controlSize(.small) }
      }
      .font(.system(size: 15, weight: .regular))
      .foregroundStyle(tint ?? (selected ? Color.onInk : Color.mutedText))
      .frame(width: 38, height: 38)
      .background(selected ? Color.ink : Color.surface, in: Circle())
      .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
    }
    .buttonStyle(.plain)
    .help(label)
    .accessibilityLabel(label)
    .disabled(spinning)
  }

  private func sync() {
    guard !syncing else { return }
    syncing = true
    Task {
      _ = await model.perform("Accounts synced") { _ = try await $0.sync() }
      syncing = false
    }
  }
}
