#!/bin/sh
# Release runners only: imports the Developer ID Application certificate into a
# throwaway keychain and hands its identity name to later steps.
set -eu
: "${MACOS_APPLICATION_P12:?}" "${MACOS_P12_PASSWORD:?}"
: "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}"
keychain="$RUNNER_TEMP/release.keychain-db"
password=$(openssl rand -hex 24)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
printf '%s' "$MACOS_APPLICATION_P12" | base64 -d > "$RUNNER_TEMP/application.p12"
security import "$RUNNER_TEMP/application.p12" -k "$keychain" -P "$MACOS_P12_PASSWORD" -T /usr/bin/codesign
rm -f "$RUNNER_TEMP/application.p12"
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" login.keychain-db
app=$(security find-identity -v "$keychain" | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
[ -n "$app" ] || { echo 'Developer ID certificate not found after import' >&2; exit 1; }
echo "GR_APP_IDENTITY=$app" >> "$GITHUB_ENV"
echo "GR_SIGN_IDENTITY=$app" >> "$GITHUB_ENV"
