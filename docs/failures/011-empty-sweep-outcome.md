# Stopping before the first result hid the run

## Summary
Pressing Stop immediately took both result panels back to onboarding. A partly completed Simple run could also present a winner before the check had finished.

## Root Cause
A sweep can legitimately have scheduled and canceled counts with zero measurement rows. The views used an empty results array alone to identify a new session, and Simple chose a winner upon receiving the first usable row.

## Detection & Prevention
Run `bash script/test_result_presentation.sh`. With a synthetic provider and isolated preferences it starts two routes, stops synchronously before any measurement, and uses on-device OCR on the actual Simple and Advanced panels in an unshown native window. A run in progress should not use the terminal-winner view. Only show presets before a run or after explicitly clearing its disposition.

## Evidence
Previously both panels painted the preset buttons after the stop. Now both show “Stopped by user” and “2 canceled” with no measured routes. No VPN tunnel, real provider or network probe was used.
