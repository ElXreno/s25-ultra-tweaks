V=/data/adb/s25tweaks

model=$(getprop ro.product.model)
build=$(getprop ro.build.PDA)
csc=$(getprop ro.csc.sales_code)
android=$(getprop ro.build.version.release)

ui_print "- Phone: $model, firmware $build ($csc), Android $android"
case "$model" in
  SM-S938*|SC-52F|SCG32) ;;
  *) abort "! This module is for the Galaxy S25 Ultra (SM-S938*), not $model" ;;
esac

set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in tweaks.sh service.sh action.sh uninstall.sh; do
  set_perm "$MODPATH/$f" 0 0 0755
done
for b in hidemnt omcdec efstool rtsarpatch roccetctl sqlite3 zstd; do
  [ -f "$MODPATH/files/$b" ] && set_perm "$MODPATH/files/$b" 0 0 0755
done

mkdir -p "$V"
picks=$(cat "$V/choices" 2>/dev/null); picks=$(echo $picks)
if [ -n "$picks" ]; then
  ui_print "- Saved picks kept: $picks"
  [ -f "$V/autostart" ] && ui_print "- Apply at boot is on"
fi

export MODULE_HOT_INSTALL_REQUEST=true

if [ "${KSU_HAS_HOT_INSTALL:-}" = true ]; then
  ui_print "- Hot install requested (no reboot needed); open KernelSU > Modules >"
  ui_print "  S25 Ultra Tweaks and tap the WebUI icon to choose and apply tweaks."
else
  ui_print "- Next: reboot, then open KernelSU > Modules > S25 Ultra Tweaks"
  ui_print "  and tap the WebUI icon to choose and apply tweaks."
fi
