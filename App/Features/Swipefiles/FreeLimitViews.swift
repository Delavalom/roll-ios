import Entitlements
import SwiftUI

// The free limit, said where the work happens: while swiping (`FreeAllowance`) and after a run it held items back from.
// Rule: docs/data-rules/free-limit.md.

/// On the card stack once the free cleanups are spoken for: swiping still works, and this says what it needs. Opens
/// the paywall.
struct FreeLimitNotice: View {
  let allowance: FreeAllowance
  let unlock: () -> Void

  var body: some View {
    Button(action: unlock) {
      HStack(alignment: .center, spacing: Roll.Space.s) {
        Image(systemName: "lock.fill")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(.rollInk)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(allowance.title).font(Roll.Typeface.headline).foregroundStyle(.rollInk)
          if let detail = allowance.detail {
            Text(detail).font(Roll.Typeface.caption).foregroundStyle(.rollInk2)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.right")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(.rollInk3)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, Roll.Space.m)
      .padding(.vertical, Roll.Space.s)
      .background(.rollCard, in: RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous)
          .strokeBorder(.rollHairline, lineWidth: Roll.hairlineWidth)
      }
      .contentShape(RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous))
    }
    .buttonStyle(PressScale())
    .accessibilityElement(children: .combine)
    .accessibilityHint("Shows Roll Pro")
    .accessibilityIdentifier("swipe.freeLimit")
  }
}

/// The same line above the button of a screen that marks photos some other way (Duplicates, Squish): how many free
/// cleanups are left, or the notice once `count` uses them up.
struct FreeLimitLine: View {
  /// Photos marked on this screen, and the queue they go to.
  let count: Int
  let queue: String

  @Environment(AppModel.self) private var app
  @State private var allowance: FreeAllowance?
  @State private var showingPaywall = false

  var body: some View {
    VStack(spacing: 0) {
      if !app.entitlements.isPro, let allowance {
        if allowance.left > 0 {
          Text(allowance.title)
            .font(Roll.Typeface.caption)
            .foregroundStyle(.rollInk2)
            .accessibilityIdentifier("swipe.freeLeft")
        } else {
          FreeLimitNotice(allowance: allowance) { showingPaywall = true }
        }
      }
    }
    .frame(maxWidth: .infinity)
    .task(id: [count, app.libraryRevision]) {
      guard var now = try? await app.quota.allowance(for: [queue]) else { return }
      now.here = count
      allowance = now
    }
    .sheet(isPresented: $showingPaywall) {
      PaywallView(provider: app.entitlements, pitch: app.home.paywallPitch) { showingPaywall = false }
    }
  }
}

/// After a run: what the free limit held back, so a short "Deleted 50" never reads as photos being skipped.
struct HeldBackNotice: View {
  let count: Int
  /// The Squish screen's queue is emptied when its sheet closes, so nothing stays queued there.
  let staysQueued: Bool
  let unlock: () -> Void

  var body: some View {
    let one = count == 1
    Button(action: unlock) {
      RollNotice(symbol: "lock.fill", title: "\(count.formatted()) more \(one ? "needs" : "need") Roll Pro",
                 message: "\(one ? "It's" : "They're") past your \(FreeQuota.limit) free cleanups"
                   + (staysQueued ? ", and \(one ? "stays" : "stay") queued until you unlock it."
                     : ", so \(one ? "it wasn't" : "they weren't") squished."))
        .contentShape(RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous))
    }
    .buttonStyle(PressScale())
    .accessibilityElement(children: .combine)
    .accessibilityHint("Shows Roll Pro")
    .accessibilityIdentifier("commit.heldBack")
  }
}
