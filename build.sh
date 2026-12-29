#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
stage="$(mktemp -d "$PWD/.build/app.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/WhisprKai.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
plutil -lint Info.plist
cp Info.plist "$bundle/Contents/"
Scripts/compile -O -j 4 Sources/*.swift -o "$bundle/Contents/MacOS/WhisprKai"
Scripts/compile Scripts/Icon.swift -o .build/icon
.build/icon "$bundle/Contents/Resources/WhisprKai.icns"
Scripts/sign "$bundle"
if [[ -z "${SIGN_IDENTITY:-}" || "$SIGN_IDENTITY" == "-" ]]; then
    /usr/bin/python3 Scripts/verify-local.py "$bundle"
fi
# A headless build host may not have the system trust service, even for Apple tools.
if codesign --verify /usr/bin/true 2>/dev/null; then
    codesign --verify --strict --verbose=2 "$bundle"
else
    echo "macOS trust service unavailable. Run codesign --verify --strict WhisprKai.app in a desktop session." >&2
fi
requirement() {
    codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'
}
new="$(requirement "$bundle")"
[[ -n "$new" ]] || { echo "No persistent signing identity" >&2; exit 1; }
if [[ -e WhisprKai.app ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw WhisprKai.app/Contents/Info.plist)" == local.felbus.WhisprKai ]]
    old="$(requirement WhisprKai.app)"
    if [[ -n "$old" && "$old" != "$new" ]]; then
        echo "WhisprKai’s signing identity changed. Restore the original .signing directory or signing identity before updating." >&2
        exit 1
    fi
    mv WhisprKai.app "$stage/previous.app"
fi
if ! mv "$bundle" WhisprKai.app; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" WhisprKai.app; fi
    exit 1
fi
echo "Built $PWD/WhisprKai.app"
