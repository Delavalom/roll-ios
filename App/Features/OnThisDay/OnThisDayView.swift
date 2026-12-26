import OnThisDay
import Overview
import Ranking
import SwiftUI

/// Home's card: today's photos from earlier years. Gone on a day that has none.
struct OnThisDayCard: View {
  let model: OnThisDayModel

  var body: some View {
    if model.hasCard {
      NavigationLink(value: HomeRoute.onThisDay) {
        SuggestionCard(ids: model.today.left.prefix(3).map(\.id), symbol: "calendar", title: "On this day", detail: detail,
                       note: ThisDay.streakText(model.streak))
      }
      .buttonStyle(PressScale())
      .accessibilityIdentifier("home.card.onThisDay")
    }
  }

  private var detail: String {
    if !model.today.left.isEmpty { return "\(model.today.countText) · \(ThisDay.yearsText(model.today.years))" }
    return model.queued > 0 ? "\(model.queued.formatted()) queued to review" : "Done for today"
  }
}

/// Swiping through the day, with the pile's own stack, queue and Review & apply.
struct OnThisDayView: View {
  let model: OnThisDayModel

  var body: some View {
    let day = model.today.day
    SwipeReviewView(swipefile: OnThisDay.swipefile(created: 0), subtitle: subtitle,
                    deck: OnThisDayDeck(repositories: model.repositories, day: day, onEvent: { [model] event in
                      Task { await model.saw(event, in: day) }
                    }),
                    taken: Dictionary(model.today.rows.map { ($0.id, $0.created) }, uniquingKeysWith: { a, _ in a }))
      // A new day is a new deck: Roll was left open past midnight, or the widget opened it on yesterday's screen.
      .id(day)
  }

  private var subtitle: String {
    let date = model.today.day.start().formatted(.dateTime.month(.wide).day())
    let years = ThisDay.yearsText(model.today.years)
    return years.isEmpty ? date : "\(date) · \(years)"
  }
}
