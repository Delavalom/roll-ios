import Foundation

/// Which RevenueCat key a run gets, or nil for none (free tier only). RevenueCat adds a customer for every new
/// install that has a key, so a test run must never get the production one (docs/data-rules/customer-counts.md).
public enum PurchaseKey {
  /// - A simulator or an Xcode preview: none.
  /// - DEBUG `-UITest…` and `-QA…` launches, on an iPhone too: none.
  /// - DEBUG `-RCTestStore`, anywhere: the Test Store key, or none when it isn't set. The Test Store is an app in the
  ///   same RevenueCat project, so its customers are counted too: a run only gets it by asking.
  /// - Anything else (an iPhone: App Store, TestFlight, or a plain DEBUG run): the production key.
  public static func choose(arguments: [String], isSimulator: Bool, isPreview: Bool, publicKey: String?,
                            testStoreKey: String?) -> String? {
    #if DEBUG
    if arguments.contains("-RCTestStore") {
      // The prefix is how RevenueCat itself tells a Test Store key: a production key pasted in its place is refused.
      return usable(testStoreKey).flatMap { $0.hasPrefix("test_") ? $0 : nil }
    }
    if arguments.contains(where: { $0.hasPrefix("-UITest") || $0.hasPrefix("-QA") }) { return nil }
    #endif
    return isSimulator || isPreview ? nil : usable(publicKey)
  }

  /// Trimmed; nil when Team.xcconfig left it empty or the build setting was never filled in.
  private static func usable(_ key: String?) -> String? {
    guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty, !key.hasPrefix("$(")
    else { return nil }
    return key
  }
}
