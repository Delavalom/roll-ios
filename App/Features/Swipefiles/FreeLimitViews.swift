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

/// On the done screen: what the free limit held back, so a short "Deleted 50" never reads as photos being skipped.
struct HeldBackNotice: View {
  let count: Int
  /// The Squish screen's queue is emptied when its sheet closes, so nothing "stays queued" there.
  let squish: Bool
  let unlock: () -> Void

  var body: some View {
    Button(action: unlock) {
      RollNotice(symbol: "lock.fill",
                 title: squish ? "\(count.formatted()) \(count == 1 ? "wasn't" : "weren't") squished"
                   : "\(count.formatted()) still queued",
                 message: "\(count == 1 ? "It's" : "They're") past your \(FreeQuota.limit) free cleanups. "
                   + "Unlock Roll Pro to \(squish ? "squish" : "apply") \(count == 1 ? "it" : "them").")
        .contentShape(RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous))
    }
    .buttonStyle(PressScale())
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("commit.heldBack")
  }
}
