#if DEBUG
  import MoneyrillKit
  import SwiftUI

  /// Every shared component on one page, with made-up values. Launch with `-gallery`.
  struct Gallery: View {
    @State private var range = "1M"
    @State private var hidden = ProcessInfo.processInfo.arguments.contains("-private")
    @State private var dark = ProcessInfo.processInfo.arguments.contains("-dark")

    private let points: [SeriesPoint] = (1...24).map(Gallery.point)

    /// Day 14 has no balance: the line must run on unbroken.
    nonisolated private static func point(_ day: Int) -> SeriesPoint {
      let growth = Double(day * day) * 40
      let wobble = Double(day % 5) * 900
      let value: Double? = day == 14 ? nil : 100_000 + growth + wobble
      return SeriesPoint(date: String(format: "2026-09-%02d", day), value: value, missing: 0)
    }

    private var format: MoneyFormat { MoneyFormat(isPrivate: hidden) }

    @ViewBuilder private var switches: some View {
      Toggle("Private", isOn: $hidden).fixedSize()
      Toggle("Dark", isOn: $dark).fixedSize()
    }

    var body: some View {
      if ProcessInfo.processInfo.arguments.contains("-home") { home } else { parts }
    }

    /// Home as it is meant to look, with made-up figures. Launch with `-gallery -home`.
    private var home: some View {
      NavigationStack {
        ScrollView {
          VStack(spacing: 14) {
            HeroView(
              greeting: "Good evening. Here's where you stand today.", netWorth: 303_390.40, change: 4812.27, changePercent: 1.61,
              changeNote: "this month", points: points)
            ZenCard {
              CardTitle("This month")
              SentenceView(
                sentence: Summary(format: format).monthSentence(income: 8420, expenses: 5710, rate: 32), size: 26)
              Meter(fraction: 0.32)
              Figures(items: [("In", format.cashWhole(8420)), ("Out", format.cashWhole(5710)), ("Kept", format.cashWhole(2710))])
            }
            .padding(.top, -48)
          }
          .padding(16)
        }
        .background(.page)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) { Wordmark().fixedSize() }.sharedBackgroundVisibility(.hidden)
          ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Private mode", systemImage: hidden ? "eye.slash" : "eye") { hidden.toggle() }
            Button("Appearance", systemImage: dark ? "moon.fill" : "sun.max") { dark.toggle() }
          }
        }
      }
      .tint(.sage)
      .environment(\.money, format)
      .preferredColorScheme(dark ? .dark : .light)
    }

    private var parts: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          Wordmark()
          ViewThatFits(in: .horizontal) {
            HStack { switches }
            VStack(alignment: .leading) { switches }
          }
          PageHeading(
            title: "Accounts",
            sentence: Summary(format: format)
              .accountsSentence(count: 10, problems: 1, syncedHoursAgo: 2))
          AmountText(value: 303_390.40, size: 64)
          Pill(text: "+\(format.cash(4812.27)) this month", systemImage: "arrow.up.right")
          RangePicker(label: "Chart range", options: ["1W", "1M", "3M", "YTD", "1Y", "ALL", "CUSTOM"], selection: $range)
          LineAreaChart(points: points)
          ZenCard {
            CardTitle("This month")
            SentenceView(
              sentence: Summary(format: format).monthSentence(income: 8420, expenses: 5710, rate: 32), size: 26)
            Meter(fraction: 0.32)
            Figures(items: [("In", format.cashWhole(8420)), ("Out", format.cashWhole(5710)), ("Kept", format.cashWhole(2710))])
            Meter(fraction: 0.9, debtTrack: true)
            TrendLabel(value: -1.25, amount: -420)
          }
          HStack {
            InstitutionCircle(name: "Example Bank")
            InstitutionCircle(name: "Northwind Invest")
            EmojiCircle(emoji: "🛒", tint: .cat3)
          }
          HStack {
            Badge(text: "pending", kind: .warning)
            Badge(text: "STAGING")
          }
          ErrorBanner(message: "The server could not be reached.") {}
          EmptyNote(text: "Add an investment account or choose a different dataset.")
          PrimaryButton("Sign in") {}
        }
        .padding(16)
      }
      .background(.page)
      .environment(\.money, format)
      .preferredColorScheme(dark ? .dark : .light)
    }
  }
#endif
