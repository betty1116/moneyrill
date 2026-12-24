// Renders docs/design/logo/icon.svg, the iPhone app's icon, as the Mac app's: every size the Mac uses, on Apple's grid
// for Mac icons (a rounded tile of 824 in a clear 1024). macOS does not round the tile itself, so the shape is drawn here.
// The 16 and 32 pixel sizes take icon-small.svg, the same mark with a heavier line.
// Usage (from the repository root):  swift src/app/scripts/icon-mac.swift
import AppKit

func drawing(_ name: String) throws -> NSImage {
  let svg = try String(contentsOfFile: "docs/design/logo/\(name).svg", encoding: .utf8)
  precondition(svg.contains(" rx=\"116\""), "the tile's corner radius changed: update this script")
  return NSImage(data: Data(svg.replacingOccurrences(of: " rx=\"116\"", with: "").utf8))!
}

let folder = "src/app/macOS/App/Assets.xcassets/AppIcon.appiconset"
let full = try drawing("icon")
let small = try drawing("icon-small")

func render(_ pixels: Int) throws {
  let context = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
  let unit = CGFloat(pixels) / 1024
  let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
  let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit)
  NSGraphicsContext.saveGraphicsState()
  let shadow = NSShadow()
  shadow.shadowColor = .black.withAlphaComponent(0.3)
  shadow.shadowBlurRadius = 20 * unit
  shadow.shadowOffset = NSSize(width: 0, height: -10 * unit)
  shadow.set()
  NSColor.white.setFill()
  shape.fill()
  NSGraphicsContext.restoreGraphicsState()
  shape.addClip()
  (pixels <= 32 ? small : full).draw(in: tile)
  let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
  try png.write(to: URL(fileURLWithPath: "\(folder)/icon-\(pixels).png"))
}

for pixels in [16, 32, 64, 128, 256, 512, 1024] { try render(pixels) }
let images = [16, 32, 128, 256, 512].flatMap { size in
  [1, 2].map {
    "    { \"filename\": \"icon-\(size * $0).png\", \"idiom\": \"mac\", \"scale\": \"\($0)x\", \"size\": \"\(size)x\(size)\" }"
  }
}
let contents = "{\n  \"images\": [\n\(images.joined(separator: ",\n"))\n  ],\n  \"info\": { \"author\": \"xcode\", \"version\": 1 }\n}\n"
try contents.write(toFile: "\(folder)/Contents.json", atomically: true, encoding: .utf8)
