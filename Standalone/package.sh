#!/usr/bin/env bash
set -euo pipefail

app_path=${1:?Provide the built MusicAttempt.app}
output_path=${2:?Provide the destination IPA filename}

if [[ ! -f "$app_path/Info.plist" || ! -x "$app_path/MusicAttempt" ]]; then
    printf 'Missing standalone app bundle at %s\n' "$app_path" >&2
    exit 1
fi

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/Payload" "$(dirname "$output_path")"
cp -R "$app_path" "$staging/Payload/MusicAttempt.app"

(
    cd "$staging"
    zip -Xqr MusicAttempt.ipa Payload
)
mv "$staging/MusicAttempt.ipa" "$output_path"
printf 'Built %s\n' "$output_path"
