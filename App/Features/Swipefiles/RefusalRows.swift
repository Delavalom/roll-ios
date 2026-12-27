import SquishBridge
import SwiftUI

/// The squishes that didn't happen, by why: full access first, then what Roll can't squish yet (folded), then the rest.
struct RefusalRows: View {
  let refusals: [CommitModel.Refusal]

  var body: some View {
    if refusals.contains(where: { $0.reason == .needsFullAccess }) { FullAccessNotice() }
    let notSquishable = refusals.compactMap { r -> (String, String)? in
      if case .notSquishable(let why) = r.reason { (r.assetID, why) } else { nil }
    }
    if !notSquishable.isEmpty {
      DisclosureGroup {
        VStack(alignment: .leading, spacing: Roll.Space.xs) {
          ForEach(notSquishable, id: \.0) { id, why in RefusalRow(assetID: id, reason: why) }
        }
        .padding(.top, Roll.Space.xs)
      } label: {
        Text("Not squishable yet (\(notSquishable.count))")
          .font(Roll.Typeface.headline)
          .foregroundStyle(.rollInk)
      }
      .tint(.rollInk3)
      .rollCard()
    }
    let other = refusals.compactMap { r -> (String, String)? in
      switch r.reason {
      case .needsFullAccess, .notSquishable: nil
      case .needsDownload: (r.assetID, "Only in iCloud. Turn on iCloud downloads and use Wi-Fi.")
      case .notEnoughSpace: (r.assetID, "Not enough free space on your iPhone to squish it safely.")
      case .failed(let why): (r.assetID, why)
      }
    }
    if !other.isEmpty {
      Block(label: "Not squished") {
        RollGroup {
          ForEach(other, id: \.0) { id, why in
            RefusalRow(assetID: id, reason: why)
              .padding(.horizontal, Roll.Space.m)
              .padding(.vertical, Roll.Space.xs)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
    }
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
