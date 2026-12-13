import MoneyrillKit
import SwiftUI

/// Draws text past its own box: the serif's first letters overhang it, and a list row would cut them off.
private struct Overhang: TextRenderer {
  var displayPadding: EdgeInsets { EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8) }

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    for line in layout { context.draw(line) }
  }
}

/// A sentence with its figures styled: amounts plain, highlighted numbers in italic sage, a fall or a problem in clay.
struct SentenceView: View {
  let sentence: Sentence
  var size: CGFloat = 19

  var body: some View {
    Text(attributed)
      .textRenderer(Overhang())
      .foregroundStyle(.mutedText)
      .fixedSize(horizontal: false, vertical: true)
  }

  private var attributed: AttributedString {
    sentence.reduce(into: AttributedString()) { all, part in
      var piece = AttributedString(part.text)
      piece.font = .serif(size, italic: part.style == .figure, relativeTo: .title3)
      switch part.style {
      case .money: piece.foregroundColor = .zen(.text)
      case .figure: piece.foregroundColor = .zen(part.isFall ? .red : .sage)
      case .warn: piece.foregroundColor = .zen(.warning)
      case nil: break
      }
      all += piece
    }
  }
}

/// The serif title of a page and the one sentence under it.
struct PageHeading: View {
  let title: String
  var sentence: Sentence = []

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.pageTitle).foregroundStyle(.textColor).accessibilityAddTraits(.isHeader)
      SentenceView(sentence: sentence)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.bottom, 10)
    .clearRow(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
  }
}

/// The search field under a page's heading.
struct SearchField: View {
  let prompt: String
  @Binding var text: String

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").accessibilityHidden(true)
      TextField(prompt, text: $text)
        .foregroundStyle(.textColor)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .accessibilityIdentifier("search")
      if !text.isEmpty {
        Button("Clear search", systemImage: "xmark.circle.fill") { text = "" }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
      }
    }
    .foregroundStyle(.mutedText)
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(Color(.tertiarySystemFill), in: Capsule())
    .padding(.bottom, 12)
    .clearRow()
  }
}

extension View {
  /// A list row that is part of the page rather than a card.
  func clearRow(_ insets: EdgeInsets = EdgeInsets()) -> some View {
    listRowBackground(Color.clear).listRowInsets(insets).listRowSeparator(.hidden)
  }

  /// A page's list: on the page colour, starting right under the bar.
  func pageList() -> some View {
    scrollContentBackground(.hidden).contentMargins(.top, 4, for: .scrollContent).background(.page)
  }

  /// The page colour behind a sheet's form, in place of the system's grey.
  func sheetPage() -> some View { scrollContentBackground(.hidden).background(.page) }
}

/// `money` + italic sage `rill`.
struct Wordmark: View {
  var size: CGFloat = 26

  var body: some View {
    Text(
      "\(Text("money").font(.serif(size)))\(Text("rill").font(.serif(size, italic: true)).foregroundStyle(.sage))"
    )
    .foregroundStyle(.textColor)
    .accessibilityLabel("Moneyrill")
  }
}
