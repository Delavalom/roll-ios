import Overview

/// Byte counts for the UI. Estimates are always shown as "about" (ADR-0002). A size the user could take for space on
/// this iPhone goes through `SizeWording`, which says which bytes it counts.
enum ByteFormat {
  /// "1.2 GB", "340 MB".
  static func short(_ bytes: Int64) -> String { SizeWording.short(bytes) }

  /// "about 1.2 GB".
  static func about(_ bytes: Int64) -> String { SizeWording.about(bytes) }
}
