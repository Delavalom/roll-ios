import Commit
import Store
import Testing

struct DeleteSummaryTests {
  private func summary(_ records: [AssetRecord]) -> DeleteSummary {
    let plan = CommitPlanner.plan(
      queued: records.map { CF.decision("d", $0.id) }, records: CF.byId(records), swipefiles: CF.byId([CF.swipefile("d")]),
      isPro: true, quotaRemaining: .max)
    return DeleteSummary(plan: plan, records: records + [CF.asset("other", mediaType: 2)])
  }

  @Test func namesWhatGoes() {
    #expect(summary([CF.asset("a")]).things == "1 photo")
    #expect(summary([CF.asset("a"), CF.asset("b")]).things == "2 photos")
    #expect(summary([CF.asset("a", mediaType: 2)]).things == "1 video")
    #expect(summary([CF.asset("a", mediaType: 2), CF.asset("b")]).things == "2 items")
  }

  @Test func countsFavorites() {
    var favorite = CF.asset("a")
    favorite.isFavorite = true
    #expect(summary([CF.asset("b")]).favoritesText == "No favorites in here.")
    #expect(summary([favorite, CF.asset("b")]).favoritesText == "1 favorite is in here.")
  }

  @Test(arguments: [(1, 1), (500, 1), (501, 2), (1_716, 4)])
  func saysHowOftenIOSAsks(count: Int, prompts: Int) {
    let s = summary((0..<count).map { CF.asset("p\($0)") })
    #expect(s.prompts == prompts)
    #expect(s.promptsText.contains("times") == (prompts > 1))
  }
}
