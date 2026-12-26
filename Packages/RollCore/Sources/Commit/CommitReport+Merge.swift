extension CommitReport {
  /// One report for two runs of the same sheet, `next` after this one.
  public func followed(by next: CommitReport) -> CommitReport {
    var both = self
    both.deleted += next.deleted
    both.addedToAlbums.merge(next.addedToAlbums) { $0 + $1 }
    both.alreadyInAlbums.merge(next.alreadyInAlbums) { $0 + $1 }
    both.squished += next.squished
    both.squishSkipped += next.squishSkipped
    both.squishUnregistered += next.squishUnregistered
    both.squishBlockedByQuota += next.squishBlockedByQuota
    both.squishFailures += next.squishFailures
    both.leftoverCopyIDs += next.leftoverCopyIDs
    both.pendingSquishCopies += next.pendingSquishCopies
    both.squishUnavailable += next.squishUnavailable
    both.quotaSpent += next.quotaSpent
    return both
  }
}
