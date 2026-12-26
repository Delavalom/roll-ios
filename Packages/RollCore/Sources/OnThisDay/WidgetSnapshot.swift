import Foundation

/// What the "On this day" widget shows, written by the app into the App Group container and read by the widget, which
/// never opens Roll's database or the photo library. Covers the next days, so the widget turns over at midnight
/// without the app.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
  public static let daysAhead = 7

  public struct Entry: Codable, Equatable, Sendable {
    public var day: DayKey
    public var count: Int
    /// "8 photos" (`ThisDay.countText`).
    public var countText: String
    public var years: [Int]
    /// A picture in the snapshot's folder; nil shows the count alone. Only ever a favourite (`OnThisDayPick`).
    public var image: String?
    public var imageYear: Int?
    /// Gone through already.
    public var done: Bool
    public var streak: Int

    public init(day: DayKey, count: Int, countText: String = "", years: [Int], image: String? = nil, imageYear: Int? = nil,
                done: Bool = false, streak: Int = 0) {
      self.day = day; self.count = count; self.countText = countText; self.years = years; self.image = image; self.imageYear = imageYear
      self.done = done; self.streak = streak
    }
  }

  public var entries: [Entry]

  public init(entries: [Entry]) { self.entries = entries }

  /// The file of a picture. A new name for an edited photo (someone may have cropped something out), and for the full
  /// image once it's on the iPhone, so neither stays behind the copy made before.
  public static func pictureName(day: DayKey, id: String, modified: Double?, isPreview: Bool) -> String {
    let edit = modified.map { String(Int64($0 * 1000)) } ?? "0"
    return "\(day)-\(id.prefix(36).replacingOccurrences(of: "/", with: "_"))-\(edit)\(isPreview ? "-preview" : "").jpg"
  }

  public func entry(for day: DayKey) -> Entry? { entries.first { $0.day == day } }
}

/// The snapshot's folder: `snapshot.json` and its pictures.
public struct WidgetStore: Sendable {
  public static let appGroup = "group.com.delavalom.roll"
  public static let widgetKind = "OnThisDay"
  public static let link = URL(string: "roll://on-this-day")!

  public let folder: URL

  public init(folder: URL) { self.folder = folder }

  /// In the App Group container; nil without the entitlement.
  public static func shared() -> WidgetStore? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
      .map { WidgetStore(folder: $0.appendingPathComponent("OnThisDay", isDirectory: true)) }
  }

  private var file: URL { folder.appendingPathComponent("snapshot.json") }

  public func read() -> WidgetSnapshot? {
    (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
  }

  /// `images` holds the new pictures by file name; pictures already in the folder are kept if still used. The snapshot
  /// lands before the old pictures go, so a widget reading meanwhile finds one or the other whole.
  public func write(_ snapshot: WidgetSnapshot, images: [String: Data]) throws {
    let files = FileManager.default
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    var home = folder, values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? home.setResourceValues(values)
    for (name, data) in images { try data.write(to: folder.appendingPathComponent(name), options: .atomic) }
    try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    let used = Set(snapshot.entries.compactMap(\.image) + [file.lastPathComponent])
    for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !used.contains(name) {
      try? files.removeItem(at: folder.appendingPathComponent(name))
    }
  }

  public func imageData(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }
  public func hasImage(_ name: String) -> Bool {
    FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
  }

  /// No widget on the Home Screen: no copies of photos kept for one.
  public func clear() { try? FileManager.default.removeItem(at: folder) }
}
