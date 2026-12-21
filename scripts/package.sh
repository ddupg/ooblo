#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
output="${1:-.build/Release}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
candidate="$(mktemp -d "$output/Ooblo-candidate.XXXXXX")"
identity="${OOBLO_DEVELOPER_ID:-}"
profile="${OOBLO_NOTARY_PROFILE:-}"

if [[ -n "$profile" && -z "$identity" ]]; then
    echo "A Developer ID Application identity is required to submit for notarization." >&2
    exit 1
fi

xcodebuild -quiet -project Ooblo.xcodeproj -scheme Ooblo -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$candidate/DerivedData" \
    -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO build
app="$candidate/DerivedData/Build/Products/Release/Ooblo.app"
info="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
build="$(plutil -extract CFBundleVersion raw "$info")"
test "$(plutil -extract LSUIElement raw "$info")" = true
xcrun lipo "$app/Contents/MacOS/Ooblo" -verify_arch arm64 x86_64
mkdir -p "$app/Contents/Resources"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"

if [[ -n "$identity" ]]; then
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
    signature='Developer ID'
else
    codesign --force --options runtime --sign - "$app"
    signature='ad hoc'
fi
codesign --verify --strict --deep "$app"

asset="Ooblo-$version-macos.zip"
archive="$candidate/$asset"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"

notarized=no
if [[ -n "$profile" ]]; then
    xcrun notarytool submit "$archive" --keychain-profile "$profile" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    codesign --verify --strict --deep "$app"
    spctl --assess --type execute "$app"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$candidate/stapled.zip"
    mv "$candidate/stapled.zip" "$archive"
    notarized=yes
fi

(cd "$candidate" && shasum -a 256 "$asset" > "$asset.sha256")
/usr/bin/python3 - "$candidate" "$asset" "$version" <<'PY'
from pathlib import Path
import sys

candidate, asset, version = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
checksum = (candidate / (asset + ".sha256")).read_text().split()[0]
template = Path("packaging/ooblo.rb.in").read_text()
release_url = f"https://github.com/ddupg/ooblo/releases/download/v{version}/{asset}"
for name, url in (("local", (candidate / asset).as_uri()), ("distribution", release_url)):
    directory = candidate / name
    directory.mkdir()
    (directory / "ooblo.rb").write_text(
        template.replace("@VERSION@", version).replace("@SHA256@", checksum).replace("@URL@", url)
    )
PY

{
    printf 'Version %s (build %s)\n' "$version" "$build"
    printf 'Source %s\n' "$(git rev-parse HEAD)"
    printf 'Signature %s\n' "$signature"
    printf 'Notarized %s\n' "$notarized"
    xcrun lipo "$app/Contents/MacOS/Ooblo" -archs
} > "$candidate/build-info.txt"
printf 'Candidate written to %s\n' "$candidate"
