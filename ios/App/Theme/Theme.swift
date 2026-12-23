import MoneyrillKit
import SwiftUI

#if canImport(UIKit)
  import UIKit

  extension UIColor {
    fileprivate convenience init(rgba: UInt32) {
      self.init(
        red: CGFloat(rgba >> 24 & 0xff) / 255, green: CGFloat(rgba >> 16 & 0xff) / 255,
        blue: CGFloat(rgba >> 8 & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
    }

    static func zen(_ color: ThemeColor) -> UIColor {
      UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgba: color.dark) : UIColor(rgba: color.light) }
    }
  }

  extension Color {
    /// A colour of the web theme; follows light and dark. The only way the app names a colour.
    static func zen(_ color: ThemeColor) -> Color { Color(uiColor: .zen(color)) }
  }
#else
  // The Mac app shares these screens: the same colours through AppKit.
  import AppKit

  extension NSColor {
    fileprivate convenience init(rgba: UInt32) {
      self.init(
        srgbRed: CGFloat(rgba >> 24 & 0xff) / 255, green: CGFloat(rgba >> 16 & 0xff) / 255,
        blue: CGFloat(rgba >> 8 & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
    }

    static func zen(_ color: ThemeColor) -> NSColor {
      NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgba: color.dark) : NSColor(rgba: color.light)
      }
    }
  }

  extension Color {
    /// A colour of the web theme; follows light and dark. The only way the app names a colour.
    static func zen(_ color: ThemeColor) -> Color { Color(nsColor: .zen(color)) }
  }
#endif

extension ShapeStyle where Self == Color {
  static var page: Color { .zen(.page) }
  static var surface: Color { .zen(.surface) }
  static var mutedSurface: Color { .zen(.mutedSurface) }
  static var soft: Color { .zen(.soft) }
  static var hairline: Color { .zen(.line) }
  static var ink: Color { .zen(.ink) }
  static var onInk: Color { .zen(.onInk) }
  static var textColor: Color { .zen(.text) }
  static var mutedText: Color { .zen(.muted) }
  static var positive: Color { .zen(.green) }
  static var negative: Color { .zen(.red) }
  static var sage: Color { .zen(.sage) }
  static var clay: Color { .zen(.clay) }
  static var warningText: Color { .zen(.warning) }
}

/// The web's sizes on a phone. All scale with the phone's text size; the system font stands in for Inter.
extension Font {
  static func serif(_ size: CGFloat, italic: Bool = false, relativeTo style: Font.TextStyle = .body) -> Font {
    .custom(italic ? "InstrumentSerif-Italic" : "InstrumentSerif-Regular", size: size, relativeTo: style)
  }

  static var pageTitle: Font { serif(44, relativeTo: .largeTitle) }
  static var sentence: Font { serif(19, relativeTo: .title3) }
  static var cardSentence: Font { serif(26, relativeTo: .title2) }
  static var bigNumber: Font { serif(44, relativeTo: .largeTitle) }
  static var eyebrow: Font { .caption.weight(.regular) }
}

extension EnvironmentValues {
  /// Amount formatting, carrying Private mode, so that views update when it changes.
  @Entry var money = MoneyFormat()
}
