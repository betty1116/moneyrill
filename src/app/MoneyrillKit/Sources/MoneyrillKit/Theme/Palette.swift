// Written by src/app/scripts/palette.py from src/web/theme.css. Do not edit: run the script.

/// The CSS variables of the web theme, as 0xRRGGBBAA.
public enum ThemeColor: String, CaseIterable, Sendable {
  case page
  case surface
  case mutedSurface = "muted-surface"
  case soft
  case line
  case text
  case muted
  case ink
  case onInk = "on-ink"
  case green
  case sage
  case red
  case clay
  case warning
  case overlay
  case chartLine = "chart-line"
  case chartFill = "chart-fill"
  case income
  case expense
  case chartGrid = "chart-grid"
  case chartTick = "chart-tick"
  case chartAxis = "chart-axis"
  case chartCursor = "chart-cursor"
  case chartDot = "chart-dot"
  case tipBg = "tip-bg"
  case tipLine = "tip-line"
  case tipText = "tip-text"
  case cat1 = "cat-1"
  case cat2 = "cat-2"
  case cat3 = "cat-3"
  case cat4 = "cat-4"
  case cat5 = "cat-5"
  case cat6 = "cat-6"
  case cat7 = "cat-7"
  case cat8 = "cat-8"
  case cat9 = "cat-9"
  case cat10 = "cat-10"
  case cat11 = "cat-11"
  case cat12 = "cat-12"

  public var light: UInt32 {
    switch self {
    case .page: 0xeef1eaff
    case .surface: 0xfbfcf8ff
    case .mutedSurface: 0xf3f5efff
    case .soft: 0xdfe7daff
    case .line: 0xe7ebe3ff
    case .text: 0x1f2a22ff
    case .muted: 0x66706aff
    case .ink: 0x1f2a22ff
    case .onInk: 0xfbfcf8ff
    case .green: 0x4d7c57ff
    case .sage: 0x5b7a62ff
    case .red: 0xa35a3fff
    case .clay: 0xc98b6bff
    case .warning: 0xa35a3fff
    case .overlay: 0x1f2a2273
    case .chartLine: 0x5b7a62ff
    case .chartFill: 0x5b7a6233
    case .income: 0x5b7a62ff
    case .expense: 0xc98b6bff
    case .chartGrid: 0xe7ebe3ff
    case .chartTick: 0x66706aff
    case .chartAxis: 0xd3dacfff
    case .chartCursor: 0x1f2a220d
    case .chartDot: 0x1f2a22ff
    case .tipBg: 0xfbfcf8ff
    case .tipLine: 0xe7ebe3ff
    case .tipText: 0x1f2a22ff
    case .cat1: 0x5b7a62ff
    case .cat2: 0x8fa878ff
    case .cat3: 0xc98b6bff
    case .cat4: 0xd2ad62ff
    case .cat5: 0xb4809aff
    case .cat6: 0x7d90adff
    case .cat7: 0x6fa3a0ff
    case .cat8: 0xa7987aff
    case .cat9: 0x8c7aa8ff
    case .cat10: 0xb9785aff
    case .cat11: 0x7fa6c0ff
    case .cat12: 0xa3a65fff
    }
  }

  public var dark: UInt32 {
    switch self {
    case .page: 0x121714ff
    case .surface: 0x1a211cff
    case .mutedSurface: 0x212a24ff
    case .soft: 0x26332bff
    case .line: 0x26302aff
    case .text: 0xe6ebe3ff
    case .muted: 0x8d998fff
    case .ink: 0xe6ebe3ff
    case .onInk: 0x121714ff
    case .green: 0x93c49fff
    case .sage: 0x93b59bff
    case .red: 0xe0957aff
    case .clay: 0xd79c7dff
    case .warning: 0xe0957aff
    case .overlay: 0x0a0f0bb3
    case .chartLine: 0x93b59bff
    case .chartFill: 0x93b59b40
    case .income: 0x93b59bff
    case .expense: 0xd79c7dff
    case .chartGrid: 0x26302aff
    case .chartTick: 0x8d998fff
    case .chartAxis: 0x3a463eff
    case .chartCursor: 0xffffff0d
    case .chartDot: 0xffffffff
    case .tipBg: 0x1a211cff
    case .tipLine: 0x26302aff
    case .tipText: 0xe6ebe3ff
    case .cat1: 0x72967aff
    case .cat2: 0xa9bc97ff
    case .cat3: 0xd7a890ff
    case .cat4: 0xddc28aff
    case .cat5: 0xc7a0b3ff
    case .cat6: 0x9cabc1ff
    case .cat7: 0x8eb7b5ff
    case .cat8: 0xbbb099ff
    case .cat9: 0xa799bcff
    case .cat10: 0xc8957eff
    case .cat11: 0xa1bed1ff
    case .cat12: 0xb6b880ff
    }
  }
}
