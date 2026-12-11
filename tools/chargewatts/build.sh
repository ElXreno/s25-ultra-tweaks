#!/usr/bin/env bash
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# -ge 3 ] && [ $# -le 4 ] || die "usage: build.sh systemui|aod <apk> <outdir> [label]"
case $1 in systemui|aod) ;; *) die "usage: build.sh systemui|aod <apk> <outdir> [label]" ;; esac
[ -f "$2" ] || die "no such file: $2"
D=$(cd "$(dirname "$0")" && pwd)
KIND=$1
APK=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
O=$(mkdir -p "$3" && cd "$3" && pwd)
LABEL=${4:-$(basename "$APK")}
newest() { ls -d "$@" 2>/dev/null | sort -V | tail -n 1 || true; }
first() { awk -v p="$1" '$0 ~ p && !f { print; f = 1 }'; }
classfile() { { grep -rl "$1" "$2" "$W/at" || true; } | first .; }

APKTOOL=${APKTOOL:-${APKTOOL_JAR:-}}
if [ -z "$APKTOOL" ] && command -v apktool >/dev/null; then
  bin=$(readlink -f "$(command -v apktool)")
  for cand in "$(dirname "$bin")/apktool.jar" "$(dirname "$(dirname "$bin")")/libexec/apktool/apktool.jar"; do
    if [ -f "$cand" ]; then APKTOOL=$cand; break; fi
  done
fi
[ -f "${APKTOOL:-}" ] || die "apktool jar not found; set APKTOOL_JAR or APKTOOL"
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
AJ=${ANDROID_JAR:-$(newest "$SDK"/platforms/android-*/android.jar)}
[ -f "${AJ:-}" ] || die "android.jar not found; set ANDROID_HOME or ANDROID_JAR"
D8=${D8:-$(command -v d8 || newest "$SDK"/build-tools/*/d8)}
[ -x "${D8:-}" ] || die "d8 not found; set ANDROID_HOME or D8"
for t in java javac unzip zstd; do command -v $t >/dev/null || die "$t not found"; done
PY=${PY:-python3}
XMX=${XMX:-3g}
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
md5() { md5sum "$1" | cut -d' ' -f1; }

java -Xmx"$XMX" -jar "$APKTOOL" d -r --no-assets -f -o "$W/at" "$APK" >/dev/null
n=$(find "$W/at" -name 'S25Watts*.smali' | wc -l | tr -d ' ')
[ "$n" = 0 ] || die "$2 is already patched (contains S25Watts)"
mkdir -p "$W/src"
case $KIND in
  systemui)
    K=$(classfile --include=KeyguardSecIndicationController.smali '^\.class .*Lcom/android/systemui/statusbar/KeyguardSecIndicationController;')
    [ -n "$K" ] || die "KeyguardSecIndicationController not found"
    "$PY" -I "$D/hook.py" "$K"
    PKG=com/android/systemui/statusbar
    C=$(classfile --include='ChargingNotification$show$1.smali' '^\.class .*Lcom/android/systemui/power/feature/charginginfo/ChargingNotification\$show\$1;')
    [ -n "$C" ] || die 'ChargingNotification$show$1 not found'
    "$PY" -I "$D/noticehook.py" "$C"
    K="$K
$C"
    cp "$D/S25Watts.java" "$W/src/" ;;
  aod)
    K=$("$PY" -I "$D/aodhook.py" "$W/at" | tee /dev/stderr | sed -n 's/^hooked .* returns in //p')
    PKG=s25tweaks
    sed 's/^package com\.android\.systemui\.statusbar;/package s25tweaks;/' "$D/S25Watts.java" > "$W/src/S25Watts.java" ;;
esac
javac -cp "$APKTOOL" -d "$W/asm" "$D/Asm.java"
DEX=""
PIDS=""
for SD in $(echo "$K" | while IFS= read -r f; do echo "$W/at/$(echo "${f#"$W"/at/}" | cut -d/ -f1)"; done | sort -u); do
  N=${SD##*/smali_classes}; [ "$N" != "$SD" ] || N=""
  java -Xmx"$XMX" -cp "$APKTOOL:$W/asm" Asm "$SD" "$W/classes$N.dex" 29 & PIDS="$PIDS $!"
  DEX="$DEX classes$N.dex=$W/classes$N.dex"
done
for p in $PIDS; do wait "$p" || die "smali reassembly failed"; done
javac -encoding UTF-8 --release 11 -cp "$AJ" -d "$W/cls" "$W/src"/*.java
mkdir -p "$W/helper"
"$D8" --release --min-api 30 --lib "$AJ" --output "$W/helper" "$W/cls/$PKG"/*.class
last=$(unzip -Z1 "$APK" 'classes*.dex' | sed 's/classes\([0-9]*\)\.dex/\1/' | sed 's/^$/1/' | sort -n | tail -n 1)
H=classes$((last + 1)).dex
keep=$("$PY" -I "$D/mkapk.py" "$APK" "$W/out.apk" "$W/tail" $DEX "$H=$W/helper/classes.dex" | sed -n 's/^stock kept up to \([0-9]*\) .*/\1/p')
[ -n "$keep" ] || die "mkapk.py did not report kept offset"
sm=$(md5 "$APK")
pm=$(md5 "$W/out.apk")
if [ "$KIND" = aod ]; then NAME=AOD-$pm; else NAME=SystemUI-$sm; fi
PATCH_NAME="$NAME.zstp"
zstd -q -f -19 --long=28 --patch-from="$APK" "$W/out.apk" -o "$O/$PATCH_NAME"
zstd -q -f -d --long=28 --patch-from="$APK" "$O/$PATCH_NAME" -o "$W/verify.apk"
[ "$(md5 "$W/verify.apk")" = "$pm" ] || die "zstd patch verification failed"
echo "$KIND $sm $pm $PATCH_NAME $LABEL" > "$O/$NAME.row"
{
  echo "row: $KIND $sm $pm $PATCH_NAME $LABEL"
  echo "input: $(basename "$APK")"
  echo "apktool: $(basename "$APKTOOL")"
  echo "java: $(java -version 2>&1 | first version)"
  echo "javac: $(javac -version 2>&1 | first javac)"
  echo "android.jar: $(basename "$(dirname "$AJ")")"
  echo "d8: $(basename "$(dirname "$D8")")"
  echo "zstd: $(zstd --version 2>&1 | head -n 1)"
  echo "python: $("$PY" --version 2>&1 | first Python)"
} > "$O/$NAME.buildinfo"
echo "row: $KIND $sm $pm $PATCH_NAME $LABEL"
echo "wrote $O/$PATCH_NAME ($(( $(wc -c < "$O/$PATCH_NAME") / 1024 )) KB)"
