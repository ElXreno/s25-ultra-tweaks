MODDIR=${0%/*}
cp "$MODDIR/tweaks.sh" /dev/s25tweaks_cleanup.sh || exit 0
cp "$MODDIR/files/efstool" /dev/s25tweaks_efstool 2>/dev/null && chmod 755 /dev/s25tweaks_efstool
cp "$MODDIR/files/sqlite3" /dev/s25tweaks_sqlite3 2>/dev/null && chmod 755 /dev/s25tweaks_sqlite3
unset ASH_STANDALONE
/system/bin/nsenter -t 1 -m -- /system/bin/setsid /system/bin/sh /dev/s25tweaks_cleanup.sh cleanup </dev/null >/dev/null 2>&1 &
