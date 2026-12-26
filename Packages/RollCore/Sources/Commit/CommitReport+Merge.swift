extension CommitReport {
  /// Squished copies still sit next to their originals. Planning the queue again now would squish those originals twice.
  public var hasUnsettledCopies: Bool {
    !pendingSquishCopies.isEmpty || !squishSkipped.isEmpty || !squishUnregistered.isEmpty
  }

  /// One report for two runs of the same sheet, `next` after this one. A squish that failed and was tried again has only
  /// its last answer.
  public func followed(by next: CommitReport) -> CommitReport {
    var both = self
    both.deleted += next.deleted
    both.addedToAlbums.merge(next.addedToAlbums) { $0 + $1 }
    both.alreadyInAlbums.merge(next.alreadyInAlbums) { $0 + $1 }
    both.squished += next.squished
    both.squishSkipped += next.squishSkipped
    both.squishUnregistered += next.squishUnregistered
    both.squishBlockedByQuota += next.squishBlockedByQuota
    let triedAgain = Set((next.squished + next.squishSkipped + next.squishUnregistered + next.pendingSquishCopies).map(\.assetID)
      + next.squishFailures.map(\.assetID))
    both.squishFailures.removeAll { triedAgain.contains($0.assetID) }
    both.squishFailures += next.squishFailures
    both.leftoverCopyIDs += next.leftoverCopyIDs
    both.pendingSquishCopies += next.pendingSquishCopies
    both.squishUnavailable += next.squishUnavailable
    both.quotaSpent += next.quotaSpent
    return both
  }
}
