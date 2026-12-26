import SwiftUI

/// Square thumbnails in columns, each with a check in its corner; tapping toggles it, and a sideways drag across
/// the grid selects (or deselects) every photo it passes, as in Photos (`DragSelectGesture`). For an album (three
/// columns, blue) unselected photos dim a little so what goes in stands out; for deleting (four, ember) the picked ones
/// dim, on their way out, and holding a photo shows it whole.
///
/// Interaction rules (docs/investigations/2026-11-27-grid-interactions.md): a cell is a button, so it answers at
/// touch-down (`PressScale`) and a slow press still toggles on release; a drag sets the selection with no animation,
/// so the checks stay under the finger; a tap animates, and a second tap mid-way turns the animation back from where
/// it is.
struct SelectableGrid: View {
  enum Style { case album, delete }

  let ids: [String]
  var style = Style.album
  /// Added to the cells' numbers (a section of a longer grid).
  var firstIndex = 0
  let isSelected: (String) -> Bool
  let toggle: (String) -> Void
  /// A drag started on, or moved over, the photo at an index (out of range past the grid's ends), then ended.
  var dragBegan: (Int) -> Void = { _ in }
  var dragMoved: (Int) -> Void = { _ in }
  var dragEnded: () -> Void = {}
  /// Full screen for a photo (from holding it); nil offers no preview.
  var open: ((String) -> Void)?
  /// A photo's width over its height, for the preview.
  var aspect: (String) -> CGFloat = { _ in 1 }

  private static let spacing: CGFloat = 4
  private var columnCount: Int { style == .album ? 3 : 4 }
  @State private var width: CGFloat = 0

  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columnCount),
              spacing: Self.spacing) {
      ForEach(Array(ids.enumerated()), id: \.element) { index, id in
        let on = isSelected(id)
        Button {
          withAnimation(Roll.Motion.quick) { toggle(id) }
        } label: {
          cell(id, on: on)
        }
        .buttonStyle(PressScale())
        .modifier(HoldToPreview(id: id, aspect: aspect, open: open))
        .accessibilityLabel("Photo \(firstIndex + index + 1)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("\(style == .album ? "album" : "pick").cell.\(firstIndex + index)")
      }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    // No animation here: the selection follows the finger frame by frame (an eased change trails it by ~0.1 s).
    .gesture(DragSelectGesture(
      index: { [width, columnCount] in Self.index(at: $0, width: width, columns: columnCount) },
      began: { i in withTransaction(Transaction(animation: nil)) { dragBegan(i) } },
      moved: { i in withTransaction(Transaction(animation: nil)) { dragMoved(i) } },
      ended: dragEnded))
  }

  private func cell(_ id: String, on: Bool) -> some View {
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay { Thumbnail(id: id, side: style == .album ? 600 : 300).opacity(style == .delete && on ? 0.55 : 1) }
      .clipShape(RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous)
          .strokeBorder(on ? (style == .album ? Roll.Palette.album : Roll.Palette.ember) : .clear, lineWidth: 2)
      }
      .overlay(alignment: .topTrailing) {
        Group { if style == .album { PickMark(on: on) } else { DeleteTick(on: on, onPhoto: true) } }.padding(6)
      }
      .opacity(style == .delete || on ? 1 : 0.6)
      .contentShape(Rectangle())
  }

  /// The cell under a point in the grid's coordinates, reading order; a gap belongs to the cell before it. Above the
  /// grid is negative and below it is past the end (the selection clamps both).
  static func index(at point: CGPoint, width: CGFloat, columns: Int) -> Int {
    let stride = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns) + spacing
    guard stride > spacing else { return 0 }
    let column = min(max(Int((point.x / stride).rounded(.down)), 0), columns - 1)
    let row = Int((point.y / stride).rounded(.down))
    return row * columns + column
  }
}

private struct HoldToPreview: ViewModifier {
  let id: String
  let aspect: (String) -> CGFloat
  let open: ((String) -> Void)?

  func body(content: Content) -> some View {
    if let open { content.photoPreview(id, aspect: aspect(id), open: open) } else { content }
  }
}
