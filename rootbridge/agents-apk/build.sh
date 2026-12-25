#!/usr/bin/env bash
# build.sh <output folder> - the three agent apps for the user separation (step 2, prototype).
#
# A process on Android gets network only if its user number belongs to an installed app that holds the INTERNET
# permission: a bare number, even with the group inet, gets "Connection refused". So Claude Code, Codex and OpenCode
# each get an app without code and screen, and the agent runs under the number of its app. The app also holds the
# permission for the shared storage, the one of Claude the microphone (AndroidManifest.xml.in).
#
# Needs the Android SDK (ANDROID_HOME: build-tools with aapt2, zipalign and apksigner, one platform with android.jar)
# and keytool; all of it is on the GitHub runners.
#
# SIGNING=ephemeral-key (default): a key made here, good for this build only (do not distribute these apps: the next build
#   would be another app for Android and could not update this one).
# SIGNING=release-key: the key of the release set (make_signing_key.sh), from the same four secrets:
#   SIGNING_KEYSTORE_BASE64, SIGNING_KEYSTORE_PASSWORD, SIGNING_KEY_ALIAS, SIGNING_KEY_PASSWORD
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
case "${SIGNING:-ephemeral-key}" in
    ephemeral-key)
        ks=$work/key.jks ks_alias=agents KS_PASS=rootbridge KEY_PASS=rootbridge
        keytool -genkeypair -keystore "$ks" -storetype PKCS12 -storepass "$KS_PASS" -keypass "$KEY_PASS" -alias "$ks_alias" \
            -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=rootbridge agent apps"
        ;;
    release-key)
        for v in SIGNING_KEYSTORE_BASE64 SIGNING_KEYSTORE_PASSWORD SIGNING_KEY_ALIAS SIGNING_KEY_PASSWORD; do
            [ -n "${!v:-}" ] || { echo "release-key needs the secret $v" >&2; exit 1; }
        done
        ks=$work/release.p12 ks_alias=$SIGNING_KEY_ALIAS KS_PASS=$SIGNING_KEYSTORE_PASSWORD KEY_PASS=$SIGNING_KEY_PASSWORD
        ( umask 077; printf '%s' "$SIGNING_KEYSTORE_BASE64" | base64 -d > "$ks" ) \
            || { echo "SIGNING_KEYSTORE_BASE64 is not valid base64" >&2; exit 1; }
        ;;
    *) echo "SIGNING must be ephemeral-key or release-key" >&2; exit 1 ;;
esac
export KS_PASS KEY_PASS

for name in claude codex opencode; do
    apk="$out/rootbridge-agent-$name.apk"
    permissions="INTERNET READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE"
    drop='/RECORD_AUDIO/d'
    if [ "$name" = claude ]; then permissions="INTERNET READ_EXTERNAL_STORAGE RECORD_AUDIO WRITE_EXTERNAL_STORAGE" drop=; fi
    sed -e "s/@NAME@/$name/g" -e "$drop" "$here/AndroidManifest.xml.in" > "$work/AndroidManifest.xml"
    "$tools/aapt2" link --manifest "$work/AndroidManifest.xml" -I "$platform" \
        --min-sdk-version 26 --target-sdk-version 28 -o "$work/$name.apk"
    "$tools/zipalign" -f 4 "$work/$name.apk" "$work/$name-aligned.apk"
    "$tools/apksigner" sign --ks "$ks" --ks-key-alias "$ks_alias" --ks-pass env:KS_PASS --key-pass env:KEY_PASS \
        --out "$apk" "$work/$name-aligned.apk"
    "$tools/apksigner" verify "$apk"
    # exactly these permissions, none more
    found=$("$tools/aapt2" dump permissions "$apk" | sed -n "s/^uses-permission: name='android\.permission\.\(.*\)'.*/\1/p" | sort | paste -sd' ')
    [ "$found" = "$permissions" ] && [ "$("$tools/aapt2" dump permissions "$apk" | grep -c permission)" -eq "$(wc -w <<< "$permissions")" ] \
        || { echo "$apk: unexpected permissions: $found" >&2; exit 1; }
    echo "$apk: $("$tools/aapt2" dump packagename "$apk")"
done
( cd "$out" && sha256sum rootbridge-agent-*.apk | sed 's/^/APK SHA-256: /' )
echo "Signing certificate (SHA-256): $("$tools/apksigner" verify --print-certs "$out/rootbridge-agent-claude.apk" \
    | sed -n 's/.*certificate SHA-256 digest: *//p' | head -n 1)"
