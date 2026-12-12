import Foundation
import Testing

@testable import MoneyrillKit

/// "#rrggbb", "#rgb", "#rrggbbaa" or "rgba(r, g, b, a)" as 0xRRGGBBAA.
private func parse(_ css: String) -> UInt32? {
  if css.hasPrefix("#") {
    var digits = String(css.dropFirst())
    if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
    if digits.count == 6 { digits += "ff" }
    return UInt32(digits, radix: 16)
  }
  let parts = css.dropFirst(5).dropLast().split(separator: ",").compactMap {
    Double($0.trimmingCharacters(in: .whitespaces))
  }
  guard parts.count == 4 else { return nil }
  return UInt32(parts[0]) << 24 | UInt32(parts[1]) << 16 | UInt32(parts[2]) << 8 | UInt32((parts[3] * 255).rounded())
}

@Test func coloursAreTheWebThemes() throws {
  struct Golden: Decodable { let theme: [String: [String: String]] }
  let url = try #require(Bundle.module.url(forResource: "golden", withExtension: "json", subdirectory: "TestData"))
  let theme = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url)).theme
  for name in ["light", "dark"] {
    let variables = try #require(theme[name])
    #expect(Set(variables.keys).subtracting(["shadow"]) == Set(ThemeColor.allCases.map(\.rawValue)))
    for color in ThemeColor.allCases {
      let css = try #require(variables[color.rawValue])
      #expect(parse(css) == (name == "light" ? color.light : color.dark), "\(name) --\(color.rawValue)")
    }
  }
}

@Test(arguments: [("Example Bank", 2), ("Northwind Invest", 0), ("A very long made-up institution name", 1), ("🏦 Bank", 0), ("", 0)])
func institutionColours(name: String, index: Int) {
  // Expected values from the web's function.
  #expect(InstitutionColor.of(name).rawValue == "cat-\(index + 1)")
}
