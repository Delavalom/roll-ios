import Foundation

/// How Roll says a size (docs/data-rules/home-card-sizes.md). Every size names the bytes it counts, and "in iCloud"
/// appears only when an original was checked and is there: `CategoryTotal.uncheckedBytes` is "not checked yet".
/// Sizes are estimates, so always "about" (ADR-0002). Pure; the views only show the result.
public enum SizeWording {
  /// "1.2 GB", "340 MB".
  public static func short(_ bytes: Int64) -> String {
    // The formatter spells zero out ("Zero kB"); "0 MB" reads better next to other sizes.
    bytes <= 0 ? "0 MB" : bytes.formatted(.byteCount(style: .file))
  }

  /// "about 1.2 GB". Only where the text around it already says which bytes these are.
  public static func about(_ bytes: Int64) -> String { "about \(short(bytes))" }

  /// A card's size, short enough for one line: "about 141 MB on this iPhone", or where the originals are when none is
  /// known to be on the phone. nil when there's nothing to size.
  public static func card(_ total: CategoryTotal) -> String? {
    total.onDeviceBytes > 0 ? onDevice(total) : elsewhere(total)
  }

  /// Beside Home's section title: "about 753 MB to free", then "on this iPhone" on its own line, so no phone leaves
  /// "iPhone" alone on the second one.
  public static func toFree(_ onDeviceBytes: Int64) -> String {
    "about \(glued(short(onDeviceBytes))) to free\non this iPhone"
  }

  /// Ask's lines after deleting. `note` goes right under `title`: where the title can't say which bytes it counts, the
  /// note does.
  public static func cleared(_ total: CategoryTotal) -> (title: String, note: String?) {
    let other = about(total.notOnDeviceBytes)
    if total.onDeviceBytes > 0 {
      let title = "About \(short(total.onDeviceBytes)) cleared on this iPhone"
      switch (total.inCloudBytes > 0, total.uncheckedBytes > 0) {
      case (true, true): return (title, "Plus \(other) in iCloud or not checked yet.")
      case (true, false): return (title, "Plus \(other) in iCloud.")
      case (false, true): return (title, "Plus \(other) more. Roll hadn't checked if that was on this iPhone.")
      case (false, false): return (title, nil)
      }
    }
    let title = "About \(short(total.notOnDeviceBytes)) cleared"
    switch (total.inCloudBytes > 0, total.uncheckedBytes > 0) {
    case (true, true): return (title, "Some of it was in iCloud. Roll hadn't checked the rest.")
    case (true, false): return (title + " in iCloud", nil)
    case (false, true): return (title, "Roll hadn't checked if it was on this iPhone.")
    case (false, false): return ("\(total.count.formatted()) \(total.count == 1 ? "item" : "items") cleared", nil)
    }
  }

  /// Everything cleared with Roll, in one line for Home, with the part that wasn't on this iPhone as `note`. nil until
  /// something was.
  public static func clearedSoFar(_ total: CategoryTotal) -> (title: String, note: String?)? {
    guard total.count > 0 else { return nil }
    let (title, note) = cleared(total)
    return (title + " so far", note)
  }

  private static func onDevice(_ total: CategoryTotal) -> String {
    "about \(glued(short(total.onDeviceBytes))) on this iPhone"
  }

  /// Non-breaking spaces, so "141 MB" never splits over two lines.
  private static func glued(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{00A0}") }

  /// Where the bytes that aren't known to be on this iPhone are.
  private static func elsewhere(_ total: CategoryTotal) -> String? {
    switch (total.inCloudBytes > 0, total.uncheckedBytes > 0) {
    case (true, true): "in iCloud or not checked yet"
    case (true, false): "in iCloud"
    case (false, true): "not checked yet"
    case (false, false): nil
    }
  }
}
