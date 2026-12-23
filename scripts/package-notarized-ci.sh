#!/bin/bash
set -euo pipefail

: "${RUNNER_TEMP:?}" "${OOBLO_DEVELOPER_ID:?}" "${OOBLO_CERTIFICATE_BASE64:?}"
: "${OOBLO_CERTIFICATE_PASSWORD:?}" "${APPLE_ID:?}" "${APPLE_TEAM_ID:?}" "${APPLE_APP_PASSWORD:?}"

# Keep the signing key and notary profile out of the runner's login keychain.
private="$(mktemp -d "$RUNNER_TEMP/ooblo-signing.XXXXXX")"
export OOBLO_SIGNING_KEYCHAIN="$private/signing.keychain-db"
export OOBLO_NOTARY_PROFILE=ooblo-ci
cleanup() {
    security delete-keychain "$OOBLO_SIGNING_KEYCHAIN" || true
    rm -rf "$private"
}
trap cleanup EXIT

password="$(openssl rand -hex 32)"
security create-keychain -p "$password" "$OOBLO_SIGNING_KEYCHAIN"
security unlock-keychain -p "$password" "$OOBLO_SIGNING_KEYCHAIN"
printf '%s' "$OOBLO_CERTIFICATE_BASE64" | base64 -D > "$private/certificate.p12"
security import "$private/certificate.p12" -k "$OOBLO_SIGNING_KEYCHAIN" \
    -P "$OOBLO_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$OOBLO_SIGNING_KEYCHAIN"
xcrun notarytool store-credentials "$OOBLO_NOTARY_PROFILE" --keychain "$OOBLO_SIGNING_KEYCHAIN" \
    --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD"
unset OOBLO_CERTIFICATE_BASE64 OOBLO_CERTIFICATE_PASSWORD APPLE_ID APPLE_TEAM_ID APPLE_APP_PASSWORD
./scripts/package.sh "$@"
