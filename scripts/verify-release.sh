#!/bin/bash
set -euo pipefail

app="$1"
info="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/Ooblo"
test "$(plutil -extract LSUIElement raw "$info")" = true
test "$(plutil -extract LSMinimumSystemVersion raw "$info")" = 14.0

test "$(plutil -extract CFBundleIconName raw "$info")" = AppIcon
test -s "$app/Contents/Resources/AppIcon.icns"

for arch in arm64 x86_64; do
    build_info="$(xcrun vtool -arch "$arch" -show-build "$binary")"
    minimum_os="$(awk '$1 == "minos" {print $2}' <<< "$build_info")"
    if [[ "$minimum_os" != 14.0 ]]; then
        printf '%s must target macOS 14.0, found %s\n' "$arch" "$minimum_os" >&2
        exit 1
    fi
    printf '%s targets macOS %s\n' "$arch" "$minimum_os"
done
