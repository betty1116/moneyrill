import MoneyrillKit
import SwiftUI

/// Five tabs, each with its own navigation.
struct Shell: View {
  @Environment(AppModel.self) private var model
  @State private var selection = MoneyrillKit.Tab.home
  @State private var settings = false

  private static let tabs: [(tab: MoneyrillKit.Tab, icon: String)] = [
    (.home, "house"), (.accounts, "building.columns"), (.investments, "chart.line.uptrend.xyaxis"),
    (.transactions, "list.bullet"), (.reports, "chart.bar"),
  ]

  var body: some View {
    TabView(selection: $selection) {
      ForEach(Self.tabs, id: \.tab) { item in
        SwiftUI.Tab(item.tab.rawValue, systemImage: item.icon, value: item.tab) {
          NavigationStack {
            PageScreen(tab: item.tab)
              .toolbar { toolbar }
          }
        }
      }
    }
    .tint(.sage)
    .sheet(isPresented: $settings) { SettingsSheet() }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    if model.isStaging {
      ToolbarItem(placement: .topBarLeading) {
        Badge(text: "STAGING", kind: .warning).accessibilityIdentifier("staging")
      }
      .sharedBackgroundVisibility(.hidden)
    }
    ToolbarItemGroup(placement: .topBarTrailing) {
      Button {
        model.isPrivate.toggle()
      } label: {
        Image(systemName: model.isPrivate ? "eye.slash" : "eye")
      }
      .accessibilityLabel(model.isPrivate ? "Private mode on" : "Private mode")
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
    .navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private var heading: some View {
    let hour = Calendar.current.component(.hour, from: Date())
    let title = Summary.pageTitle(tab, hour)
    if tab == .home {
      VStack(spacing: 4) {
        Wordmark().frame(maxWidth: .infinity, alignment: .leading)
        Text("\(title) \(Summary().homeSentence().map(\.text).joined())")
          .font(.subheadline)
          .foregroundStyle(.mutedText)
          .multilineTextAlignment(.center)
      }
    } else {
      PageHeading(title: title, sentence: sentence)
    }
  }

  /// Transactions and Reports need their own requests; their sentences come with those pages.
  private var sentence: Sentence {
    guard let derived = model.derived else { return [] }
    let summary = Summary(format: model.money)
    switch tab {
    case .accounts:
      let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
      let synced = derived.base.filter { $0.source != .manual }
        .compactMap { $0.lastSynced.flatMap { try? Date($0, strategy: style) } }
      return summary.accountsSentence(
        count: derived.base.count, problems: derived.base.filter { $0.lastError?.isEmpty == false }.count,
        syncedHoursAgo: synced.min().map { Date().timeIntervalSince($0) / 3600 })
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
