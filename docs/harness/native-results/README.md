# Standalone macOS results: lean-runtime fixture

This is a release-optimized diagnostic of the real SwiftUI results panels,
not the installed app, an Instruments leak trace or a live sweep. It compiles
a separate executable with test-only result seeding, an entirely temporary
disk-path implementation, disposable preferences and fake providers for every
kind. Each mode runs in a separate process with outbound IP traffic and
real RouteSweep storage paths denied. The 960 × 640 borderless window is
never ordered front or made key; its process prohibits activation.

## Repeat from this checkout

Only the two disposable source inputs differ between a matched baseline and
candidate. The fixture and compiler flags come from this checkout for both.
Run on the same Mac, record its OS/compiler, and keep machine load comparable.

```sh
baseline=$(mktemp -d)
git archive ae0e68a RouteSweep/Sources | tar -xf - -C "$baseline"
bash script/test_native_result_perf.sh "$baseline" all 384 6 2
bash script/test_native_result_perf.sh . all 384 6 2
bash script/test_native_result_perf.sh "$baseline" scroll-simple 384 3 0.25
bash script/test_native_result_perf.sh . scroll-simple 384 3 0.25
bash script/test_native_result_perf.sh . proof 384 1 0.25
```

* `all`: open/close Simple with a mixed outcome, Simple with every route
  failed, and Advanced. A fresh process is used for each. Each cycle creates
  and paints a hosting view, samples settled idle CPU while mounted and
  after teardown, and verifies that the view was deallocated. Advanced
  selects six native table rows and forces a complete bitmap paint each time.
* `scroll-simple`: take overlapping 80%-viewport steps until the final
  page, painting every step; report elapsed time (includes 12 ms settling
  per step) and sampled process physical footprint. Not peak allocation.
* `proof`: local Vision OCR asserts actual winner, bottom row, Advanced action,
  all-failed notice and selected target. **Do not use these memory figures
  for benchmarking:** OCR brings additional frameworks and model data in.
* Footprint is macOS `ri_phys_footprint`, in MiB. CPU is change in the
  process's user + system CPU time divided by wall time (100% = one core).
  The closed measurement deliberately retains the same result model but
  releases the window and view. Framework caches need not return to a
  cold process footprint. Offscreen metrics exclude foreground WindowServer
  compositing, physical input and real provider work.

See [the measured samples](samples.txt). The full-traversal measurement
matters: a small first viewport is **not** a small worst case.
