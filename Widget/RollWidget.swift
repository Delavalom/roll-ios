import OnThisDay
import SwiftUI
import UIKit
import WidgetKit

@main
struct RollWidgets: WidgetBundle {
  var body: some Widget { OnThisDayWidget() }
}

/// "On this day" on the Home Screen: a favourite from this date in an earlier year, or how many photos there are. It
/// reads the snapshot the app left (`WidgetStore`) and nothing else.
struct OnThisDayWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetStore.widgetKind, provider: OnThisDayProvider()) { entry in
      OnThisDayWidgetView(entry: entry)
    }
    .configurationDisplayName("On this day")
    .description("Your photos from this day in other years. Only favorites are shown as pictures.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

struct OnThisDayEntry: TimelineEntry {
  let date: Date
  /// nil: the app hasn't left this day yet.
  let day: WidgetSnapshot.Entry?
  var picture: Data?
}

struct OnThisDayProvider: TimelineProvider {
  func placeholder(in context: Context) -> OnThisDayEntry { Self.sample }

  func getSnapshot(in context: Context, completion: @escaping (OnThisDayEntry) -> Void) {
    completion(context.isPreview ? Self.sample : Self.entry(at: .now, store: .shared()))
  }

  /// One entry now and one per midnight ahead; the last one, past what the app wrote, asks to open Roll.
  func getTimeline(in context: Context, completion: @escaping (Timeline<OnThisDayEntry>) -> Void) {
    let store = WidgetStore.shared(), today = DayKey(.now)
    let ahead = (1...WidgetSnapshot.daysAhead).map { today.adding(days: $0).start() }
    completion(Timeline(entries: ([.now] + ahead).map { Self.entry(at: $0, store: store) }, policy: .never))
  }

  static func entry(at date: Date, store: WidgetStore?) -> OnThisDayEntry {
    let day = store?.read()?.entry(for: DayKey(date))
    return OnThisDayEntry(date: date, day: day, picture: day?.image.flatMap { store?.imageData($0) })
  }

  /// The widget gallery's example: made-up numbers, no picture.
  static let sample = OnThisDayEntry(
    date: .now, day: .init(day: DayKey(.now), count: 8, countText: "8 photos", years: [2019, 2022], streak: 3))
}

struct OnThisDayWidgetView: View {
  let entry: OnThisDayEntry

  private var picture: UIImage? { entry.picture.flatMap(UIImage.init(data:)) }

  var body: some View {
    Group {
      if let picture {
        words(onPicture: true)
          .containerBackground(for: .widget) {
            Image(uiImage: picture)
              .resizable()
              .scaledToFill()
              .overlay {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
              }
              .privacySensitive()
          }
      } else {
        words(onPicture: false)
          .containerBackground(Roll.Palette.paper, for: .widget)
      }
    }
    .widgetURL(WidgetStore.link)
  }

  private func words(onPicture: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      if !onPicture {
        Text("On this day")
          .font(Roll.Typeface.label)
          .foregroundStyle(Roll.Palette.ink2)
      }
      Spacer(minLength: 0)
      Text(headline(onPicture: onPicture))
        .font(Roll.Typeface.title)
        .bold()
        .foregroundStyle(onPicture ? .white : Roll.Palette.ink)
        .minimumScaleFactor(0.7)
        .lineLimit(3)
      if let line = line(onPicture: onPicture) {
        Text(line)
          .font(Roll.Typeface.caption)
          .foregroundStyle(onPicture ? .white.opacity(0.9) : Roll.Palette.ink2)
          .lineLimit(2)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private func headline(onPicture: Bool) -> String {
    guard let day = entry.day else { return "Open Roll to see today" }
    if onPicture { return day.imageYear.map(String.init) ?? "On this day" }
    if day.done { return "Done for today" }
    return day.count == 0 ? "Nothing from this day" : day.countText
  }

  private func line(onPicture: Bool) -> String? {
    guard let day = entry.day else { return nil }
    let streak = ThisDay.streakText(day.streak)
    if onPicture { return streak ?? "On this day" }
    if day.done || day.count == 0 { return streak }
    return [ThisDay.yearsText(day.years), streak].compactMap { $0 }.joined(separator: " · ")
  }
}

#if DEBUG
/// A drawn stand-in for a favourite photo.
private let previewPicture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 675)).jpegData(withCompressionQuality: 0.8) { c in
  let colors = [UIColor.systemTeal.cgColor, UIColor.systemOrange.cgColor] as CFArray
  guard let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: nil) else { return }
  c.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 675), options: [])
}

#Preview("Small", as: .systemSmall) {
  OnThisDayWidget()
} timeline: {
  OnThisDayProvider.sample
  OnThisDayEntry(date: .now, day: .init(day: DayKey(.now), count: 8, countText: "8 photos", years: [2019, 2022],
                                        image: "a.jpg", imageYear: 2019, streak: 3), picture: previewPicture)
  OnThisDayEntry(date: .now, day: .init(day: DayKey(.now), count: 8, countText: "8 photos", years: [2019], done: true, streak: 4))
  OnThisDayEntry(date: .now, day: .init(day: DayKey(.now), count: 0, years: []))
  OnThisDayEntry(date: .now, day: nil)
}

#Preview("Medium", as: .systemMedium) {
  OnThisDayWidget()
} timeline: {
  OnThisDayEntry(date: .now, day: .init(day: DayKey(.now), count: 8, countText: "8 photos", years: [2019, 2022],
                                        image: "a.jpg", imageYear: 2019, streak: 3), picture: previewPicture)
  OnThisDayEntry(date: .now, day: .init(day: DayKey(.now), count: 24, countText: "21 photos and 3 videos",
                                        years: [2014, 2016, 2019, 2022], streak: 12))
}
#endif
