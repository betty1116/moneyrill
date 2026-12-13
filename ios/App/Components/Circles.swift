import MoneyrillKit
import SwiftUI

/// A category's emoji on a tint of its colour.
struct EmojiCircle: View {
  let emoji: String
  var tint: ThemeColor = .sage
  var large = false
  @ScaledMetric private var size: CGFloat = 38

  var body: some View {
    Text(emoji)
      .font(large ? .system(size: size * 0.8) : .body)
      .frame(width: size * (large ? 1.7 : 1), height: size * (large ? 1.7 : 1))
      .background(Color.zen(tint).opacity(0.16), in: Circle())
      .accessibilityHidden(true)
  }
}

/// An institution's initial, in a colour that stays the same for it.
struct InstitutionCircle: View {
  let name: String
  @ScaledMetric private var size: CGFloat = 38

  var body: some View {
    let color = Color.zen(InstitutionColor.of(name))
    Text(name.prefix(1).uppercased())
      .font(.serif(19, relativeTo: .body))
      .foregroundStyle(color)
      .frame(width: size, height: size)
      .background(color.opacity(0.18), in: Circle())
      .accessibilityHidden(true)
  }
}
