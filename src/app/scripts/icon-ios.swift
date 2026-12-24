// Renders docs/design/logo/icon.svg as the 1024px app icon: square and opaque, since iOS rounds it itself.
// Usage (from the repository root):  swift src/app/scripts/icon-ios.swift
import AppKit

var svg = try String(contentsOfFile: "docs/design/logo/icon.svg", encoding: .utf8)
precondition(svg.contains(" rx=\"116\""), "the tile's corner radius changed: update this script")
svg = svg.replacingOccurrences(of: " rx=\"116\"", with: "")

let size = 1024
let image = NSImage(data: Data(svg.utf8))!
let context = CGContext(
  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: "src/app/iOS/App/Assets.xcassets/AppIcon.appiconset/icon.png"))
