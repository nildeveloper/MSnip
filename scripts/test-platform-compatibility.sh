#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-build.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/msnip-platform-test.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
triple="$(uname -m)-apple-macosx$(macos_deployment_target)"
swiftc -swift-version 5 -target "$triple" -parse-as-library \
    Sources/MSnip/System/AppKitCompatibility.swift \
    Sources/MSnip/Overlay/OverlayRefreshDriver.swift \
    scripts/PlatformCompatibilityTests.swift -o "$work/PlatformCompatibilityTests"
"$work/PlatformCompatibilityTests"
