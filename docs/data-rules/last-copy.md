# Last copy

Roll never deletes the last shot of a set, and when a delete leaves a set with one shot, deletes still waiting for that shot in any pile are taken off in the same write. A delete opened before Home has made the sets waits for them. Full stop.

Why: a set down to one shot is no set any more, so nothing protects it. A shot held back once, or also swiped away in another pile, stayed queued and went with the next apply. Its photo comes up again in the pile; swiping it away then is a new choice about the only one left.

Guard tests: `LastCopyTests` (CommitTests; piles applied one after another).
