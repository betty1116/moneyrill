import MoneyrillKit
import SwiftUI

/// Draws text past its own box: the serif's first letters overhang it, and a list row would cut them off.
private struct Overhang: TextRenderer {
  static let side: CGFloat = 8
  var displayPadding: EdgeInsets { EdgeInsets(top: 4, leading: Self.side, bottom: 4, trailing: Self.side) }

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
      // The renderer's side padding is also counted as room for text: without this a line can run off the row.
      .padding(.trailing, Overhang.side * 2)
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
struct PageHeading<Trailing: View>: View {
  let title: String
  let sentence: Sentence
  /// Beside the title, or under it when the two do not fit on one line.
  @ViewBuilder let trailing: Trailing

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          heading.fixedSize()
          Spacer(minLength: 0)
          trailing.fixedSize()
        }
        VStack(alignment: .leading, spacing: 0) {
          heading
          trailing
        }
      }
      SentenceView(sentence: sentence)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.bottom, 10)
    .clearRow(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
  }

  private var heading: some View {
    Text(title).font(.pageTitle).foregroundStyle(.textColor).accessibilityAddTraits(.isHeader)
  }
}

extension PageHeading where Trailing == EmptyView {
  init(title: String, sentence: Sentence = []) {
    self.init(title: title, sentence: sentence) { EmptyView() }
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
        .textFieldStyle(.plain)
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
