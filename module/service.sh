MODDIR=${0%/*}
unset ASH_STANDALONE
/system/bin/nsenter -t 1 -m -- /system/bin/setsid /system/bin/sh "$MODDIR/tweaks.sh" boot </dev/null >/dev/null 2>&1 &
