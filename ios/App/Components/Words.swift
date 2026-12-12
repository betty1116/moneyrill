import MoneyrillKit
import SwiftUI

/// A sentence with its figures styled: amounts plain, highlighted numbers in italic sage, a problem in clay.
struct SentenceView: View {
  let sentence: Sentence
  var size: CGFloat = 19

  var body: some View {
    Text(attributed)
      .foregroundStyle(.mutedText)
      .fixedSize(horizontal: false, vertical: true)
  }

  private var attributed: AttributedString {
    sentence.reduce(into: AttributedString()) { all, part in
      var piece = AttributedString(part.text)
      piece.font = .serif(size, italic: part.style == .figure, relativeTo: .title3)
      switch part.style {
      case .money: piece.foregroundColor = .zen(.text)
      case .figure: piece.foregroundColor = .zen(.sage)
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
  }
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
