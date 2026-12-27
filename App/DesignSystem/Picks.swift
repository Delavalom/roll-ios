import Commit
import SwiftUI

// The pieces every pick-to-delete screen shares: what stays (green), what's marked (ember), and one bar at the bottom
// that always says how many and about how much. Nothing here deletes: the bar opens the last check (`CommitSheet`).

/// What the user can rely on, next to the picks: "Every set keeps one photo." Green is "stays".
struct TrustLine: View {
  let text: String

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: Roll.Space.xs) {
      Image(systemName: "checkmark.shield.fill").font(.subheadline).foregroundStyle(.rollKeep).accessibilityHidden(true)
      Text(text)
        .font(Roll.Typeface.subhead)
        .foregroundStyle(.rollInk)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, Roll.Space.s)
    .padding(.vertical, 10)
    .background(Roll.Palette.keep.opacity(0.12), in: RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}

/// A round tick: ember when marked to go. On a photo the empty ring is white over a shade dark enough
/// for a white screenshot; on a card it's ink.
struct DeleteTick: View {
  let on: Bool
  var onPhoto = false
  var size: CGFloat = 24

  var body: some View {
    ZStack {
      Circle().fill(on ? Roll.Palette.ember : onPhoto ? .black.opacity(0.32) : .clear)
      Circle().strokeBorder(on || onPhoto ? .white : Roll.Palette.ink3, lineWidth: 1.5)
      Image(systemName: "checkmark").font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(.white)
        .opacity(on ? 1 : 0)
        .scaleEffect(on ? 1 : 0.6)
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// "Delete 1,716 copies · about 5.2 GB", or "Nothing picked yet". Ink: ember comes on the last check. Above it, how many
/// free cleanups are left (docs/data-rules/free-limit.md).
struct PickBar: View {
  let ids: [String]
  let bytes: Int64
  /// "copy"/"copies", "photo"/"photos".
  let unit: (one: String, many: String)
  let action: () -> Void

  var body: some View {
    let count = ids.count
    BottomBar {
      FreeLimitLine(picked: Set(ids), queue: PicksQueue.swipefileId)
      Button(action: action) {
        VStack(spacing: 1) {
          Text(count == 0 ? "Nothing picked yet" : "Delete \(count.formatted()) \(count == 1 ? unit.one : unit.many)")
            .font(Roll.Typeface.headline.monospacedDigit())
            .contentTransition(.numericText())
          if count > 0 {
            Text(ByteFormat.about(bytes)).font(Roll.Typeface.caption.monospacedDigit()).opacity(0.75)
              .contentTransition(.numericText())
          }
        }
        .frame(minHeight: 40)
        .animation(Roll.Motion.quick, value: count)
      }
      .buttonStyle(.roll(.primary, fullWidth: true))
      .disabled(count == 0)
      .accessibilityIdentifier("picks.delete")
    }
  }
}

/// The bottom of a screen: its one action over paper fading in, so the content scrolls out of sight under it.
struct BottomBar<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    VStack(spacing: Roll.Space.xs) { content }
      .padding(.horizontal, Roll.Space.page)
      .padding(.top, Roll.Space.l)
      .padding(.bottom, Roll.Space.xs)
      .background {
        // Solid behind the button: photos don't show through it while it's disabled.
        VStack(spacing: 0) {
          LinearGradient(colors: [Roll.Palette.paper.opacity(0), Roll.Palette.paper], startPoint: .top, endPoint: .bottom)
            .frame(height: Roll.Space.l)
          Roll.Palette.paper.ignoresSafeArea(edges: .bottom)
        }
        .allowsHitTesting(false)
      }
  }
}

/// One thing to pick as a whole (a day, a kind): tap the card to pick it, "Look inside" to see it first.
struct PickRow: View {
  let fan: [String]
  let symbol: String
  let title: String
  let detail: String
  let isOn: Bool
  var isEmpty = false
  let identifier: String
  let toggle: () -> Void
  let look: () -> Void

  var body: some View {
    // Two buttons side by side, never one inside the other.
    HStack(spacing: Roll.Space.s) {
      Button(action: look) {
        if fan.isEmpty { RollIconTile(symbol: symbol).frame(width: 46 * 1.9, height: 54) } else { ThumbFan(ids: fan) }
      }
      .buttonStyle(PressScale())
      .disabled(isEmpty)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Button { withAnimation(Roll.Motion.quick) { toggle() } } label: {
          HStack(spacing: Roll.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
              Text(title).font(Roll.Typeface.headline).foregroundStyle(.rollInk)
              Text(detail).font(Roll.Typeface.subhead).foregroundStyle(.rollInk2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Roll.Space.xs)
            if !isEmpty { DeleteTick(on: isOn, size: 28) }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .disabled(isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("\(identifier).tick")
        if !isEmpty {
          Button("Look inside", action: look)
            .buttonStyle(RollTextButtonStyle(color: .rollInk2))
            .font(Roll.Typeface.label)
            .accessibilityLabel("Look inside \(title)")
            .accessibilityIdentifier("\(identifier).look")
        }
      }
    }
    .padding(Roll.Space.s)
    .padding(.bottom, isEmpty ? 0 : -Roll.Space.xs)
    .background(.rollCard, in: RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous)
        .strokeBorder(isOn && !isEmpty ? Roll.Palette.ember : Roll.Palette.hairline,
                      lineWidth: isOn && !isEmpty ? 1.5 : Roll.hairlineWidth)
    }
    .rollShadow()
    .opacity(isEmpty ? 0.55 : 1)
  }
}

/// A photo pressed and held: big, whole, uncropped. Its shape is known before its pixels, since iOS sizes the preview
/// once; the grid's own small image fills it at once, the sharp one follows.
struct PhotoPreview: View {
  let id: String
  /// Width over height.
  let aspect: CGFloat
  @Environment(\.thumbnails) private var provider
  @State private var image: CGImage?

  var body: some View {
    let width = min(340, 520 * aspect)
    Rectangle().fill(.rollWell)
      .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
      .frame(width: width, height: width / aspect)
      .clipped()
      .task(id: id) {
        image = await provider.image(for: id, side: 300)
        if let sharp = await provider.image(for: id, side: 1200) { image = sharp }
      }
  }
}

extension View {
  /// Hold a photo to see it whole, with a way to full screen.
  func photoPreview(_ id: String, aspect: CGFloat, open: @escaping (String) -> Void) -> some View {
    modifier(HoldPreview(id: id, aspect: aspect, open: open))
  }

  func fullScreenPhoto(_ id: Binding<String?>) -> some View {
    fullScreenCover(item: Binding(get: { id.wrappedValue.map(FullScreenID.init) }, set: { id.wrappedValue = $0?.id })) {
      FullScreenPhoto(id: $0.id)
    }
  }
}

private struct HoldPreview: ViewModifier {
  let id: String
  let aspect: CGFloat
  let open: (String) -> Void
  @Environment(\.thumbnails) private var provider

  func body(content: Content) -> some View {
    content.contextMenu {
      Button("Open full screen", systemImage: "arrow.up.left.and.arrow.down.right") { open(id) }
    } preview: {
      // The preview is hosted outside this view: it doesn't inherit the app's image provider.
      PhotoPreview(id: id, aspect: aspect).environment(\.thumbnails, provider)
    }
  }
}

private struct FullScreenID: Identifiable {
  let id: String
}

/// Picks on their way to the last check.
struct DeleteRequest: Identifiable {
  let id = UUID()
  let picks: [String]
  /// What the screen promised stays.
  var stays: String?
  /// The picks that go only because another shot of their set stays: one that turns out to be in no set stays too.
  var copies: Set<String> = []
}

extension View {
  /// Opens the last check for `request`. `deleted` gets the ids that went, once the sheet has closed.
  func lastCheck(_ request: Binding<DeleteRequest?>, app: AppModel, deleted: @escaping (CommitReport) -> Void) -> some View {
    sheet(item: request) { request in
      CommitSheet(app: app, request: request) { report in
        if let report, !report.deleted.isEmpty { deleted(report) }
      }
    }
  }
}
