#!/usr/bin/env bash
set -euo pipefail

project=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}
if [[ -z "$sdk" ]]; then
    printf 'Set ANDROID_SDK_ROOT to an SDK with platform 35 and build-tools 35.0.0.\n' >&2
    exit 1
fi
tools="$sdk/build-tools/35.0.0"
platform="$sdk/platforms/android-35/android.jar"
javac=${JAVA_HOME:+$JAVA_HOME/bin/}javac
keytool=${JAVA_HOME:+$JAVA_HOME/bin/}keytool
build="$project/build"
output=${1:-"$project/../packages/MusicAttempt.apk"}
mkdir -p "$build" "$(dirname "$output")"
work=$(mktemp -d "$build/apk.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/classes" "$work/dex"

"$tools/aapt2" compile --dir "$project/res" -o "$work/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest "$project/AndroidManifest.xml" \
    -A "$project/../Modules" -o "$work/resources.apk" "$work/resources.zip"

find "$project/src" -type f -name '*.java' | sort > "$work/sources"
"$javac" --release 8 -classpath "$platform" -d "$work/classes" @"$work/sources"
(cd "$work/classes" && zip -q -r "$work/classes.jar" .)
"$tools/d8" --release --min-api 26 --lib "$platform" --output "$work/dex" "$work/classes.jar"
(cd "$work/dex" && zip -q "$work/resources.apk" classes.dex)
"$tools/zipalign" -f 4 "$work/resources.apk" "$work/aligned.apk"

# Keep the debug key local so a rebuilt APK can update an existing test installation.
key="$build/debug.keystore"
if [[ ! -f "$key" ]]; then
    "$keytool" -genkeypair -keystore "$key" -storepass android -keypass android \
        -alias androiddebugkey -dname 'CN=Android Debug,O=Music-attempt,C=US' \
        -keyalg RSA -keysize 2048 -validity 10000
fi
"$tools/apksigner" sign --ks "$key" --ks-key-alias androiddebugkey \
    --ks-pass pass:android --key-pass pass:android --out "$work/MusicAttempt.apk" "$work/aligned.apk"
"$tools/apksigner" verify "$work/MusicAttempt.apk"
mv "$work/MusicAttempt.apk" "$output"
printf 'Built %s\n' "$output"
