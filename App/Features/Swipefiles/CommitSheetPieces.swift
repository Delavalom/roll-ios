import Commit
import SquishBridge
import SwiftUI
import UIKit

// The pieces CommitSheet is built from.

/// One applied change, as a line.
struct AppliedLine: Identifiable {
  let symbol: String
  let text: String
  var id: String { text }
}

/// The last check before a delete: how many, a look at them, and what's certain (what stays, for how long it can be
/// put back, whether favorites are in there, how often iOS asks).
struct DeleteCheck: View {
  let ids: [String]
  let summary: DeleteSummary
  let stays: String?
  let keptLastCopies: Int

  var body: some View {
    VStack(alignment: .leading, spacing: Roll.Space.s) {
      Text("Delete \(summary.things)?")
        .rollTitle()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      PhotoStrip(ids: ids)
      if let stays { TrustLine(text: stays) }
    }
    .padding(.top, Roll.Space.xs)
    RollGroup {
      LineRow(symbol: "arrow.uturn.backward", text: "They wait in Recently Deleted for 30 days. You can put them back.")
      LineRow(symbol: "heart", text: summary.favoritesText)
      if keptLastCopies > 0 { KeptLastCopiesRow(count: keptLastCopies) }
      LineRow(symbol: "hand.raised", text: summary.promptsText)
    }
  }
}

struct KeptLastCopiesRow: View {
  let count: Int

  var body: some View {
    LineRow(symbol: "star.circle",
            text: "\(count.formatted()) \(count == 1 ? "shot is" : "shots are") kept so a set of duplicates isn't deleted entirely.")
  }
}

/// After "Try with 10 first": the ones that went, and where to check on them.
struct TriedRows: View {
  let ids: [String]
  let remaining: Int

  var body: some View {
    Outcome(ring: true, title: "\(ids.count.formatted()) deleted. Have a look.",
            message: "Open Photos and check Recently Deleted. The other \(remaining.formatted()) haven't been touched.")
    PhotoStrip(ids: ids, limit: ids.count)
  }
}

/// The first photos of a delete, small, with "+1,704" on the last.
struct PhotoStrip: View {
  let ids: [String]
  var limit = 12

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)

  var body: some View {
    let shown = Array(ids.prefix(limit)), more = ids.count - shown.count
    LazyVGrid(columns: columns, spacing: 4) {
      ForEach(Array(shown.enumerated()), id: \.element) { index, id in
        Color.clear
          .aspectRatio(1, contentMode: .fit)
          .overlay { Thumbnail(id: id, side: 200) }
          .overlay {
            if more > 0, index == shown.count - 1 {
              ZStack {
                Color.black.opacity(0.55)
                Text("+\((more + 1).formatted())").font(Roll.Typeface.label.monospacedDigit()).foregroundStyle(.white)
                  .minimumScaleFactor(0.6)
              }
            }
          }
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
    .accessibilityHidden(true)
  }
}

/// An optional eyebrow, the content, and an optional footnote under it.
struct Block<Content: View>: View {
  var label: String?
  var footer: String?
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: Roll.Space.xs) {
      if let label { SectionLabel(label).padding(.horizontal, Roll.Space.xxs) }
      content
      if let footer {
        Text(footer)
          .font(Roll.Typeface.caption)
          .foregroundStyle(.rollInk3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, Roll.Space.xxs)
      }
    }
  }
}

/// A row in a group: a symbol and one line of text. The text stays its own element (no combining), so each line
/// reads and can be found on its own.
struct LineRow: View {
  let symbol: String
  let text: String
  var emphasized = false

  var body: some View {
    HStack(alignment: emphasized ? .center : .top, spacing: Roll.Space.s) {
      if emphasized {
        RollIconTile(symbol: symbol)
      } else {
        Image(systemName: symbol)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.rollInk3)
          .frame(width: 20)
          .accessibilityHidden(true)
      }
      Text(text)
        .font(emphasized ? Roll.Typeface.headline : Roll.Typeface.subhead)
        .foregroundStyle(emphasized ? .rollInk : .rollInk2)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, Roll.Space.m)
    .padding(.vertical, Roll.Space.s)
    .frame(minHeight: emphasized ? 56 : nil)
  }
}

/// The head of a finished sheet: the done ring (or a symbol), a title and a line.
struct Outcome: View {
  var ring = false
  var symbol: String?
  let title: String
  let message: String?

  var body: some View {
    VStack(alignment: .leading, spacing: Roll.Space.s) {
      if ring {
        DoneRing()
      } else if let symbol {
        RollIconTile(symbol: symbol)
      }
      Text(title)
        .rollTitle()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      if let message {
        Text(message)
          .font(Roll.Typeface.callout)
          .foregroundStyle(.rollInk2)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.top, Roll.Space.s)
  }
}

/// A card with a symbol, a paragraph and the buttons that act on it.
struct NoteCard<Actions: View>: View {
  let symbol: String
  let text: String
  @ViewBuilder let actions: Actions

  var body: some View {
    HStack(alignment: .top, spacing: Roll.Space.s) {
      RollIconTile(symbol: symbol)
      VStack(alignment: .leading, spacing: Roll.Space.s) {
        Text(text)
          .font(Roll.Typeface.subhead)
          .foregroundStyle(.rollInk)
          .fixedSize(horizontal: false, vertical: true)
        if Actions.self != EmptyView.self {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: Roll.Space.xs) { actions }
            VStack(alignment: .leading, spacing: Roll.Space.xs) { actions }
          }
          .controlSize(.small)
        }
      }
      Spacer(minLength: 0)
    }
    .rollCard()
  }
}

/// "Squish needs Full Access to Photos" with a Settings link.
struct FullAccessNotice: View {
  var body: some View {
    RollNotice(symbol: "lock.rectangle.stack", title: SquishRefusal.fullAccessMessage,
               message: "With limited access Roll can't see which albums a photo is in, so the copy could lose them.",
               action: (title: "Open Settings", perform: {
                 if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
               }))
  }
}

struct RefusalRow: View {
  let assetID: String
  let reason: String

  var body: some View {
    HStack(spacing: Roll.Space.s) {
      Thumbnail(id: assetID, side: 120)
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: Roll.Radius.cell, style: .continuous))
      Text(reason)
        .font(Roll.Typeface.subhead)
        .foregroundStyle(.rollInk2)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }
}

/// What the free cleanups don't cover; opens the paywall. Nothing when they cover it all.
struct QuotaRow: View {
  let blocked: Int
  let keepsQueue: Bool
  let unlock: () -> Void

  var body: some View {
    if blocked > 0 {
      Button(action: unlock) {
        RollNotice(symbol: "lock.fill",
                   title: "\(blocked.formatted()) more \(blocked == 1 ? "item needs" : "items need") Roll Pro",
                   message: keepsQueue ? "The first 50 cleanups are free. Unlock Pro to apply the rest; they stay queued until then."
                     : "The first 50 cleanups are free. Unlock Pro to delete the rest too.")
          .contentShape(RoundedRectangle(cornerRadius: Roll.Radius.card, style: .continuous))
      }
      .buttonStyle(PressScale())
      .accessibilityElement(children: .combine)
    }
  }
}
