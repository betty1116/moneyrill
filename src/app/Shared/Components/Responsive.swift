import SwiftUI

// The web app's wide-screen rules (src/web/App.tsx, HomeTab.tsx): content is at most 1700 wide and padded 16 / 25 / 38 / 55 by
// width; Home is a grid of 1 column up to 640, 2 columns up to 1100 and 12 columns above. At phone widths all of this is
// a no-op, so the iPhone looks as before.

/// How wide a page is, by the web's breakpoints.
enum PageSize {
  case compact  // up to 640: one column
  case medium  // 641 to 1100: two columns
  case wide  // 1101 and up: twelve columns

  init(width: CGFloat) { self = width <= 640 ? .compact : width <= 1100 ? .medium : .wide }
}

/// Wide windows: centres the content in the web's 1700-wide column.
extension View {
  func pageWidth() -> some View { frame(maxWidth: 1700).frame(maxWidth: .infinity) }

  /// The web's side padding: 16 on a phone, 25 up to 1150, 38, and 55 from 1600.
  func pagePadding(_ width: CGFloat) -> some View {
    padding(.horizontal, width < 641 ? 16 : width <= 1150 ? 25 : width >= 1600 ? 55 : 38)
  }
}

/// How many columns of the grid a card takes in each page size.
struct GridSpan: LayoutValueKey {
  static let defaultValue = (compact: 1, medium: 1, wide: 4)
}

extension View {
  /// `medium`: 1 or 2 of 2 columns; `wide`: of 12.
  func gridSpan(medium: Int = 1, wide: Int) -> some View {
    layoutValue(key: GridSpan.self, value: (compact: 1, medium: medium, wide: wide))
  }
}

/// The web's Home grid (`grid-flow-dense`): 1, 2 or 12 columns by width, cards placed in the first gap they fit and
/// stretched to the height of their row.
struct DenseGrid: Layout {
  /// The page's size class: measured on the whole window, like the web's viewport breakpoints (the grid itself is
  /// narrower than the window by its side padding).
  var size: PageSize
  var spacing: CGFloat = 16

  private func columns(_ width: CGFloat) -> Int {
    switch size {
    case .compact: 1
    case .medium: 2
    case .wide: 12
    }
  }

  private func span(_ view: LayoutSubview, _ columns: Int) -> Int {
    let s = view[GridSpan.self]
    let wanted = columns == 1 ? s.compact : columns == 2 ? s.medium : s.wide
    return min(columns, max(1, wanted))
  }

  /// Where each card goes (row, first column) and how tall each row is.
  private func plan(_ subviews: Subviews, width: CGFloat) -> (cells: [(row: Int, column: Int, span: Int)], heights: [CGFloat], columnWidth: CGFloat) {
    let n = columns(width)
    let columnWidth = (width - CGFloat(n - 1) * spacing) / CGFloat(n)
    var taken: [[Bool]] = []
    var cells: [(row: Int, column: Int, span: Int)] = []
    for view in subviews {
      let s = span(view, n)
      var placed = false
      var row = 0
      while !placed {
        if row >= taken.count { taken.append(Array(repeating: false, count: n)) }
        for c in 0...(n - s) where !taken[row][c..<(c + s)].contains(true) {
          for k in c..<(c + s) { taken[row][k] = true }
          cells.append((row, c, s))
          placed = true
          break
        }
        row += 1
      }
    }
    var heights = Array(repeating: CGFloat(0), count: taken.count)
    for (view, cell) in zip(subviews, cells) {
      let w = CGFloat(cell.span) * columnWidth + CGFloat(cell.span - 1) * spacing
      heights[cell.row] = max(heights[cell.row], view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
    }
    return (cells, heights, columnWidth)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let width = proposal.width, !subviews.isEmpty else { return .zero }
    let p = plan(subviews, width: width)
    let used = p.heights.filter { $0 > 0 }
    return CGSize(width: width, height: used.reduce(0, +) + CGFloat(max(0, used.count - 1)) * spacing)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let p = plan(subviews, width: bounds.width)
    var tops: [CGFloat] = []
    var y = bounds.minY
    for h in p.heights {
      tops.append(y)
      if h > 0 { y += h + spacing }
    }
    for (view, cell) in zip(subviews, p.cells) {
      let w = CGFloat(cell.span) * p.columnWidth + CGFloat(cell.span - 1) * spacing
      view.place(
        at: CGPoint(x: bounds.minX + CGFloat(cell.column) * (p.columnWidth + spacing), y: tops[cell.row]),
        anchor: .topLeading, proposal: ProposedViewSize(width: w, height: p.heights[cell.row]))
    }
  }
}

/// The web's page footer: the wordmark's tagline on the left, where the data lives on the right.
struct PageFooter: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(.hairline).frame(height: 1)
      HStack(alignment: .firstTextBaseline) {
        Text("moneyrill.").fontWeight(.medium)
        Text("Your money. Your data.").foregroundStyle(.mutedText).padding(.leading, 12)
        Spacer()
        Text(right).foregroundStyle(.mutedText)
      }
      .font(.footnote)
      .padding(.vertical, 22)
    }
    .padding(.top, 28)
  }

  private var right: String {
    let env = model.isStaging ? "Staging" : "Production"
    let version = model.health.map { versionLabel($0.version) } ?? ""
    return "Stored locally · USD · \(env)" + (version.isEmpty ? "" : " · \(version)")
  }
}

/// A card that fills the height its row gives it, so a row of cards ends level (a grid cell).
private struct FillsRowKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
  var fillsRow: Bool {
    get { self[FillsRowKey.self] }
    set { self[FillsRowKey.self] = newValue }
  }
}
