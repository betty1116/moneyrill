import SwiftUI

/// Places its views side by side, starting a new line when one is full.
struct FlowLayout: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? .infinity
    let frames = place(subviews, in: width)
    let used = frames.map(\.maxX).max() ?? 0
    return CGSize(width: width.isFinite ? width : used, height: frames.map(\.maxY).max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (view, frame) in zip(subviews, place(subviews, in: bounds.width)) {
      view.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
    }
  }

  private func place(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    return subviews.map { view in
      let ideal = view.sizeThatFits(.unspecified)
      let size = ideal.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
      if x > 0 && x + size.width > width {
        x = 0
        y += line + spacing
        line = 0
      }
      defer {
        x += size.width + spacing
        line = max(line, size.height)
      }
      return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
  }
}

/// One choice among several, filled when it is on.
struct Chip: View {
  let label: String
  let on: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(label)
        .font(.subheadline.weight(on ? .medium : .regular))
        .foregroundStyle(on ? Color.page : .textColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(on ? Color.sage : .surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.mutedText.opacity(on ? 0 : 0.25)))
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}
