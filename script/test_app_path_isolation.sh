#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/routesweep-qa-XXXXXXXX)
trap 'rm -rf -- "$root"' EXIT
swiftc -warnings-as-errors -parse-as-library RouteSweep/Sources/Core/AppPaths.swift Tests/AppPathIsolationTests.swift -o "$root/check"
ROUTESWEEP_QA_ROOT="$root" "$root/check"
# Do not test a real profile: an invalid synthetic path must refuse before any file access.
# The assertion is deliberately disabled in the invalid witness; use a child process.
python3 - "$root" <<'PY'
import os, subprocess, sys
root=sys.argv[1]
env=dict(os.environ,ROUTESWEEP_QA_ROOT=root+'/invalid-child')
result=subprocess.run([root+'/check'],env=env,capture_output=True,text=True)
assert result.returncode != 0 and 'ROUTESWEEP_QA_ROOT must be' in result.stderr
print('PASS: invalid QA root refuses, no real app fallback')
PY
