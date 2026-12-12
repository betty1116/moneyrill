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
              default: PageScreen(tab: item.tab)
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
    .overlay(alignment: .bottom) {
      if let notice = model.notice {
        Text(notice)
          .font(.footnote.weight(.medium))
          .foregroundStyle(.onInk)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .background(.ink, in: Capsule())
          .padding(.bottom, 90)
          .transition(.opacity)
          .task(id: notice) {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { model.notice = nil }
          }
      }
    }
    .animation(.default, value: model.notice)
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

/// A page's heading and, until its step is built, a note.
private struct PageScreen: View {
  @Environment(AppModel.self) private var model
  let tab: MoneyrillKit.Tab

  var body: some View {
    Group {
      if model.overview == nil && model.loading {
        LoadingView()
      } else {
        ScrollView {
          VStack(spacing: 20) {
            heading
            if let error = model.error {
              ErrorBanner(message: error) { Task { await model.load() } }
            }
            if model.overview != nil {
              EmptyNote(text: "This page arrives in a later step.", title: "Not built yet")
            }
          }
          .padding(16)
        }
        .refreshable { await model.load() }
      }
    }
    .background(.page)
  }

  private var heading: some View {
    PageHeading(title: Summary.pageTitle(tab, Calendar.current.component(.hour, from: Date())), sentence: sentence)
  }

  /// Transactions and Reports need their own requests; their sentences come with those pages.
  private var sentence: Sentence {
    guard let derived = model.derived else { return [] }
    let summary = Summary(format: model.money)
    switch tab {
    case .investments:
      let change: Double? =
        if let returns = derived.returns {
          returns.ret.map { $0 * 100 }
        } else {
          MoneyFormat.pct(derived.portfolio, derived.portfolioStart)
        }
      return summary.investmentsSentence(
        hasAccounts: !derived.investmentAccounts.isEmpty, value: derived.portfolio, change: change,
        kind: derived.returns == nil ? .value : .return, period: derived.activePeriod)
    default:
      return []
    }
  }
}
