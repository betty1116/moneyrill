import AppKit

/// The menu bar's Moneyrill: the app icon as a solid tile with the logo's line cut out, a little steeper than in the
/// logo so it reads at 18 points. A template image: macOS colours it for a light, dark or highlighted menu bar.
enum MenuBarIcon {
  static let image: NSImage = {
    let line = CGMutablePath()
    line.move(to: CGPoint(x: 4.1, y: 11.4))
    line.addCurve(to: CGPoint(x: 7.3, y: 10.3), control1: CGPoint(x: 5.6, y: 11.4), control2: CGPoint(x: 6.1, y: 10.3))
    line.addCurve(to: CGPoint(x: 10, y: 10.3), control1: CGPoint(x: 8.5, y: 10.3), control2: CGPoint(x: 9, y: 11.1))
    line.addCurve(to: CGPoint(x: 13.9, y: 6.2), control1: CGPoint(x: 11, y: 9.5), control2: CGPoint(x: 12, y: 7.2))
    let tile = CGPath(
      roundedRect: CGRect(x: 0.8, y: 0.8, width: 16.4, height: 16.4), cornerWidth: 4.6, cornerHeight: 4.6, transform: nil)
    let mark = tile.subtracting(line.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.addPath(mark)
      context.setFillColor(.black)
      context.fillPath()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Moneyrill"
    return image
  }()
}
