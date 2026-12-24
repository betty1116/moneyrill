// Mirrors institutionColor in src/web/components/AccountsTab.tsx.

public enum InstitutionColor {
  private static let colors: [ThemeColor] = [.cat1, .cat2, .cat3, .cat4, .cat5, .cat6, .cat7, .cat8]

  /// The same colour for an institution every time: a 32-bit hash of the first UTF-16 unit of each character.
  public static func of(_ name: String) -> ThemeColor {
    var hash: UInt32 = 0
    for scalar in name.unicodeScalars { hash = hash &* 31 &+ UInt32(Character(scalar).utf16.first!) }
    return colors[Int(hash % UInt32(colors.count))]
  }
}
