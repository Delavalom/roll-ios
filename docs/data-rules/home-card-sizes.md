# Home card sizes

Every category size on Home, in Ask's cleared line and in Home's "cleared so far" total comes from `Overview/SizeWording`, names the bytes it counts, and
says "in iCloud" only for originals that were checked; unchecked ones are "not checked yet". Full stop.

Why: on a real library (2026-12-26) Home called 2,530 screenshots "in iCloud" that nobody had checked, and sized 6,628
similar shots (about 27 GB) as a bare "about 141 MB".

Guard tests: `SizeWordingTests` (`uncheckedPhotosAreNeverCalledInICloud`, `aSizeIsNeverBare`), `ClearedTests`.
