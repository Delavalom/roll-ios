import Overview
import Ranking
import SwiftUI

/// Home's card: the month to go through next, and how many are done.
struct MonthsCard: View {
  let model: MonthsModel

  var body: some View {
    if !model.months.isEmpty {
      NavigationLink(value: HomeRoute.months) {
        SuggestionCard(ids: model.fan, symbol: "calendar.badge.checkmark", title: "Month by month", detail: detail,
                       note: Months.progressText(model.months))
      }
      .buttonStyle(PressScale())
      .accessibilityIdentifier("home.card.months")
    }
  }

  private var detail: String {
    if let next = model.current { return "\(next.key.title()) · \(next.left.formatted()) to go" }
    return model.queued > 0 ? "\(model.queued.formatted()) queued to review" : "Nothing left to go through"
  }
}

/// Every month, newest first, by year. A tap opens its cards.
struct MonthsView: View {
  let model: MonthsModel
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var committing = false

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Roll.Space.l) {
        header
        ForEach(years, id: \.year) { year in
          VStack(alignment: .leading, spacing: Roll.Space.xs) {
            SectionLabel(String(year.year)).padding(.horizontal, Roll.Space.xxs)
            RollGroup {
              ForEach(year.months) { MonthRowView(month: $0) }
            }
          }
        }
      }
      .padding(.horizontal, Roll.Space.page)
      .padding(.bottom, Roll.Space.xl)
    }
    .rollPage()
    .navigationTitle("Month by month")
    .toolbar(.visible, for: .navigationBar)
    .toolbarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) { Text("") }
      ToolbarItem(placement: .topBarLeading) {
        Button("Back", systemImage: "chevron.left") { dismiss() }.buttonStyle(.rollCircle)
      }
    }
    .navigationBarBackButtonHidden(true)
    .toolbar(.hidden, for: .tabBar)
    .task { await model.refresh() }
    .sheet(isPresented: $committing, onDismiss: { Task { await model.refresh() } }) {
      CommitSheet(app: app, swipefileIds: [SystemSwipefile.monthsId])
    }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: Roll.Space.s) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Month by month").rollTitle().accessibilityAddTraits(.isHeader)
        Text(Months.progressText(model.months) ?? "Pick a month. Each one is a small pile that ends.")
          .font(Roll.Typeface.subhead)
          .foregroundStyle(.rollInk2)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("months.progress")
      }
      if !model.months.isEmpty {
        RollProgressBar(value: Double(model.months.count(where: \.isDone)) / Double(model.months.count))
      }
      // Done months don't open, so what's still queued from them is applied from here.
      if model.queued > 0 {
        Button("Review & apply · \(model.queued.formatted()) \(model.queued == 1 ? "item" : "items")") { committing = true }
          .buttonStyle(.rollSecondary)
          .accessibilityIdentifier("months.review")
      }
    }
    .padding(.top, Roll.Space.xs)
  }

  private var years: [(year: Int, months: [Months.Month])] {
    Dictionary(grouping: model.months, by: \.key.year).sorted { $0.key > $1.key }.map { (year: $0.key, months: $0.value) }
  }
}

private struct MonthRowView: View {
  let month: Months.Month

  var body: some View {
    // A done month has no cards left: it stays in the list, quieter, and doesn't open.
    if month.isDone {
      RollRow(symbol: "checkmark", title: month.key.name(), detail: count, trailing: "Done")
        .opacity(0.55)
        .accessibilityIdentifier("months.\(month.key)")
    } else {
      NavigationLink(value: HomeRoute.month(month)) {
        RollRow(symbol: "calendar", title: month.key.name(), detail: count,
                trailing: month.left < month.count ? "\(month.left.formatted()) left" : nil, showsChevron: true)
      }
      .buttonStyle(PressScale())
      .accessibilityIdentifier("months.\(month.key)")
    }
  }

  private var count: String { "\(month.count.formatted()) \(month.count == 1 ? "item" : "items")" }
}

/// Swiping through one month, with the pile's own stack, queue and Review & apply, then the next one.
struct MonthView: View {
  let model: MonthsModel
  /// As it was when it opened.
  let month: Months.Month
  let open: (Months.Month) -> Void

  var body: some View {
    SwipeReviewView(swipefile: Months.swipefile(created: 0, name: month.key.title()),
                    deck: MonthDeck(repositories: model.repositories, month: month.key),
                    run: SwipeRun(count: month.left, doneTitle: "\(month.key.name()) is done", next: next))
      .id(month.key)
      .task { await model.refresh() }
  }

  private var next: SwipeRun.Next? {
    Months.next(after: month.key, in: model.months).map { next in
      SwipeRun.Next(title: "Next: \(next.key.title())") { open(next) }
    }
  }
}
