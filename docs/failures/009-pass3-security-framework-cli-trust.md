# Failure 009: Plist-Only CLI Validation Allowed Spoofed Bundles and Unexpected In-App Executables

## Summary
Independent security review of Pass-2 `VPNClientLocator.validateOfficialCLIPath` reproduced three defects in a disposable fake trusted root:
1. An unsigned fake `.app` bundle with spoofed `CFBundleIdentifier = com.windscribe.client` in `Info.plist` passed as `.verified`.
2. An arbitrary executable (`Contents/MacOS/unexpected-arbitrary-helper`) inside a bundle passed as `.verified`.
3. Even the GUI binary (`/Applications/Windscribe.app/Contents/MacOS/Windscribe`, not `windscribe-cli`) inside the real signed app passed as `.verified`.

## Root Cause
- `validateOfficialCLIPath` relied on unsealed `Info.plist` `CFBundleIdentifier` strings without cryptographic code-signature verification (`Security.framework`).
- It did not enforce an exact executable filename allowlist, allowed bundle subdirectory constraint, or non-world-writable parent/bundle directory checks, and `resolveValidatedCLI` still permitted fuzzy substring discovery.

## Detection & Prevention
- Observed real locally installed official Developer ID signatures via read-only `codesign -dv --verbose=4` (never guessed Team IDs):
  - Windscribe (`/Applications/Windscribe.app` v2.25.8): Team `GYZJYS7XUG`, signed bundle ID `com.windscribe.client`, CLI `Contents/MacOS/windscribe-cli`.
  - ExpressVPN (`/Applications/ExpressVPN.app` v14.3.1): Team `TC292Y5427`, signed bundle ID `com.express.vpn`, CLI `Contents/MacOS/expressvpnctl`.
- Added `VendorSigningPolicy` + `AppleSecurityCodeTrustVerifier` (`Security.framework`: `SecStaticCodeCheckValidityWithErrors` with `kSecCSStrictValidate` against `anchor apple generic` + Developer ID certificate OIDs + verified Team ID on BOTH the enclosing `.app` bundle and the CLI binary, plus cryptographically sealed `kSecCodeInfoIdentifier` & `kSecCodeInfoTeamIdentifier` checks). Production always uses `AppleSecurityCodeTrustVerifier` with zero env/defaults bypass; isolated tests inject `CodeTrustVerifying` explicitly.
- Enforced exact executable filename allowlists (`windscribe-cli`; `expressvpnctl`/`expressvpn`), allowed relative subdirs (`Contents/MacOS`, `Contents/Helpers`, `Contents/Resources/bin`), removed fuzzy CLI discovery, and rejected world-writable files/parent dirs/bundles.
- Verified in `RS-16` and packaged Pass-3 `RouteSweep.app --acceptance-fixture` (negative: unsigned spoof, ad-hoc signed spoof, unexpected executable, wrong subdir, tampered persisted defaults, GUI binary in real app, cross-team CLI, empty Team ID, world-writable binary/dir, symlink escape; positive: real read-only `/Applications/Windscribe.app/Contents/MacOS/windscribe-cli` and `/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl`).
- **Windows limitation (not verified):** Official Windows vendor `.exe` binaries are not present on this macOS host to observe authentic Authenticode publisher subjects/thumbprints; Windows CLI trust verification and physical Windows GUI remain unverified.
