import MoneyrillKit
import SwiftUI

/// Five tabs, each with its own navigation.
struct Shell: View {
  @Environment(AppModel.self) private var model
  @State private var settings = false

  private static let tabs: [(tab: MoneyrillKit.Tab, icon: String)] = [
    (.home, "house"), (.accounts, "building.columns"), (.investments, "chart.line.uptrend.xyaxis"),
    (.transactions, "list.bullet"), (.reports, "chart.bar"),
  ]

  var body: some View {
    @Bindable var model = model
    return TabView(selection: $model.tab) {
      ForEach(Self.tabs, id: \.tab) { item in
        SwiftUI.Tab(item.tab.rawValue, systemImage: item.icon, value: item.tab) {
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
        }
      }
    }
    .tint(.sage)
    .sheet(isPresented: $settings) { SettingsSheet() }
    .modifier(NoticeToast(bottom: 90))
  }

  /// Home has the wordmark, and its eye beside the net worth; the other pages keep an eye up here.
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
    ToolbarItemGroup(placement: .topBarTrailing) {
      if tab != .home {
        Button {
          model.isPrivate.toggle()
        } label: {
          Image(systemName: model.isPrivate ? "eye.slash" : "eye")
        }
        .accessibilityLabel(model.isPrivate ? "Private mode on" : "Private mode")
      }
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
