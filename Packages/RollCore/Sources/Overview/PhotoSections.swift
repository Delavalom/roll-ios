import Foundation
import Ranking
import Store

/// One titled run of a pick grid ("June 2024", or an event of an answer).
public struct PhotoSection: Sendable, Equatable, Identifiable {
  public let id: String
  /// nil for a grid without sections.
  public let title: String?
  public let ids: [String]

  public init(id: String, title: String?, ids: [String]) {
    self.id = id; self.title = title; self.ids = ids
  }

  /// By month, newest (or oldest) first; photos without a date come last under "No date".
  public static func months(_ records: [AssetRecord], newestFirst: Bool = true, calendar: Calendar = .current,
                            locale: Locale = .current) -> [PhotoSection] {
    let dated = records.compactMap { r in r.created.map { (r.id, $0) } }
      .sorted { newestFirst ? ($0.1, $1.0) > ($1.1, $0.0) : ($0.1, $0.0) < ($1.1, $1.0) }
    var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    style = style.month(.wide).year()
    var sections: [(key: DateComponents, date: Date, ids: [String])] = []
    for (id, created) in dated {
      let date = Date(timeIntervalSince1970: created)
      let key = calendar.dateComponents([.era, .year, .month], from: date)
      if sections.last?.key == key { sections[sections.count - 1].ids.append(id) } else { sections.append((key, date, [id])) }
    }
    let undated = records.filter { $0.created == nil }.map(\.id).sorted()
    return sections.map { s in
      PhotoSection(id: "\(s.key.era ?? 0)-\(s.key.year ?? 0)-\(s.key.month ?? 0)", title: s.date.formatted(style), ids: s.ids)
    } + (undated.isEmpty ? [] : [PhotoSection(id: "undated", title: "No date", ids: undated)])
  }

  /// An answer's events, each photo once, then whatever is in no section. When nothing clearly matched, the closest
  /// photos the answer shows.
  public static func events(_ answer: FindAnswer) -> [PhotoSection] {
    if answer.nothingFound { return answer.closest.isEmpty ? [] : [PhotoSection(id: "closest", title: nil, ids: answer.closest)] }
    guard !answer.sections.isEmpty else { return [PhotoSection(id: "all", title: nil, ids: answer.strong)] }
    var left = Set(answer.strong)
    var out: [PhotoSection] = []
    for (index, section) in answer.sections.enumerated() {
      let ids = section.ids.filter { left.remove($0) != nil }
      if !ids.isEmpty { out.append(PhotoSection(id: "\(index)", title: section.title, ids: ids)) }
    }
    if !left.isEmpty {
      out.append(PhotoSection(id: "other", title: "Other matches", ids: answer.strong.filter(left.contains)))
    }
    return out
  }
}
