import Foundation
import Testing
@testable import Entitlements

/// The guard for docs/data-rules/customer-counts.md: a test run never gets the production RevenueCat key.
struct PurchaseKeyTests {
  static let production = "appl_fake"
  static let testStore = "test_fake"

  struct Run: Sendable, CustomTestStringConvertible {
    let name: String
    var arguments: [String] = []
    var isSimulator = false
    var isPreview = false
    var testStoreKey: String? = PurchaseKeyTests.testStore

    var testDescription: String { name }
    var key: String? {
      PurchaseKey.choose(arguments: ["Roll"] + arguments, isSimulator: isSimulator, isPreview: isPreview,
                         publicKey: PurchaseKeyTests.production, testStoreKey: testStoreKey)
    }
  }

  static let testRuns = [
    Run(name: "simulator, no arguments", isSimulator: true),
    Run(name: "simulator, UI test", arguments: ["-UITestSkipPaywall"], isSimulator: true),
    Run(name: "simulator, QA", arguments: ["-QAMetrics"], isSimulator: true),
    Run(name: "iPhone, UI test", arguments: ["-UITestOpen", "paywall"]),
    Run(name: "iPhone, the scheme's one-string argument", arguments: ["-UITestOpen paywall"]),
    Run(name: "iPhone, QA", arguments: ["-QAAlbum", "Roll QA"]),
    Run(name: "iPhone, Xcode preview", isPreview: true),
    Run(name: "Test Store asked for, production key in its place", arguments: ["-RCTestStore"], isSimulator: true,
        testStoreKey: production),
  ]

  @Test(arguments: testRuns) func aTestRunNeverGetsTheProductionKey(_ run: Run) {
    #expect(run.key != Self.production)
  }

  /// The number in the pull request's data-win block.
  @Test func countsTestRunsWithTheProductionKey() {
    let count = Self.testRuns.count { $0.key == Self.production }
    print("test runs with the production key: \(count) of \(Self.testRuns.count)")
    #expect(count == 0)
  }

  /// The Test Store is an app in the same RevenueCat project, so its customers are counted too: having its key set
  /// isn't enough, a run has to ask for it.
  @Test(arguments: testRuns.filter { !$0.arguments.contains("-RCTestStore") })
  func withoutAskingATestRunGetsNoKeyAtAll(_ run: Run) {
    #expect(run.key == nil)
  }

  @Test(arguments: [true, false], [[], ["-UITestOpen", "paywall"], ["-QAMetrics"]])
  func askingForTheTestStoreGetsItsKey(isSimulator: Bool, others: [String]) {
    #expect(Run(name: "", arguments: others + ["-RCTestStore"], isSimulator: isSimulator).key == Self.testStore)
  }

  @Test(arguments: [nil, "", "  ", "$(RC_TEST_STORE_KEY)"])
  func anUnsetTestStoreKeyIsNoKeyNotTheProductionOne(_ unset: String?) {
    #expect(Run(name: "", arguments: ["-RCTestStore"], testStoreKey: unset).key == nil)
  }

  @Test func anIPhoneWithoutTestArgumentsGetsTheProductionKey() {
    #expect(Run(name: "").key == Self.production)
    #expect(Run(name: "", arguments: ["-onboardingComplete", "YES"]).key == Self.production)
  }

  @Test(arguments: [(nil, nil), ("", nil), (" \n", nil), ("$(RC_PUBLIC_KEY)", nil), (" appl_fake\n", "appl_fake")])
  func theProductionKeyIsTrimmedAndAnUnsetOneIsNoKey(_ raw: String?, _ expected: String?) {
    #expect(PurchaseKey.choose(arguments: [], isSimulator: false, isPreview: false, publicKey: raw,
                               testStoreKey: nil) == expected)
  }

  /// The choice above only helps if the app uses it: RevenueCat is configured in one place, with the key it chose.
  @Test func theAppConfiguresRevenueCatOnlyWithTheChosenKey() throws {
    let code = try Self.swiftFiles(in: "App").map(\.code).joined(separator: "\n")
    func count(_ needle: String) -> Int { code.components(separatedBy: needle).count - 1 }
    #expect(count("Purchases.configure(") == 1)
    #expect(count("entitlements.configure(apiKey: Entitlements.apiKeyFromInfoPlist())") == 1)
    #expect(count("ntitlements.configure(") == 1)
    #expect(count("PurchaseKey.choose(") == 1)
    #expect(count("\"RCPublicKey\"") == 1)
  }

  /// On an iPhone only the launch arguments tell a UI test from a person, so every test launch has to carry one.
  @Test(arguments: ["UITests", "scripts/demo"]) func everyUITestLaunchSaysItIsATest(_ folder: String) throws {
    var launches = 0
    for file in try Self.swiftFiles(in: folder) {
      for app in file.code.components(separatedBy: "= XCUIApplication()").dropFirst() {
        launches += 1
        let setUp = app.components(separatedBy: ".launch()")[0]
        #expect(setUp.contains("\"-UITest") || setUp.contains("\"-QA"), "\(file.name): \(setUp.prefix(200))")
      }
    }
    #expect(launches > 0)
  }

  /// The Swift files of a folder at the repo root.
  static func swiftFiles(in folder: String) throws -> [(name: String, code: String)] {
    let root = URL(filePath: #filePath).appending(path: "../../../../../\(folder)").standardizedFileURL
    return try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
      .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
      .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
  }
}
