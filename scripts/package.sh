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
if [[ -n "${OOBLO_RELEASE_TAG:-}" && "$OOBLO_RELEASE_TAG" != "v$version" ]]; then
    echo "Tag $OOBLO_RELEASE_TAG does not match app version $version." >&2
    exit 1
fi
./scripts/verify-release.sh "$app"
mkdir -p "$app/Contents/Resources"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"

if [[ -n "$identity" ]]; then
    codesign --force --options runtime --timestamp --sign "$identity" \
        ${OOBLO_SIGNING_KEYCHAIN:+--keychain "$OOBLO_SIGNING_KEYCHAIN"} "$app"
    details="$(codesign --display --verbose=4 "$app" 2>&1)"
    if ! grep -q '^Authority=Developer ID Application:' <<< "$details"; then
        echo "Expected a Developer ID Application signature." >&2
        exit 1
    fi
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
    xcrun notarytool submit "$archive" --keychain-profile "$profile" \
        ${OOBLO_SIGNING_KEYCHAIN:+--keychain "$OOBLO_SIGNING_KEYCHAIN"} --wait
    xcrun stapler staple "$app"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$candidate/stapled.zip"
    mv "$candidate/stapled.zip" "$archive"
    notarized=yes
fi

(cd "$candidate" && shasum -a 256 "$asset" > "$asset.sha256")
(cd "$candidate" && shasum -a 256 -c "$asset.sha256")
ditto -x -k "$archive" "$candidate/verified"
verified="$candidate/verified/Ooblo.app"
./scripts/verify-release.sh "$verified"
codesign --verify --strict --deep "$verified"
if [[ "$notarized" == yes ]]; then
    xcrun stapler validate "$verified"
    spctl --assess --type execute "$verified"
fi

distribution="$notarized"
if [[ "$signature" == 'ad hoc' && "${OOBLO_ALLOW_ADHOC_DISTRIBUTION:-}" == 1 ]]; then
    distribution=yes
fi
/usr/bin/python3 - "$candidate" "$asset" "$version" "$distribution" <<'PY'
from pathlib import Path
import sys

candidate, asset, version = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
checksum = (candidate / (asset + ".sha256")).read_text().split()[0]
template = Path("packaging/ooblo.rb.in").read_text()
release_url = f"https://github.com/ddupg/ooblo/releases/download/v{version}/{asset}"
casks = {"local": (candidate / asset).as_uri()}
if sys.argv[4] == "yes":
    casks["distribution"] = release_url
for name, url in casks.items():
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
    xcrun lipo -archs "$app/Contents/MacOS/Ooblo"
} > "$candidate/build-info.txt"
printf 'Candidate written to %s\n' "$candidate"
