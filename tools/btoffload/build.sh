#!/usr/bin/env bash
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# -ge 2 ] && [ $# -le 3 ] || die "usage: build.sh <Bluetooth.apk> <outdir> [label]"
[ -f "$1" ] || die "no such file: $1"
D=$(cd "$(dirname "$0")" && pwd)
CW=$(cd "$D/../chargewatts" && pwd)
APK=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
O=$(mkdir -p "$2" && cd "$2" && pwd)
LABEL=${3:-$(basename "$APK")}
first() { awk -v p="$1" '$0 ~ p && !f { print; f = 1 }'; }

APKTOOL=${APKTOOL:-${APKTOOL_JAR:-}}
if [ -z "$APKTOOL" ] && command -v apktool >/dev/null; then
  bin=$(readlink -f "$(command -v apktool)")
  for cand in "$(dirname "$bin")/apktool.jar" "$(dirname "$(dirname "$bin")")/libexec/apktool/apktool.jar"; do
    if [ -f "$cand" ]; then APKTOOL=$cand; break; fi
  done
fi
[ -f "${APKTOOL:-}" ] || die "apktool jar not found; set APKTOOL_JAR or APKTOOL"
for t in java javac zstd; do command -v $t >/dev/null || die "$t not found"; done
PY=${PY:-python3}
XMX=${XMX:-3g}
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
md5() { md5sum "$1" | cut -d' ' -f1; }

java -Xmx"$XMX" -jar "$APKTOOL" d -r --no-assets -f -o "$W/at" "$APK" >/dev/null
K=$("$PY" -I "$D/patch.py" "$W/at")
[ -n "$K" ] || die "patch.py produced no targets"

javac -cp "$APKTOOL" -d "$W/asm" "$CW/Asm.java"
DEX=""
PIDS=""
for SD in $(echo "$K" | while IFS= read -r f; do echo "$W/at/$(echo "${f#"$W"/at/}" | cut -d/ -f1)"; done | sort -u); do
  N=${SD##*/smali_classes}; [ "$N" != "$SD" ] || N=""
  java -Xmx"$XMX" -cp "$APKTOOL:$W/asm" Asm "$SD" "$W/classes$N.dex" 29 & PIDS="$PIDS $!"
  DEX="$DEX classes$N.dex=$W/classes$N.dex"
done
for p in $PIDS; do wait "$p" || die "smali reassembly failed"; done

keep=$("$PY" -I "$CW/mkapk.py" "$APK" "$W/out.apk" "$W/tail" $DEX | sed -n 's/^stock kept up to \([0-9]*\) .*/\1/p')
[ -n "$keep" ] || die "mkapk.py did not report kept offset"

sm=$(md5 "$APK")
pm=$(md5 "$W/out.apk")
NAME="btoffload-$sm"
PATCH_NAME="$NAME.zstp"
zstd -q -f -19 --long=28 --patch-from="$APK" "$W/out.apk" -o "$O/$PATCH_NAME"
zstd -q -f -d --long=28 --patch-from="$APK" "$O/$PATCH_NAME" -o "$W/verify.apk"
[ "$(md5 "$W/verify.apk")" = "$pm" ] || die "zstd patch verification failed"

echo "btoffload $sm $pm $PATCH_NAME $LABEL" > "$O/$NAME.row"
{
  echo "row: btoffload $sm $pm $PATCH_NAME $LABEL"
  echo "input: $(basename "$APK")"
  echo "apktool: $(basename "$APKTOOL")"
  echo "java: $(java -version 2>&1 | first version)"
  echo "javac: $(javac -version 2>&1 | first javac)"
  echo "zstd: $(zstd --version 2>&1 | head -n 1)"
  echo "python: $("$PY" --version 2>&1 | first Python)"
} > "$O/$NAME.buildinfo"
echo "row: btoffload $sm $pm $PATCH_NAME $LABEL"
echo "wrote $O/$PATCH_NAME ($(( $(wc -c < "$O/$PATCH_NAME") / 1024 )) KB)"
