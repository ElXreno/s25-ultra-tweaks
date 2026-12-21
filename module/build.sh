#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
M=$ROOT/module
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }

CHECK=1
TOOLS_DIR=""
PAYLOAD_DIR=$ROOT/out/payloads
OUT_DIR=$ROOT/out
while [ $# -gt 0 ]; do
  case "$1" in
    --no-check) CHECK=0 ;;
    --tools-dir) shift; TOOLS_DIR=${1:-} ;;
    --payloads) shift; PAYLOAD_DIR=${1:-} ;;
    --out) shift; OUT_DIR=${1:-} ;;
    -h|--help) echo "usage: module/build.sh [--no-check] [--tools-dir <bin dir>] [--payloads <dir>] [--out <dir>]"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

command -v zip >/dev/null || die "zip not found"
[ -f "$ROOT/version.txt" ] || die "version.txt is missing"
RAW_VER=$(tr -d ' \t\r\n' < "$ROOT/version.txt")
[[ "$RAW_VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version.txt must be X.Y.Z (got '$RAW_VER')"
IFS=. read -r v_maj v_min v_pat <<< "$RAW_VER"
VER="v$RAW_VER"
VCODE=$((10#$v_maj * 1000 + 10#$v_min * 100 + 10#$v_pat))
[ -f "$M/webroot/index.html" ] || die "module/webroot/index.html is missing"

if [ "$CHECK" = 1 ]; then
  command -v python3 >/dev/null || die "python3 not found"
  python3 -I "$ROOT/tools/check.py" || die "tools/check.py failed"
fi

if [ -z "$TOOLS_DIR" ]; then
  command -v nix >/dev/null || die "nix not found (or pass --tools-dir)"
  TOOLS_DIR="$(nix build --no-link --print-out-paths "$ROOT#native-tools^out")/bin"
fi
for b in hidemnt omcdec efstool rtsarpatch roccetctl sqlite3 zstd; do
  [ -x "$TOOLS_DIR/$b" ] || die "missing static tool: $TOOLS_DIR/$b"
done

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
S=$W/stage
mkdir -p "$S/files/payloads"

for f in customize.sh service.sh action.sh uninstall.sh skip_mount; do
  [ -f "$M/$f" ] || die "module/$f missing"
  cp "$M/$f" "$S/"
done
[ -f "$M/module.prop" ] || die "module/module.prop missing"
{
  grep -v -E '^(version|versionCode)=' "$M/module.prop"
  printf 'version=%s\nversionCode=%s\n' "$VER" "$VCODE"
} > "$S/module.prop"
cp -R "$M/webroot" "$S/webroot"
cp "$ROOT/device/tweaks.sh" "$S/"

for b in hidemnt omcdec efstool rtsarpatch roccetctl sqlite3 zstd; do
  cp "$TOOLS_DIR/$b" "$S/files/$b"
done

MF=$S/files/payloads/manifest
: > "$MF"
if [ -d "$PAYLOAD_DIR" ]; then
  for kind_dir in hideksu chargewatts hostapd btoffload; do
    [ -d "$PAYLOAD_DIR/$kind_dir" ] || continue
    mkdir -p "$S/files/payloads/$kind_dir"
    shopt -s nullglob
    for row in "$PAYLOAD_DIR/$kind_dir"/*.row; do
      while read -r kind sm pm fname label; do
        [ -n "${kind:-}" ] || continue
        src="$PAYLOAD_DIR/$kind_dir/$fname"
        [ -f "$src" ] || die "manifest row $row references missing file: $src"
        cp -L "$src" "$S/files/payloads/$kind_dir/$fname"
        echo "$kind $sm $pm $fname $label" >> "$MF"
      done < "$row"
    done
    shopt -u nullglob
  done
fi
[ -s "$MF" ] && LC_ALL=C sort -u "$MF" -o "$MF"

find "$S" -type d -exec chmod 755 {} +
find "$S" -type f -exec chmod 644 {} +
for f in customize.sh service.sh action.sh uninstall.sh tweaks.sh; do chmod 755 "$S/$f"; done
for b in hidemnt omcdec efstool rtsarpatch roccetctl sqlite3 zstd; do chmod 755 "$S/files/$b"; done

mkdir -p "$OUT_DIR"
Z=$OUT_DIR/s25-ultra-tweaks-$VER.zip
rm -f "$Z"

(
  cd "$S"
  find . -exec touch -h -t 202601010000 {} +
  find . -mindepth 1 -name '*.zstp' | sed 's|^\./||' | LC_ALL=C sort > "$W/stored.list"
  find . -mindepth 1 ! -name '*.zstp' | sed 's|^\./||' | LC_ALL=C sort > "$W/deflated.list"
  if [ -s "$W/deflated.list" ]; then
    zip -q -X -9 -@ "$Z" < "$W/deflated.list"
  fi
  if [ -s "$W/stored.list" ]; then
    zip -q -X -0 -@ "$Z" < "$W/stored.list"
  fi
)

size=$(wc -c < "$Z" | tr -d ' ')
echo "Built $Z"
echo "  size:    $size bytes ($(( (size + 1023) / 1024 )) KB)"
echo "  sha256:  $(sha "$Z")"
echo "  rows:    $(wc -l < "$MF" | tr -d ' ')"
