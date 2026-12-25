#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dest=$(mktemp -d)
trap 'rm -rf "$dest"' EXIT
xcrun swiftc -j 4 -parse-as-library RouteSweep/Sources/{Models,Theme,AppState}.swift RouteSweep/Sources/{Core,Providers,UI}/*.swift Tests/ResultPresentationTests.swift -o "$dest/test"
"$dest/test"
