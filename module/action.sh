MODDIR=${0%/*}
V=/data/adb/s25tweaks
L=$V/tweaks.log
unset ASH_STANDALONE

t=$(cat $V/choices 2>/dev/null); t=$(echo $t)
if [ -z "$t" ]; then
  echo "Open the module page to choose tweaks first (KernelSU > Modules > S25 Ultra Tweaks > WebUI)."
  exit 0
fi

echo "Applying saved picks: $t"
echo "The screen may go black for ~20 s if Android restarts, and this screen may close."
echo "The apply continues in the background; check the WebUI or $L for progress."
echo

out=$(/system/bin/sh "$MODDIR/tweaks.sh" start "$t" full 2>&1); rc=$?
case $rc in
  0) ;;
  3) echo "$out"; echo "Following that apply instead:" ;;
  *) echo "$out"; exit 1 ;;
esac

shown=0; end=$(( $(date +%s) + 360 ))
while [ "$(date +%s)" -lt $end ]; do
  sleep 2
  [ -f $L ] || continue
  n=$(grep -c '' $L)
  [ "$n" -lt $shown ] && shown=0
  [ "$n" -gt $shown ] || continue
  sed -n "$((shown + 1)),${n}p" $L | sed 's/^[0-9.]* //'
  shown=$n
  if grep -q '^[0-9.]* DONE$' $L; then echo; echo "Done."; exit 0; fi
  if grep -q '^[0-9.]* FAILED:' $L; then echo; echo "Stopped at the error above. Reboot undoes all mounts."; exit 1; fi
done
echo
echo "Still running after 6 minutes (log: $L)."
