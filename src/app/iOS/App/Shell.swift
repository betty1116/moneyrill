import MoneyrillKit
import SwiftUI

/// Five tabs, each with its own navigation.
struct Shell: View {
  @Environment(AppModel.self) private var model
  @State private var settings = false

  private static let tabs: [(tab: MoneyrillKit.Tab, icon: String)] = [
    (.home, "house"), (.accounts, "wallet.bifold"), (.investments, "chart.pie"),
    (.transactions, "list.bullet"), (.reports, "chart.bar.xaxis"),
  ]

  var body: some View {
    @Bindable var model = model
    return TabView(selection: $model.tab) {
      ForEach(Self.tabs, id: \.tab) { item in
        SwiftUI.Tab(value: item.tab) {
          NavigationStack {
            Group {
              switch item.tab {
              case .home: HomeScreen()
              case .accounts: AccountsScreen()
              case .transactions: TransactionsScreen()
              case .investments: InvestmentsScreen()
              case .reports: ReportsScreen()
              case .settings: EmptyView()
              }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar(item.tab) }
          }
        } label: {
          // Icons only; the name is still what VoiceOver reads.
          Image(systemName: item.icon).accessibilityLabel(item.tab.rawValue)
        }
      }
    }
    .tint(.sage)
    .sheet(isPresented: $settings) { SettingsSheet().modifier(LinkSheetHost()) }
    .modifier(LinkSheetHost())
    .modifier(NoticeToast(bottom: 90))
  }

  /// Home has the wordmark. Private mode is in Settings → Display, and on Home's net worth.
  @ToolbarContentBuilder private func toolbar(_ tab: MoneyrillKit.Tab) -> some ToolbarContent {
    if tab == .home {
      ToolbarItem(placement: .topBarLeading) { Wordmark().fixedSize() }.sharedBackgroundVisibility(.hidden)
    }
    if model.isStaging {
      ToolbarItem(placement: tab == .home ? .topBarTrailing : .topBarLeading) {
        Badge(text: "STAGING", kind: .warning).accessibilityIdentifier("staging")
      }
      .sharedBackgroundVisibility(.hidden)
    }
    ToolbarItem(placement: .topBarTrailing) {
      Button {
        settings = true
      } label: {
        Image(systemName: "gearshape")
      }
      .accessibilityLabel("Settings")
    }
  }
}

/// What the last change did, shown briefly at the foot of the screen.
struct NoticeToast: ViewModifier {
  @Environment(AppModel.self) private var model
  var bottom: CGFloat = 16

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        if let notice = model.notice {
          Text(notice)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.onInk)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ink, in: Capsule())
            .padding(.bottom, bottom)
            .transition(.opacity)
            .task(id: notice) {
              try? await Task.sleep(for: .seconds(3))
              if !Task.isCancelled { model.notice = nil }
            }
        }
      }
      .animation(.default, value: model.notice)
  }
}
