# The results screen sorted the entire sweep once per row

## Summary

A completed sweep with a few hundred entries stalled when Simple mode opened.
The fix preserves the complete list, ranking, winner, failure explanations,
dividers and Advanced action; it does not cap or discard results.

## Root Cause

Both Simple result layouts eagerly created every row and evaluated a computed
sorted array inside each row to ask whether a separator belonged there.
With n entries that could sort n entries n additional times. Finishing the
sweep, not network throughput, was enough to reproduce the hitch.

## Detection & Prevention

* Rank once for the current result view. Ask for the last ID before entering
  the row closure, and build visible rows on demand. Don't keep an unbounded
  cross-run cache or hide a performance problem by dropping results.
* Mount the actual panels (not just a sorting microbenchmark). Measure fresh
  mount + paint, selection + paint, settled open and closed physical footprint,
  idle process CPU, repeated teardown, and a complete viewport-by-viewport
  scroll. A fast initial window alone does not establish a low memory ceiling.
* Verify the outcome by reading the actual initial and last painted rows,
  footer action, all-failed notice, and selected-target details. See the
  [offline fixture and results](../harness/native-results/README.md).

## Evidence

With 384 synthetic routes the old Simple screen took roughly 0.7 seconds to
mount and paint; lazy rows with one ranking pass reduced that to tens of
milliseconds. Advanced selection timing includes forced bitmap painting and
is a control, not a claim about hardware input latency. Heavy scrolling can
still grow SwiftUI and drawing caches; do not conclude zero RAM or no leaks.
