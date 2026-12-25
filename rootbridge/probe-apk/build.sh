#!/usr/bin/env bash
# build.sh <output folder> - the probe app (README.md): one APK for arm64, without Gradle.
#
# Needs the Android SDK (ANDROID_HOME: build-tools 34 or newer, one platform), a JDK, python3 and curl. AAPT2 names another aapt2: the
# one of the SDK only runs on x86_64. proot (of Termux) and the small guest (Alpine) are loaded, each checked against its sum below.
# The key is made here and good for this build only: another build needs the app removed first.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=${1:?"usage: build.sh <output folder>"}
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[ -d "$sdk" ] || { echo "Android SDK not found (ANDROID_HOME)" >&2; exit 1; }
tools=$(printf '%s\n' "$sdk"/build-tools/* | sort -V | tail -1)
platform=$(printf '%s\n' "$sdk"/platforms/android-*/android.jar | sort -V | tail -1)
aapt2=${AAPT2:-$tools/aapt2}

mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{classes,dex,assets,lib,deb}

# load <sum> <url> <file>
load() {
    curl -fsSL --retry 3 -o "$3" "$2"
    echo "$1  $3" | sha256sum -c --quiet
}
termux=https://packages.termux.dev/apt/termux-main/pool/main
load da329490a50b9708d3be17357013cb3cd1c20b84c1849b51d437cb19ea2b1439 "$termux/p/proot/proot_5.1.107.105_aarch64.deb" "$work/proot.deb"
load 9e1a28ccd53d96cf3f45ee51275f006f642cada4ee551dc38a1a96d4978d753d "$termux/libt/libtalloc/libtalloc_2.6.0_aarch64.deb" "$work/talloc.deb"
load 0da3a24d558b93c92bcf8d611e0826a99ff96e396b148e6cdf33b47c47c57ff6 "$termux/liba/libandroid-shmem/libandroid-shmem_0.7_aarch64.deb" "$work/shmem.deb"
load ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964 \
    https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/aarch64/alpine-minirootfs-3.25.1-aarch64.tar.gz "$work/assets/guest.bin"
for deb in proot talloc shmem; do dpkg-deb -x "$work/$deb.deb" "$work/deb"; done

# Android only unpacks lib*.so. proot asks for libtalloc.so.2: the name in the file is cut to libtalloc.so.
usr="$work/deb/data/data/com.termux/files/usr"
python3 - "$usr/bin/proot" "$work/lib/libproot.so" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
if data.count(b"\0libtalloc.so.2\0") != 1:
    sys.exit("proot does not name libtalloc.so.2 exactly once")
open(sys.argv[2], "wb").write(data.replace(b"\0libtalloc.so.2\0", b"\0libtalloc.so\0\0\0"))
PY
cp -L "$usr/lib/libtalloc.so.2" "$work/lib/libtalloc.so"
cp -L "$usr/lib/libandroid-shmem.so" "$work/lib/"
cp "$usr/libexec/proot/loader" "$work/lib/libproot-loader.so"
cp "$here/lib/hook.sh" "$work/lib/libhook.so"
cp "$here"/assets/* "$work/assets/"

mapfile -t sources < <(find "$here/src" -name '*.java')
javac -nowarn -Xlint:-options -source 8 -target 8 -bootclasspath "$platform:$tools/core-lambda-stubs.jar" -d "$work/classes" "${sources[@]}"
mapfile -t classes < <(find "$work/classes" -name '*.class')
java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$platform" --output "$work/dex" "${classes[@]}"
# 28 like Termux: a newer target may not run programs from its own files
"$aapt2" link --manifest "$here/AndroidManifest.xml" -I "$platform" --min-sdk-version 26 --target-sdk-version 28 \
    -A "$work/assets" -o "$work/probe.apk"
python3 - "$work" <<'PY'
import os, sys, zipfile
work = sys.argv[1]
with zipfile.ZipFile(work + "/probe.apk", "a", zipfile.ZIP_DEFLATED) as apk:
    apk.write(work + "/dex/classes.dex", "classes.dex")
    for name in sorted(os.listdir(work + "/lib")):
        apk.write(work + "/lib/" + name, "lib/arm64-v8a/" + name)
PY
export KS_PASS=rootbridge
keytool -genkeypair -keystore "$work/key.p12" -storetype PKCS12 -storepass "$KS_PASS" -alias probe -keyalg RSA -keysize 2048 \
    -validity 365 -dname "CN=rootbridge probe app" 2>/dev/null
apk="$out/rootbridge-probe.apk"
java -jar "$tools/lib/apksigner.jar" sign --ks "$work/key.p12" --ks-pass env:KS_PASS --out "$apk" "$work/probe.apk"
java -jar "$tools/lib/apksigner.jar" verify "$apk"
"$aapt2" dump badging "$apk" | grep -E "^(package|targetSdkVersion|uses-permission|native-code)"
( cd "$out" && sha256sum rootbridge-probe.apk )
