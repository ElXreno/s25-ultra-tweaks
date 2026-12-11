#!/usr/bin/env bash
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# -ge 2 ] && [ $# -le 3 ] || die "usage: hideksupatch.sh <stock services.jar> <out dir> [label]"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
IN=$1
OUT=$2
LABEL=${3:-$(basename "$IN")}
command -v apktool >/dev/null || die "apktool not found"
command -v python3 >/dev/null || die "python3 not found"
command -v zstd >/dev/null || die "zstd not found"
md5() { md5sum "$1" | cut -d' ' -f1; }
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

apktool d -q -f -o "$W/d" "$IN" || die "apktool decode failed for $IN"
sed 's/^\(  minSdkVersion: \).*/\129/' "$W/d/apktool.yml" > "$W/yml" && mv "$W/yml" "$W/d/apktool.yml"
f=$(cd "$W/d" && ls smali*/com/android/server/pm/AppsFilterBase.smali 2>/dev/null | head -n 1)
[ -n "$f" ] || die "no com/android/server/pm/AppsFilterBase in $IN"
mkdir -p "$W/d/${f%%/*}/s25tweaks"
cp "$ROOT/src/hideksu/H.smali" "$W/d/${f%%/*}/s25tweaks/H.smali"
SIG='.method public final shouldFilterApplicationInternal(Lcom/android/server/pm/Computer;ILjava/lang/Object;Lcom/android/server/pm/pkg/PackageStateInternal;I)Z'
awk -v sig="$SIG" '
  $0 == sig { m = 1 }
  { print }
  m && /^    \.locals [1-9]/ {
    print ""
    print "    invoke-static {p1, p2, p4}, Ls25tweaks/H;->f(Lcom/android/server/pm/Computer;ILcom/android/server/pm/pkg/PackageStateInternal;)Z"
    print ""; print "    move-result v0"; print ""; print "    if-eqz v0, :s25t_hideksu"; print ""
    print "    const/4 v0, 0x1"; print ""; print "    return v0"; print ""; print "    :s25t_hideksu"
    m = 0; n++ }
  END { if (n != 1) exit 1 }' "$W/d/$f" > "$W/afb" || die "shouldFilterApplicationInternal not found in $f"
mv "$W/afb" "$W/d/$f"

ce=$(cd "$W/d" && ls smali*/com/android/server/pm/ComputerEngine.smali 2>/dev/null | head -n 1)
[ -n "$ce" ] || die "no com/android/server/pm/ComputerEngine in $IN"
python3 - "$W/d/$ce" <<'PY' || die "ComputerEngine H.g injection failed"
import sys, re
path = sys.argv[1]
L = open(path).read().split('\n')
def bail(m): sys.stderr.write("hideksupatch H.g: " + m + "\n"); sys.exit(1)

MSIG = ('.method public final queryIntentActivitiesInternal('
        'Landroid/content/Intent;Ljava/lang/String;JIIIZZ)Ljava/util/List;')
ms = next((i for i, l in enumerate(L) if l.strip() == MSIG), None)
if ms is None: bail("queryIntentActivitiesInternal(8-arg) not found")
me = next(i for i in range(ms + 1, len(L)) if L[i].strip() == '.end method')

loc = next(i for i in range(ms + 1, me) if L[i].lstrip().startswith('.locals'))
m = re.match(r'(\s*)\.locals\s+(\d+)\s*$', L[loc])
if not m: bail(".locals not found")
nloc = int(m.group(2)); scratch = 'v%d' % nloc
L[loc] = '%s.locals %d' % (m.group(1), nloc + 1)

ni = vR0 = None
for i in range(ms, me):
    mi = re.match(r'new-instance (v\d+), Landroid/content/pm/ResolveInfo;$', L[i].strip())
    if mi and any('sys.knox.app_name_change' in L[j] for j in range(i, min(i + 22, me))):
        ni, vR0 = i, mi.group(1); break
if ni is None: bail("explicit-branch ResolveInfo anchor not found")
vRA = None
for i in range(ni, min(ni + 8, me)):
    mi = re.match(r'iput-object (v\d+), %s, Landroid/content/pm/ResolveInfo;->activityInfo:'
                  r'Landroid/content/pm/ActivityInfo;$' % re.escape(vR0), L[i].strip())
    if mi: vRA = mi.group(1); break
if vRA is None: bail("ResolveInfo.activityInfo iput not found")
def prevnb(i):
    i -= 1
    while i > ms and L[i].strip() == '': i -= 1
    return i
i1 = prevnb(ni); m1 = re.match(r'if-nez (v\d+), :(\w+)$', L[i1].strip())
i2 = prevnb(i1); m2 = re.match(r'if-nez (v\d+), :(\w+)$', L[i2].strip())
if not (m1 and m2 and m2.group(1) == vR0 and m1.group(2) == m2.group(2)):
    bail("add-guard not found")
vRF = m1.group(1)
vThis = vUid = None
for i in range(ni, ms, -1):
    mi = re.match(r'invoke-virtual \{(v\d+), (v\d+), (v\d+), (v\d+)\}, '
                  r'Lcom/android/server/pm/ComputerEngine;->shouldFilterApplication\('
                  r'Lcom/android/server/pm/pkg/PackageStateInternal;II\)Z$', L[i].strip())
    if mi: vThis, vUid = mi.group(1), mi.group(3); break
if vThis is None: bail("shouldFilterApplication not found")
for r in (vThis, vRA, vUid):
    if int(r[1:]) >= 16: bail("register %s >= v16" % r)
flag_set = ('const/4 %s, 0x1' if int(vRF[1:]) < 16 else 'const/16 %s, 0x1') % vRF
blk = ['',
    '    invoke-static {%s, %s, %s}, Ls25tweaks/H;->g(Lcom/android/server/pm/Computer;'
    'Landroid/content/pm/ActivityInfo;I)Z' % (vThis, vRA, vUid),
    '', '    move-result %s' % scratch,
    '', '    if-eqz %s, :s25t_hksu_g' % scratch,
    '', '    %s' % flag_set,
    '', '    :s25t_hksu_g']
L[i2:i2] = blk
open(path, 'w').write('\n'.join(L))
sys.stderr.write("hideksupatch H.g: injected (this=%s activityInfo=%s uid=%s flag=%s scratch=%s)\n"
                 % (vThis, vRA, vUid, vRF, scratch))
PY

apktool b -q -o "$W/services.jar" "$W/d" || die "apktool rebuild failed"
python3 -I "$ROOT/tools/zipnorm.py" "$W/services.jar"
ZA=$(command -v zipalign || ls "${ANDROID_HOME:-/nonexistent}"/build-tools/*/zipalign 2>/dev/null | tail -n 1) || true
[ -n "$ZA" ] || die "zipalign not found"
"$ZA" -f 4 "$W/services.jar" "$W/aligned.jar" && "$ZA" -c 4 "$W/aligned.jar" || die "zipalign failed"
mv "$W/aligned.jar" "$W/services.jar"

stock=$(md5 "$IN")
patched=$(md5 "$W/services.jar")
mkdir -p "$OUT"
PATCH_NAME="hideksu-$stock.zstp"
zstd -q -f -19 --long=28 --patch-from="$IN" "$W/services.jar" -o "$OUT/$PATCH_NAME"
zstd -q -f -d --long=28 --patch-from="$IN" "$OUT/$PATCH_NAME" -o "$W/verify.jar"
[ "$(md5 "$W/verify.jar")" = "$patched" ] || die "zstd patch verification failed"
echo "hideksu $stock $patched $PATCH_NAME $LABEL" > "$OUT/hideksu-$stock.row"
echo "Built $OUT/$PATCH_NAME ($(( $(wc -c < "$OUT/$PATCH_NAME") / 1024 )) KB)"
echo "row: hideksu $stock $patched $PATCH_NAME $LABEL"
