#!/usr/bin/env bash
# build.sh <output folder> - the three agent apps for the user separation (step 2, prototype).
#
# A process on Android gets network only if its user number belongs to an installed app that holds the INTERNET
# permission: a bare number, even with the group inet, gets "Connection refused". So Claude Code, Codex and OpenCode
# each get an app that only holds that permission (no code, no screen), and the agent runs under the number of its app.
#
# Needs the Android SDK (ANDROID_HOME: build-tools with aapt2, zipalign and apksigner, one platform with android.jar)
# and keytool; all of it is on the GitHub runners. The apps are signed with a key made here that is good for this build
# only; an update would need the same key again.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=${1:?"usage: build.sh <output folder>"}
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[ -d "$sdk" ] || { echo "Android SDK not found (ANDROID_HOME)" >&2; exit 1; }
tools=$(printf '%s\n' "$sdk"/build-tools/* | sort -V | tail -1)
platform=$(printf '%s\n' "$sdk"/platforms/android-*/android.jar | sort -V | tail -1)

mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
keytool -genkeypair -keystore "$work/key.jks" -storepass rootbridge -keypass rootbridge -alias agents \
    -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=rootbridge agent apps"

for name in claude codex opencode; do
    apk="$out/rootbridge-agent-$name.apk"
    sed "s/@NAME@/$name/g" "$here/AndroidManifest.xml.in" > "$work/AndroidManifest.xml"
    "$tools/aapt2" link --manifest "$work/AndroidManifest.xml" -I "$platform" \
        --min-sdk-version 26 --target-sdk-version 34 -o "$work/$name.apk"
    "$tools/zipalign" -f 4 "$work/$name.apk" "$work/$name-aligned.apk"
    "$tools/apksigner" sign --ks "$work/key.jks" --ks-pass pass:rootbridge --out "$apk" "$work/$name-aligned.apk"
    "$tools/apksigner" verify "$apk"
    "$tools/aapt2" dump permissions "$apk" | grep -q 'android.permission.INTERNET' \
        || { echo "$apk: INTERNET permission missing" >&2; exit 1; }
    echo "$apk: $("$tools/aapt2" dump packagename "$apk")"
done
