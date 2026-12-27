# 015 — Repeated plan materialization and insufficient release fixture isolation

## Summary
Repeated count/ETA/target reads recompiled the same catalog; country selection wrote partial states repeatedly. Release packaging accepted dirty input, truncated provenance, existing archive and late output races, and continued after signing failure. Some native tests used default disk paths or optionally inspected installed signatures.

## Root Cause
Planning was a computed projection without revision ownership, and individual country mutations published every intermediate set. The packager staged directly into public output, re-read mutable source and swallowed signing errors. Preferences alone did not redirect independent history/catalog/log storage.

## Detection & Prevention
Cache only the immutable current plan, invalidate on every dependency and publish only complete selections. `test_lean_plan.sh` tests exact matches, cancellation and ownership. `test_app_path_isolation.sh` proves all seven paths remain under an explicit disposable root and rejects invalid roots. `test.sh` defaults to offline synthetic execution; vendor signature checks are a separate held gate. `script/tests/test_package_release.py` builds tiny fabricated app slices and checks clean committed source, complete receipt, late output, existing archive and failed signature. Build from `git archive` and publish the complete set with a single same-volume exclusive rename. No installation.

## Evidence
Five baseline package cases failed; all five corrected cases passed. Matched 384-location/768-target repeated read test and complete-selection notification counts are recorded in the private lean runtime handoff. No real VPN or user data. Hidden native shell and allocation/wire evidence are not installed-app/native Windows measurements.
