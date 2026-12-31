#!/usr/bin/env bash
# build.sh <output folder> - the three agent apps for the user separation (README.md).
#
# A process on Android gets network only if its user number belongs to an installed app that holds the INTERNET
# permission: a bare number, even with the group inet, gets "Connection refused". So Claude Code, Codex and OpenCode
# each get an app, and the agent runs under the number of its app. The app also holds the permission for the shared storage,
# the one of Claude the microphone (AndroidManifest.xml.in). Without root it runs the sessions itself, with the proot of Termux:
# three packages are loaded for it, each checked against its sum below. Only for arm64.
#
# Needs the Android SDK (ANDROID_HOME: build-tools with aapt2, zipalign and apksigner, one platform with android.jar),
# a JDK, python3, curl and dpkg-deb; all of it is on the GitHub runners.
#
# PACKAGE=<name> and LABEL=<text>: another name than dev.epaper.rootbridge.agent and "Rootbridge", for apps that are tried out beside
# the real ones (RB_AGENT_PACKAGE in Termux names them).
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
package=${PACKAGE:-dev.epaper.rootbridge.agent}

# load <sum> <path in the package archive of Termux>: unpacked to $work/deb. Termux deletes a version from its archive as
# soon as the next one is there: with RB_DEB_CACHE=<folder> (the workflow keeps it between its runs) a package that passed
# its check is kept there and taken from there next time, again only after the check.
load() {
    local name=${2##*/} cached=""
    [ -z "${RB_DEB_CACHE:-}" ] || cached=$RB_DEB_CACHE/$name
    if [ -n "$cached" ] && [ -f "$cached" ] && echo "$1  $cached" | sha256sum -c --status 2>/dev/null; then
        cp "$cached" "$work/load.deb"
    else
        curl -fsSL --retry 3 -o "$work/load.deb" "https://packages.termux.dev/apt/termux-main/pool/main/$2" || {
            echo "$name could not be loaded: no network, or Termux has a new version (it deletes the old one). Then take it from" \
                "https://packages.termux.dev/apt/termux-main/pool/main/${2%/*}/ and its sum from the signed Packages of the archive" >&2
            exit 1
        }
        echo "$1  $work/load.deb" | sha256sum -c --quiet
        [ -z "$cached" ] || { mkdir -p "$RB_DEB_CACHE" && cp "$work/load.deb" "$cached"; }
    fi
    dpkg-deb -x "$work/load.deb" "$work/deb"
}
load 5436ecca1fa271ec1dfb8e48dd5df9bd2a6eba4e29c7f5066a07bddc7906beb3 p/proot/proot_5.1.107.107_aarch64.deb
load 9e1a28ccd53d96cf3f45ee51275f006f642cada4ee551dc38a1a96d4978d753d libt/libtalloc/libtalloc_2.6.0_aarch64.deb
load 0da3a24d558b93c92bcf8d611e0826a99ff96e396b148e6cdf33b47c47c57ff6 liba/libandroid-shmem/libandroid-shmem_0.7_aarch64.deb

# Android only unpacks lib*.so. proot asks for libtalloc.so.2: the name in the file is cut to libtalloc.so.
mkdir -p "$work"/app/lib/arm64-v8a "$work/classes"
lib="$work/app/lib/arm64-v8a" usr="$work/deb/data/data/com.termux/files/usr"
python3 - "$usr/bin/proot" "$lib/libproot.so" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
if data.count(b"\0libtalloc.so.2\0") != 1:
    sys.exit("proot does not name libtalloc.so.2 exactly once")
open(sys.argv[2], "wb").write(data.replace(b"\0libtalloc.so.2\0", b"\0libtalloc.so\0\0\0"))
PY
cp -L "$usr/lib/libtalloc.so.2" "$lib/libtalloc.so"
cp -L "$usr/lib/libandroid-shmem.so" "$lib/"
cp "$usr/libexec/proot/loader" "$lib/libproot-loader.so"
cp "$here/guest/session.py" "$lib/librbsession.so"
cp "$here/../termux/lib/rootbridge_exchange.py" "$lib/librbexchange.so"
bash "$here/make-guest-files.sh" "$lib"

mapfile -t sources < <(find "$here/src" -name '*.java')
javac -nowarn -Xlint:-options -source 8 -target 8 -bootclasspath "$platform:$tools/core-lambda-stubs.jar" -d "$work/classes" "${sources[@]}"
mapfile -t classes < <(find "$work/classes" -name '*.class')
java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$platform" --output "$work/app" "${classes[@]}"

for name in claude codex opencode; do
    apk="$out/rootbridge-agent-$name.apk"
    permissions="FOREGROUND_SERVICE INTERNET READ_EXTERNAL_STORAGE REQUEST_IGNORE_BATTERY_OPTIMIZATIONS WRITE_EXTERNAL_STORAGE"
    drop='/RECORD_AUDIO/d'
    if [ "$name" = claude ]; then permissions="${permissions/REQUEST_/RECORD_AUDIO REQUEST_}" drop=; fi
    sed -e "s/@NAME@/$name/g" -e "s/@PACKAGE@/$package/" -e "s/@LABEL@/${LABEL:-Rootbridge}/" -e "$drop" "$here/AndroidManifest.xml.in" > "$work/AndroidManifest.xml"
    "$tools/aapt2" link --manifest "$work/AndroidManifest.xml" -I "$platform" \
        --min-sdk-version 26 --target-sdk-version 28 -o "$work/$name.apk"   # 28: a newer target may not run programs from its own files
    ( cd "$work/app" && zip -qrX "$work/$name.apk" classes.dex lib )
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
