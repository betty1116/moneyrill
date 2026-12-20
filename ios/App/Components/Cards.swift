import MoneyrillKit
import SwiftUI

/// A card: 22pt corners, a soft shadow, no border.
struct ZenCard<Content: View>: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.fillsRow) private var fillsRow
  var spacing: CGFloat = 12
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: spacing) { content }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: fillsRow ? .infinity : nil, alignment: .topLeading)
      .background(.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      // A shadow does not show on a dark page, so the edge is drawn there instead.
      .overlay {
        if scheme == .dark {
          RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.hairline)
        }
      }
      .shadow(color: .black.opacity(0.08), radius: 14, y: 8)
  }
}

/// The small label at the top of a card, with room for a link or control on the right.
struct CardTitle<Trailing: View>: View {
  let title: String
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack {
      Text(title).font(.eyebrow).foregroundStyle(.mutedText).accessibilityAddTraits(.isHeader)
      Spacer()
      trailing
    }
  }
}

extension CardTitle where Trailing == EmptyView {
  init(_ title: String) { self.init(title: title) { EmptyView() } }
}

struct Hairline: View {
  var body: some View { Rectangle().fill(.hairline).frame(height: 1) }
}
