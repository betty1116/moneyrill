import SwiftUI

/// The line from the logo (docs/design/logo/icon.svg) stretched across the foot of a screen, as far as `end` (0 to 1);
/// `filled` is the area under it.
struct RillShape: Shape {
  var end: CGFloat = 1
  var filled = false

  /// x from 0 to 1, y in a frame 170 high.
  static let points: [CGPoint] = {
    let curves: [[CGPoint]] = [
      [.init(x: 0, y: 112), .init(x: 130, y: 112), .init(x: 170, y: 86), .init(x: 290, y: 86)],
      [.init(x: 290, y: 86), .init(x: 410, y: 86), .init(x: 430, y: 106), .init(x: 530, y: 86)],
      [.init(x: 530, y: 86), .init(x: 700, y: 52), .init(x: 800, y: 20), .init(x: 1000, y: 8)],
    ]
    return curves.flatMap { curve in
      (0...80).map { step in
        let t = CGFloat(step) / 80
        let u = 1 - t
        let weights = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]
        return zip(weights, curve).reduce(into: CGPoint.zero) { sum, part in
          sum.x += part.0 * part.1.x / 1000
          sum.y += part.0 * part.1.y
        }
      }
    }
  }()

  /// Where the line is at `x` (0 to 1).
  static func height(at x: CGFloat) -> CGFloat { points.min { abs($0.x - x) < abs($1.x - x) }?.y ?? 0 }

  func path(in rect: CGRect) -> Path {
    Path { path in
      path.addLines(
        Self.points.filter { $0.x <= end }.map { CGPoint(x: $0.x * rect.width, y: $0.y * rect.height / 170) })
      guard filled else { return }
      path.addLine(to: CGPoint(x: rect.width, y: rect.height))
      path.addLine(to: CGPoint(x: 0, y: rect.height))
      path.closeSubpath()
    }
  }
}

/// The app's icon, drawn: the same line on a tile.
struct LogoMark: View {
  var size: CGFloat = 64

  var body: some View {
    let scale = size / 512
    let line = Path { path in
      path.move(to: CGPoint(x: 84, y: 330))
      path.addCurve(to: CGPoint(x: 198, y: 302), control1: CGPoint(x: 136, y: 330), control2: CGPoint(x: 152, y: 302))
      path.addCurve(to: CGPoint(x: 294, y: 302), control1: CGPoint(x: 244, y: 302), control2: CGPoint(x: 256, y: 324))
      path.addCurve(to: CGPoint(x: 428, y: 184), control1: CGPoint(x: 332, y: 280), control2: CGPoint(x: 362, y: 212))
    }
    RoundedRectangle(cornerRadius: 116 * scale).fill(.surface)
      .overlay {
        line.applying(CGAffineTransform(scaleX: scale, y: scale))
          .stroke(Color.sage, style: StrokeStyle(lineWidth: 30 * scale, lineCap: .round))
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}
