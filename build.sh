#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --package ) ]]; then
    echo "Usage: ./build.sh [--package]" >&2
    exit 2
fi
mkdir -p .build
stage="$(mktemp -d "$PWD/.build/app.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/WhisprKai.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
plutil -lint Info.plist
cp Info.plist "$bundle/Contents/"
executable="$bundle/Contents/MacOS/WhisprKai"
if [[ "${1:-}" == --package ]]; then
    for arch in arm64 x86_64; do
        echo "Building $arch"
        SWIFT_ARCH="$arch" Scripts/compile -O -j 4 -module-name WhisprKai Sources/*.swift -o "$stage/$arch"
    done
    xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$executable"
else
    Scripts/compile -O -j 4 Sources/*.swift -o "$executable"
fi
Scripts/compile Scripts/Icon.swift -o .build/icon
.build/icon logo.png "$bundle/Contents/Resources"
cp logo.png "$bundle/Contents/Resources/"
Scripts/sign "$bundle"
chmod 755 "$bundle/Contents/_CodeSignature"
chmod 644 "$bundle/Contents/_CodeSignature/CodeResources"
verify_local() {
    if [[ -z "${SIGN_IDENTITY:-}" || "$SIGN_IDENTITY" == "-" ]]; then
        /usr/bin/python3 Scripts/verify-local.py "$1"
    fi
}
# A headless build host may not have the system trust service, even for Apple tools.
if codesign --verify /usr/bin/true 2>/dev/null; then
    codesign --verify --strict --verbose=2 "$bundle"
else
    echo "macOS trust service unavailable. Skipping the system trust check." >&2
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
fi
if [[ "${1:-}" == --package ]]; then
    archive=WhisprKai-macOS.zip
    ditto -c -k --norsrc --noextattr --keepParent "$bundle" "$stage/$archive"
    ditto -x -k "$stage/$archive" "$stage/check"
    unpacked="$stage/check/WhisprKai.app"
    diff -r "$bundle" "$unpacked"
    binary="$unpacked/Contents/MacOS/WhisprKai"
    [[ -x "$binary" ]]
    xcrun lipo "$binary" -verify_arch arm64 x86_64
    # Verify each signed slice against the resources actually shipped in the ZIP.
    mv "$binary" "$stage/universal"
    for arch in arm64 x86_64; do
        xcrun lipo "$stage/universal" -thin "$arch" -output "$binary"
        [[ "$(requirement "$unpacked")" == "$new" ]]
        verify_local "$unpacked"
    done
    mkdir -p dist
    (cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")
    mv "$stage/$archive" "$stage/$archive.sha256" dist/
    # Only reuse an archive for publication if it came from a clean checkout.
    rm -f .build/package-revision
    if git rev-parse --verify HEAD >/dev/null 2>&1 && [[ -z "$(git status --porcelain)" ]]; then
        git rev-parse HEAD > .build/package-revision
        shasum -a 256 "dist/$archive" "dist/$archive.sha256" >> .build/package-revision
    fi
    echo "Built $PWD/dist/$archive"
    exit 0
fi
verify_local "$bundle"
if [[ -e WhisprKai.app ]]; then mv WhisprKai.app "$stage/previous.app"; fi
if ! mv "$bundle" WhisprKai.app; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" WhisprKai.app; fi
    exit 1
fi
echo "Built $PWD/WhisprKai.app"
