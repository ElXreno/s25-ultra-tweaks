#!/system/bin/sh
unset ASH_STANDALONE
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH

D=$(cd "$(dirname "$0")" && pwd)
V=${S25T_STATE:-/data/adb/s25tweaks}
mkdir -p $V
L=$V/tweaks.log
R=$V/run
[ -f $D/module.prop ] && MODULE=1 || MODULE=0
APPLY_LOCK=/dev/s25tweaks_apply.lock

lock_alive() { lp=$(cat $APPLY_LOCK/pid 2>/dev/null); [ -n "$lp" ] && kill -0 "$lp" 2>/dev/null; }
[ "$1" = applying ] && { if lock_alive; then echo 1; else echo 0; fi; exit 0; }

STAYS_TILL_REBOOT="battery callrec hotspot6g hideksu"
TWEAK_IDS="hotspot5g hotspot6g callrec nronly dual5g modemboost nocpthrot txboost lteprio roccet hideksu chargewatts btoffload noleaudio lmkfix nosecure netspeed volmonfix battery wearretry features"

KREL=""
PDA=""
FF=/system/etc/floating_feature.xml
KSUJAR=/system/framework/services.jar
KSUOAT=/system/framework/oat/arm64
SYSUI=/system_ext/priv-app/SystemUI/SystemUI.apk
AOD_PKG=com.samsung.android.app.aodservice
AOD_SYS=/system/priv-app/AODService_v80/AODService_v80.apk

LY=$V/layers/$(cat /proc/sys/kernel/random/boot_id)
ly_init() { [ -d $LY ] || { rm -rf $V/layers; mkdir -p $LY; }; }
PL=$V/payload
MFD=$D/files/payloads
MF=$MFD/manifest

OMCDEC=$D/files/omcdec
HIDEMNT=$D/files/hidemnt
ZSTD=$D/files/zstd
[ -f $ZSTD ] && { [ -x $ZSTD ] || chmod 755 $ZSTD 2>/dev/null; }
EFST=$D/files/efstool
if [ -f $EFST ]; then [ -x $EFST ] || chmod 755 $EFST 2>/dev/null; else EFST=/dev/s25tweaks_efstool; fi
RTSARP=$D/files/rtsarpatch
[ -f $RTSARP ] && { [ -x $RTSARP ] || chmod 755 $RTSARP 2>/dev/null; }
ROCCETCTL=$D/files/roccetctl
[ -f $ROCCETCTL ] && { [ -x $ROCCETCTL ] || chmod 755 $ROCCETCTL 2>/dev/null; }
SQ=$D/files/sqlite3
if [ -f $SQ ]; then [ -x $SQ ] || chmod 755 $SQ 2>/dev/null; else SQ=/dev/s25tweaks_sqlite3; fi

csc_paths() {
  SC=$(getprop ro.csc.sales_code)
  CSYS=$(getprop mdc.system.path)
  CSCF=$CSYS/cscfeature.xml
  CCF=$CSYS/customer_carrier_feature.json
  CUST=${CSYS%/system}/customer.xml
  case "$CSYS" in
    /optics/configs/carriers/*/conf/system) _p=${CSYS%/conf/system}; PRISM=/prism/etc/carriers/${_p#/optics/configs/carriers/} ;;
    *) PRISM="" ;;
  esac
}
csc_paths

HIST=/dev/s25tweaks.history
REMOVED=/dev/s25tweaks_removed
REMOVED_MSG="the module was removed earlier in this boot and that install's changes are still mounted; reboot, then apply"
RST_OWED=/dev/s25tweaks_restart_owed
RST_KEPT=/dev/s25tweaks_restart_kept
RST_SIG=/dev/s25tweaks_restart_sig
HKS_OAT_KEEP=$V/oat
HKS_OAT_V=1
HIDEAPPS=$V/hide-apps.txt
HIDESYS=$V/hidemnt-system.txt
CW_BAD=$V/cw.bad
CW_STEPS=/data/user_de/0/com.android.systemui/files/s25tweaks_dcsteps
D5G=$V/dual5g
D5G_F=/policyman/global_defines.xml
D5G_SD=/sdcard/Download/s25tweaks-modem-backup
MB=$V/modemboost
MB_SD=$D5G_SD/modemboost
TB=$V/txboost
TB_SD=$D5G_SD/txboost
TB_F=/nv/item_files/mcs/lmtsmgr/sar/rtsar/rtsar_config
TB_FB=/nv/item_files/mcs/lmtsmgr/sar/rtsar/rtsar_config_backup
LP=$V/lteprio
LP_SD=$D5G_SD/lteprio
LP_BANDS_FILE=$V/lteprio-bands
LP_THRESH_FILE=$V/lteprio-thresh
LP_BPL=/nv/item_files/modem/lte/rrc/efs/band_priority_list_v2
LP_BPL_SUB1=/nv/item_files/modem/lte/rrc/efs/band_priority_list_v2_Subscription01
LP_LFS=/nv/item_files/modem/lte/rrc/efs/lfs_sort_per_band_prio
LP_LFS_SUB1=/nv/item_files/modem/lte/rrc/efs/lfs_sort_per_band_prio_Subscription01
MODEM_DIRTY=0
SDHMS_DIR=/data/data/com.sec.android.sdhms
SDHMS_CP=$SDHMS_DIR/sdhms_cp_low_mode_disable
SDHMS_TM=$SDHMS_DIR/sdhms_lte_fallback_disable
H5_CC_FILE=$V/hotspot5g-cc
H5_FL_FILE=$V/hotspot5g-freqlist
H5_HOSTAPD=/vendor/bin/hw/hostapd
H5_TMP=/dev/s25tweaks_hostapd
H5_PROP=vendor.wifiap.5g_freqlist
H5_MARK=/dev/s25tweaks_h5
H6_PROP=vendor.wifiap.6gbandcountry
H6_NO=$V/hotspot6g.no
LMK_RO=ro.lmk.swap_compression_ratio
LMK_DC=persist.device_config.lmkd_native.swap_compression_ratio
LMK_VAL=3
LMK_SWAP=60
LMK_SWAP_PROP=sys.sysctl.swappiness
LMK_UNDO=$V/undo/lmkfix
LMK_SWAP_UNDO=$V/undo/lmkfix-swap
ROCCET_PIN=/sys/fs/bpf/s25tweaks_roccet
ROCCET_UNDO=$V/undo/roccet
BT_PKG=com.android.bluetooth
BT_PROP=persist.bluetooth.samsung.a2dp_offload.cap
BT_CAP_STOCK=sbc-aptx-ssc-hifi
BT_CAP_ON=sbc-aac-aptx-ldac-ssc-hifi
BT_TMP=/dev/s25tweaks_btoffload
BT_BAD=$V/btoffload.bad
LEA_PROPS="bluetooth.profile.bap.broadcast.assist.enabled bluetooth.profile.bap.broadcast.source.enabled bluetooth.profile.bap.unicast.client.enabled bluetooth.profile.csip.set_coordinator.enabled bluetooth.profile.hap.client.enabled bluetooth.profile.mcp.server.enabled bluetooth.profile.ccp.server.enabled bluetooth.profile.vcp.controller.enabled persist.bluetooth.samsung.leaudio.livecast"
LEA_UNDO=$V/undo/noleaudio
NS_KEY=network_speed
NS_UNDO=$V/undo/netspeed
VM_KEY=volume_monitor
VM_UNDO=$V/undo/volmonfix
WR_FLAG=enable_off_retry_strategy
WR_CFG=com.google.android.gms.wearable
WR_SNAP=/data/data/com.google.android.gms/files/phenotype/shared/$WR_CFG.pb
WR_MARK=$V/gms-wearretry.ok
MD5_CACHE=/dev/s25tweaks_md5
MD5_KEEP=$V/md5.keep
QK=/dev/s25tweaks_quick
QGATED="dual5g modemboost txboost lteprio"
BATT_EFS="HwParamBattQR batt_beginning_date asoc batt_discharge_level"
CCF_NR=ccf_nr.json

MNT=""
PKGS=""
FF_OK=""
NL='
'

owe() { restart=1; grep -qxF "$1" $RST_OWED 2>/dev/null || echo "$1" >> $RST_OWED; }

fw_sig() {
  fs_l=$(awk -v s="$SYSUI" -v a="$AOD_SYS" '$5 ~ /^\/(system|system_ext|product|optics|prism)(\/|$)/ && $5 != s && $5 != a { print $1, $3, $4, $5 }' /proc/self/mountinfo 2>/dev/null)
  echo "$fs_l"
  stat -c '%n %i %s %Y' $(echo "$fs_l" | cut -d' ' -f4) 2>/dev/null
}

mnt_roots() { awk -v p="$1" '$5 == p { print $4 }' /proc/self/mountinfo 2>/dev/null; }

covered() {
  bound "$1" || return 1
  cv_m=$(awk -v p="$1" '$5 == p || $5 == "/" || index(p, $5 "/") == 1 { m = $5 } END { print m }' /proc/self/mountinfo 2>/dev/null)
  [ -z "$cv_m" ] || [ "$cv_m" = "$1" ]
}

keep_stock() {
  ly_init
  mkdir -p $LY/stock
  STOCK=$LY/stock/$2
  if covered "$1"; then
    [ -s $STOCK ] && return 0
    STOCK=""
    return 1
  fi
  cmp -s "$1" $STOCK 2>/dev/null && return 0
  if cp "$1" $STOCK.new 2>/dev/null && cmp -s "$1" $STOCK.new; then
    mv -f $STOCK.new $STOCK
    return 0
  fi
  rm -f $STOCK.new $STOCK
  STOCK=$1
}

log() {
  read -r lg_up lg_x < /proc/uptime
  m="$lg_up $*"
  echo "$m" >> $L
  echo "$m" >> $HIST 2>/dev/null
  echo "s25tweaks: $*" > /dev/kmsg
  fsync $L 2>/dev/null || sync
}

fail() { log "FAILED: $*"; exit 1; }
wait_for() { n=$1; shift; while [ $n -gt 0 ]; do "$@" && return 0; n=$((n-1)); sleep 1; done; return 1; }

mounted() {
  if [ -n "$MNT" ]; then case "$MNT" in *" $1 $2 "*) return 0 ;; esac; return 1; fi
  grep -qF " $1 $2 " /proc/mounts
}

bound() {
  if [ -n "$MNT" ]; then case "$MNT" in *" $1 "*) return 0 ;; esac; return 1; fi
  grep -qF " $1 " /proc/mounts
}

pkgs_take() {
  PKGS=$(pm list packages -f --show-versioncode --user 0 2>/dev/null)
  case "$PKGS" in *"=android versionCode:"[0-9]*) ;; *) PKGS="" ;; esac
}

snap_take() {
  MNT=$(cat /proc/mounts 2>/dev/null)
  pkgs_take
  FF_OK=""
  if ff_ok; then FF_OK=1; else FF_OK=0; fi
}

pkg_has() {
  if [ -n "$PKGS" ]; then case "$PKGS" in *"=$1 versionCode:"*) return 0 ;; esac; return 1; fi
  pm path "$1" >/dev/null 2>&1
}

pkg_code() {
  echo "$PKGS" | awk -v p="$1" '{ n = $1; sub(/.*=/, "", n); if (n == p) { sub(/^versionCode:/, "", $2); print $2; exit } }'
}

ff_ok() { case "$FF_OK" in 1) return 0 ;; 0) return 1 ;; esac; grep -q '</SecFloatingFeatureSet>' $FF 2>/dev/null; }
has() { case " $TWEAKS " in *" $1 "*) return 0 ;; esac; return 1; }

apply_exit() {
  for ae_j in ${JOBS:-}; do wait ${ae_j#*:} 2>/dev/null; done
  [ -n "${H6_SHIP:-}" ] && [ -x /data/adb/ksu/bin/resetprop ] && /data/adb/ksu/bin/resetprop ro.product_ship "$H6_SHIP"
  sync
  if [ "${S25T_LOCKED:-0}" = 1 ]; then
    if [ "${APPLY_END:-}" = done ]; then
      if [ -z "$picks" ]; then ae_t="Applied with nothing picked."
      elif [ -n "$off" ]; then ae_t="Applied:${on:- none}. Not on:$off (see WebUI)."
      else ae_t="Applied:$on"; fi
    else
      ae_t=$(grep ' FAILED: ' $L 2>/dev/null | tail -n 1 | sed 's/^[^ ]* FAILED: //')
      ae_t="Applying tweaks failed: ${ae_t:-stopped early}. See $L."
    fi
    timeout 10 cmd notification post -S bigtext -t "S25 tweaks" s25tweaks "$ae_t" </dev/null >/dev/null 2>&1 &
  fi
  rm -rf $APPLY_LOCK
}

md5_fs() { case "$(stat -L -f -c %t "$1" 2>/dev/null)" in e0f5e1e2|ef53|f2f52010) return 0 ;; esac; return 1; }

md5() {
  md5_k=$(stat -L -c '%d.%i.%s.%Y.%Z' "$1" 2>/dev/null)
  case "$md5_k" in ''|*[!0-9.]*|.*|*..*|*.) md5_k="" ;; esac
  md5_v=""
  if [ -n "$md5_k" ] && [ -f $MD5_CACHE ]; then
    while read -r md5_ck md5_cv; do
      [ "$md5_ck" = "$md5_k" ] && [ ${#md5_cv} = 32 ] && { md5_v=$md5_cv; break; }
    done < $MD5_CACHE
  fi
  [ -n "$md5_v" ] && { echo "$md5_v"; return 0; }
  md5_p=""
  if [ -n "$md5_k" ]; then
    case "$1" in
      /proc/*|*[!A-Za-z0-9._/+-]*) ;;
      /*) md5_fs "$1" && md5_p=$(getprop ro.build.fingerprint) &&
        case "$md5_p" in ''|*[!A-Za-z0-9._/:+-]*) md5_p="" ;; *) md5_p="$md5_p|$1|$md5_k" ;; esac ;;
    esac
  fi
  if [ -n "$md5_p" ] && [ -f $MD5_KEEP ]; then
    md5_v=$(awk -v k="$md5_p" '$1 == k && $2 ~ /^[0-9a-f]+$/ && length($2) == 32 { print $2; exit }' $MD5_KEEP 2>/dev/null)
    [ -n "$md5_v" ] && { { echo "$md5_k $md5_v" >> $MD5_CACHE; } 2>/dev/null; echo "$md5_v"; return 0; }
  fi
  md5_t=$(date +%s)
  md5_v=$(md5sum "$1" 2>/dev/null | cut -d' ' -f1)
  if [ -n "$md5_k" ] && [ ${#md5_v} = 32 ] && [ $((md5_t - ${md5_k##*.})) -ge 2 ]; then
    { echo "$md5_k $md5_v" >> $MD5_CACHE; } 2>/dev/null
    if [ -n "$md5_p" ]; then
      { echo "$md5_p $md5_v" >> $MD5_KEEP
        [ "$(grep -c '' $MD5_KEEP)" -le 200 ] || { tail -n 100 $MD5_KEEP > $MD5_KEEP.t && mv -f $MD5_KEEP.t $MD5_KEEP; }; } 2>/dev/null
    fi
  fi
  echo "$md5_v"
}

set_meta() {
  [ "$(stat -c %a "$1" 2>/dev/null)" = "$2" ] || chmod $2 "$1"
  [ -n "$3" ] && [ "$(ls -Z "$1" 2>/dev/null | cut -d' ' -f1)" = "$3" ] || chcon "$3" "$1"
}

klog() { ( dmesg ) 2>/dev/null || timeout 1 cat /dev/kmsg 2>/dev/null | sed 's/^[^;]*;//'; }

scrub() {
  sed -E -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g' \
    -e 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/<mac>/g' \
    -e 's/(^|[^0-9])[0-9]{14,17}([^0-9]|$)/\1<number>\2/g' \
    -e 's/((device|account|profile|owner|user)[Nn]ame=|[(, ]name=)[^,)]+/\1<name>/g' \
    -e 's/(account=)[^,)]+/\1<account>/g' \
    -e 's/(sae_password|wpa_passphrase|psk)=.*/\1=<redacted>/g' |
    if [ -n "${sn:-}" ]; then sed "s/$sn/<serial>/g"; else cat; fi
}

take_lock() {
  if ! mkdir $APPLY_LOCK 2>/dev/null; then
    lock_alive && return 1
    rm -rf $APPLY_LOCK
    mkdir $APPLY_LOCK 2>/dev/null || return 1
  fi
  echo $$ > $APPLY_LOCK/pid
}

to_root_cgroup() { echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null; }
wifi_off() { cmd wifi status 2>/dev/null | grep -q "Wifi is disabled"; }
wifi_on() { cmd wifi status 2>/dev/null | grep -q "Wifi is enabled"; }

job() {
  mkdir -p $R
  rm -f $R/job.$1
  ( trap - EXIT; QOK=""; GMS_RESTART=0; rst_was=0; $2
    echo "ok ${GMS_RESTART:-0} ${rst_was:-0}${QOK:-}" > $R/job.$1 ) </dev/null &
  JOBS="$JOBS $1:$!"
}

job_wait() {
  jw_f=""
  for jw_j in $JOBS; do wait ${jw_j#*:} 2>/dev/null; done
  for jw_j in $JOBS; do
    jw_n=${jw_j%%:*}
    if [ -s $R/job.$jw_n ] && read -r jw_s jw_g jw_w jw_q < $R/job.$jw_n && [ "$jw_s" = ok ]; then
      [ "$jw_g" = 1 ] && GMS_RESTART=1
      [ "$jw_w" = 1 ] && rst_was=1
      QOK="${QOK:-} $jw_q"
    else
      jw_f="$jw_f $jw_n"
    fi
    rm -f $R/job.$jw_n
  done
  JOBS=""
  [ -z "$jw_f" ] || { grep -q '^[0-9.]* FAILED:' $L || log "FAILED: a step of the apply stopped (${jw_f# })"; exit 1; }
}

hks_row() { m=$(md5 $KSUJAR); [ -f $MF ] && awk -v m="$m" '$1 == "hideksu" && ($2 == m || $3 == m) { print $2, $3, $4, $5; exit }' $MF; }
hks_builds() { [ -f $MF ] && awk '$1 == "hideksu" { print $5 }' $MF | tr '\n' ',' | sed 's/,$//; s/,/, /g'; }

cw_rowof() { m=$(md5 "$2"); [ -f $MF ] && awk -v k="$1" -v m="$m" '$1 == k && ($2 == m || $3 == m) { print $1, $2, $3, $4, $5; exit }' $MF; }
cw_row() { cw_rowof systemui $SYSUI; }
cw_builds() { [ -f $MF ] && awk -v k="$1" '$1 == k { print $5 }' $MF | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g'; }

h5_cc() {
  cc=""
  [ -f $H5_CC_FILE ] && cc=$(tr -d ' \t\r\n' < $H5_CC_FILE 2>/dev/null)
  case "$cc" in [A-Z][A-Z]) echo "$cc" ;; *) echo SG ;; esac
}
h5_fl() {
  fl=""
  [ -f $H5_FL_FILE ] && fl=$(tr -s ' \t\r\n' ' ' < $H5_FL_FILE 2>/dev/null | sed 's/^ //; s/ $//')
  case "$fl" in
    stock|off) echo "" ;;
    ''|*[!0-9\ -]*) echo "5180-5240" ;;
    *) case "$fl" in *[0-9]*) [ ${#fl} -le 80 ] && echo "$fl" || echo "5180-5240" ;; *) echo "5180-5240" ;; esac ;;
  esac
}
h5_row() { m=$(md5 $H5_HOSTAPD); [ -f $MF ] && awk -v m="$m" '$1 == "hostapd" && ($2 == m || $3 == m) { print $2, $3, $4, $5; exit }' $MF; }
h5_live() { cmd wifi get-country-code 2>/dev/null | sed -n 's/^Wifi Country Code = //p'; }
h5_override() { dumpsys wifi 2>/dev/null | grep -m1 'mOverrideCountryCode:' | sed 's/.*mOverrideCountryCode: *//; s/ .*//'; }
h5_on() {
  [ -f $H5_MARK ] && [ "$(h5_live)" = "$(h5_cc)" ] || return 1
  fl=$(h5_fl)
  [ -z "$fl" ] && return 0
  set -- $(h5_row)
  [ -n "$1" ] || return 0
  bound $H5_HOSTAPD && [ "$(getprop $H5_PROP)" = "$fl" ]
}

h5_hostapd_apply() {
  fl=$(h5_fl)
  if [ -z "$fl" ]; then
    setprop $H5_PROP ""
    log "hotspot5g: 5 GHz channel left at stock (ch 149)"
    return 0
  fi
  set -- $(h5_row)
  if [ -z "$1" ]; then
    log "hotspot5g: warning: hostapd (md5 $(md5 $H5_HOSTAPD)) isn't in bundled payloads; 5 GHz stays on stock ch 149"
    return 0
  fi
  pf=$MFD/hostapd/$3
  [ -f "$pf" ] || { log "hotspot5g: warning: bundled patch $pf missing; 5 GHz stays on stock ch 149"; return 0; }
  [ -x $ZSTD ] || { log "hotspot5g: warning: files/zstd missing; 5 GHz stays on stock ch 149"; return 0; }
  if ! bound $H5_HOSTAPD || [ "$(md5 $H5_HOSTAPD)" != "$2" ]; then
    bound $H5_HOSTAPD && umount $H5_HOSTAPD 2>/dev/null
    [ "$(md5 $H5_HOSTAPD)" = "$1" ] || { log "hotspot5g: warning: stock hostapd MD5 mismatch; 5 GHz stays on stock ch 149"; return 0; }
    mkdir -p $PL/hostapd
    hp_bin=$PL/hostapd/hostapd
    if [ "$(md5 "$hp_bin")" != "$2" ]; then
      $ZSTD -q -f -d --long=28 --patch-from="$H5_HOSTAPD" "$pf" -o "$hp_bin.new" || {
        rm -f "$hp_bin.new"
        log "hotspot5g: warning: hostapd zstd patch failed; 5 GHz stays on stock ch 149"
        return 0
      }
      [ "$(md5 "$hp_bin.new")" = "$2" ] || {
        rm -f "$hp_bin.new"
        log "hotspot5g: warning: rebuilt hostapd MD5 mismatch; 5 GHz stays on stock ch 149"
        return 0
      }
      mv "$hp_bin.new" "$hp_bin"
    fi
    mkdir -p $H5_TMP
    mounted $H5_TMP tmpfs || mount -t tmpfs -o mode=755,seclabel s25tweaks_hostapd $H5_TMP || {
      log "hotspot5g: warning: couldn't mount tmpfs for hostapd"
      return 0
    }
    cp "$hp_bin" $H5_TMP/hostapd &&
      chown root:shell $H5_TMP/hostapd &&
      chmod 755 $H5_TMP/hostapd &&
      chcon u:object_r:hal_wifi_hostapd_default_exec:s0 $H5_TMP/hostapd || {
      log "hotspot5g: warning: couldn't stage patched hostapd"
      return 0
    }
    mount -o bind $H5_TMP/hostapd $H5_HOSTAPD && mount -o remount,ro,bind $H5_HOSTAPD || {
      log "hotspot5g: warning: couldn't bind patched hostapd"
      return 0
    }
    ip link show swlan0 >/dev/null 2>&1 || stop hostapd 2>/dev/null || true
  fi
  setprop $H5_PROP "$fl"
  log "hotspot5g: 5 GHz hostapd channel/freqlist set to '$fl' (toggling Mobile Hotspot applies immediately)"
}

h5_hostapd_off() {
  h5_ho=1
  if [ -n "$(getprop $H5_PROP)" ]; then
    setprop $H5_PROP ""
    h5_ho=0
  fi
  if bound $H5_HOSTAPD; then
    umount $H5_HOSTAPD 2>/dev/null
    h5_ho=0
  fi
  if mounted $H5_TMP tmpfs; then
    umount $H5_TMP 2>/dev/null
    rmdir $H5_TMP 2>/dev/null
  fi
  ip link show swlan0 >/dev/null 2>&1 || stop hostapd 2>/dev/null || true
  return $h5_ho
}

hotspot5g_apply() {
  cc=$(h5_cc)
  h5_hostapd_apply
  h5_n=20
  while [ $h5_n -gt 0 ]; do
    cmd wifi force-overlay-config-value bool config_wifiStaDynamicCountryCodeUpdateSupported enabled true >/dev/null 2>&1
    cmd wifi force-country-code enabled "$cc" >/dev/null 2>&1
    [ "$(h5_live)" = "$cc" ] && [ "$(h5_override)" = "$cc" ] && break
    h5_n=$((h5_n - 1))
    sleep 0.5
  done
  if [ "$(h5_live)" != "$cc" ] && wifi_on; then
    cmd wifi set-wifi-enabled disabled >/dev/null 2>&1
    sleep 1
    cmd wifi set-wifi-enabled enabled >/dev/null 2>&1
    h5_n=20
    while [ $h5_n -gt 0 ]; do
      wifi_on && [ "$(h5_live)" = "$cc" ] && break
      h5_n=$((h5_n - 1))
      sleep 0.5
    done
  fi
  if [ "$(h5_live)" = "$cc" ]; then
    echo "$cc" > $H5_MARK
    log "hotspot5g: Wi-Fi country code forced to $cc (5 GHz and 6 GHz hotspot unlocked)"
    return 0
  fi
  log "hotspot5g: warning: country code is $(h5_live | grep . || echo unknown), expected $cc (override=$(h5_override | grep . || echo none))"
  return 1
}

hotspot5g_off() {
  h5_did=1
  if [ -f $H5_MARK ] || { ov=$(h5_override); [ -n "$ov" ] && [ "$ov" != null ]; }; then
    cmd wifi force-country-code disabled >/dev/null 2>&1
    cmd wifi force-overlay-config-value bool config_wifiStaDynamicCountryCodeUpdateSupported disabled >/dev/null 2>&1
    rm -f $H5_MARK
    h5_did=0
  fi
  h5_hostapd_off && h5_did=0
  return $h5_did
}

h6_offered() { dumpsys sem_wifi 2>/dev/null | grep -q '6g_Country:true'; }
h6_key() { echo "$(getprop ro.build.PDA) $(mod_ver)"; }

hotspot6g_pre() {
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || { log "hotspot6g: KernelSU resetprop not found; skipped"; return 1; }
  if [ "${S25T_BOOT:-0}" = 1 ] && [ -f $H6_NO ] && [ "$(cat $H6_NO)" = "$(h6_key)" ]; then
    log "hotspot6g: skipped: this firmware didn't take Samsung's 6 GHz override last time; apply from WebUI to retry"
    return 1
  fi
  $RP $H6_PROP 1
  h6_offered && { rm -f $H6_NO; log "hotspot6g: already offered (6g_Country:true)"; return 1; }
  owe "hotspot6g: 6 GHz override"
  H6_SHIP=$(getprop ro.product_ship)
  [ "$H6_SHIP" = false ] && H6_SHIP=""
  [ -n "$H6_SHIP" ] && $RP ro.product_ship false
  H6_WAIT=1
  log "hotspot6g: 6 GHz hotspot override set; loads with the framework restart (country stays $(getprop ro.csc.countryiso_code))"
}

hotspot6g_post() {
  [ "${H6_WAIT:-0}" = 1 ] || return 0
  RP=/data/adb/ksu/bin/resetprop
  n=30
  until h6_offered; do n=$((n - 1)); [ $n = 0 ] && break; sleep 2; done
  [ -n "$H6_SHIP" ] && $RP ro.product_ship "$H6_SHIP"
  H6_SHIP=""
  if h6_offered; then
    rm -f $H6_NO
    log "hotspot6g: Mobile Hotspot > Band now offers 6 GHz (needs WPA3)"
  else
    h6_key > $H6_NO
    log "hotspot6g: firmware didn't take Samsung's 6 GHz override; 6 GHz not offered"
  fi
}

ff_tags=""
ff_kv=""
ff_set() {
  case "$2" in *'&'*|*"$NL"*) fail "ff_set $1: value has & or newline" ;; esac
  ff_kv="$ff_kv$1=$2$NL"
}

ff_apply() {
  [ -z "$ff_tags" ] && [ -z "$ff_kv" ] && return 1
  mkdir -p $R
  if ! keep_stock $FF floating_feature.xml; then
    owe "feature flags"
    umount $FF
    keep_stock $FF floating_feature.xml || STOCK=$FF
  fi
  ffs=$STOCK
  for t in $ff_tags; do grep -q "<SEC_FLOATING_FEATURE_$t>TRUE<" $ffs || ff_set $t TRUE; done
  printf '%s' "$ff_kv" > $R/ff.kv
  o=$(awk -v kvf=$R/ff.kv '
    BEGIN { while ((getline l < kvf) > 0) { i = index(l, "="); ord[++n] = i ? substr(l, 1, i - 1) : l } }
    { s = $0; while (match(s, /<SEC_FLOATING_FEATURE_[A-Za-z0-9_]+>[^<]*/)) {
        t = substr(s, RSTART + 22, RLENGTH - 22); j = index(t, ">"); k = substr(t, 1, j - 1)
        if (!(k in got)) got[k] = substr(t, j + 1)
        s = substr(s, RSTART + RLENGTH) } }
    END { for (i = 1; i <= n; i++) if (ord[i] in got) printf "%s=%s ", ord[i], got[ord[i]] }' $ffs)
  [ -n "$o" ] && log "feature flags: stock values $o"
  awk -v kvf=$R/ff.kv '
    BEGIN { while ((getline l < kvf) > 0) { i = index(l, "="); k = substr(l, 1, i - 1); val[k] = substr(l, i + 1); ord[++n] = k } }
    match($0, /<SEC_FLOATING_FEATURE_[A-Z0-9_]+>/) { k = substr($0, RSTART + 22, RLENGTH - 23)
      if (k in val) { $0 = substr($0, 1, RSTART + RLENGTH - 1) val[k] "</SEC_FLOATING_FEATURE_" k ">"; seen[k] = 1 } }
    /<\/SecFloatingFeatureSet>/ { for (i = 1; i <= n; i++) if (!(ord[i] in seen))
      print "    <SEC_FLOATING_FEATURE_" ord[i] ">" val[ord[i]] "</SEC_FLOATING_FEATURE_" ord[i] ">" }
    { print }' $ffs > $R/ff.new
  grep -q '</SecFloatingFeatureSet>' $R/ff.new || fail "floating_feature edit"
  ff_what=$(printf '%s' "$ff_kv" | cut -d= -f1 | tr '\n' ' ')
  if bound $FF && cmp -s $R/ff.new $FF; then
    rm -f $R/ff.new
    log "feature flags already on: $ff_what"
    return 0
  fi
  owe "feature flags"
  covered $FF && umount $FF
  mv $R/ff.new $R/floating_feature.xml
  chmod 644 $R/floating_feature.xml
  chcon u:object_r:system_file:s0 $R/floating_feature.xml
  mount --bind $R/floating_feature.xml $FF || fail "floating_feature bind mount"
  log "feature flags on: $ff_what"
}

battery_auth() {
  PS=/sys/class/power_supply
  T=/dev/s25tweaks_ps
  E=/efs/FactoryApp
  mounted $PS tmpfs && { log "battery: auth IC already present"; return 0; }
  for f in $BATT_EFS; do
    [ -f $E/$f ] || { log "battery: $E/$f missing; skipping auth IC overlay"; return 1; }
  done
  [ -e $PS/sec_auth ] && { log "battery: phone already has hardware battery auth IC"; return 0; }
  owe "battery: auth IC"
  mkdir -p $T
  mount -t tmpfs -o mode=755,context=u:object_r:sysfs:s0 s25tweaks_ps $T
  for e in $(ls $PS); do ln -s "$(readlink $PS/$e)" $T/$e; done
  mkdir $T/sec_auth
  mount -t tmpfs -o mode=755,uid=1000,gid=1000,context=u:object_r:sysfs_battery:s0 s25tweaks_auth $T/sec_auth
  w() { printf '%s' "$1" > $T/sec_auth/$2; }
  w "$(cat $E/HwParamBattQR)" qr_code
  w 1 presence
  w 1 batt_auth
  w "$(cat $E/batt_beginning_date)" first_use_date
  w 0 fai_expired
  w "$(cat $E/asoc)" asoc
  w "$(cat $E/batt_discharge_level)" batt_discharge_level
  [ -f $E/batt_full_status_usage ] && w "$(cat $E/batt_full_status_usage)" batt_full_status_usage
  chown 1000:1000 $T/sec_auth/*
  chmod 664 $T/sec_auth/*
  mount --rbind $T $PS || fail "power_supply overlay"
  log "battery: auth IC presented"
}

csc_unbind() {
  for f in $CSCF $CUST $PRISM; do
    [ -n "$f" ] || continue
    n=0
    while bound $f && [ $n -lt 5 ]; do umount $f; n=$((n + 1)); done
  done
  return 0
}
csc_bound() { for f in $CSCF $CUST $PRISM; do [ -n "$f" ] && bound $f && return 0; done; return 1; }

REC_KEYS="<CscFeature_VoiceCall_ConfigRecording>RecordingAllowed</CscFeature_VoiceCall_ConfigRecording>
<CscFeature_VoiceCall_SupportVoiceRecordingDuringHoldCall>TRUE</CscFeature_VoiceCall_SupportVoiceRecordingDuringHoldCall>"

callrec_make() {
  chmod 755 $OMCDEC 2>/dev/null
  $OMCDEC ${2:-$CSCF} > $1.dec 2>>$L || { log "callrec: couldn't decode $CSCF"; rm -f $1.dec; return 1; }
  sets=$(grep -c '</FeatureSet>' $1.dec)
  lines=$(grep -cE '^[[:space:]]*</FeatureSet>[[:space:]]*$' $1.dec)
  if ! grep -q '</SamsungMobileFeature>' $1.dec || [ "$sets" = 0 ] || [ "$sets" != "$lines" ] || grep -q '<CscFeature_.*<CscFeature_' $1.dec; then
    log "callrec: $CSCF isn't laid out one feature per line; skipped"
    rm -f $1.dec
    return 1
  fi
  echo "$REC_KEYS" | awk 'NR == FNR { k[++n] = $0; next }
    /<CscFeature_VoiceCall_ConfigRecording>|<CscFeature_VoiceCall_SupportVoiceRecordingDuringHoldCall>/ { next }
    /^[ \t]*<\/FeatureSet>/ { i = $0; sub(/<.*/, "", i); for (j = 1; j <= n; j++) print i "  " k[j] }
    { print }' - $1.dec > $1 && rm -f $1.dec
  [ "$(grep -c 'ConfigRecording>RecordingAllowed<' $1)" = "$sets" ] || { log "callrec: editing $CSCF failed"; rm -f $1; return 1; }
}

callrec_alone() {
  set -- $(mnt_roots $CSCF)
  [ $# = 1 ] || return 1
  case "$1" in */csc_callrec.xml) ;; *) return 1 ;; esac
  return 0
}

callrec_apply() {
  mkdir -p $R
  cr_keep=0
  cr_src=""
  if callrec_alone && keep_stock $CSCF cscfeature.xml; then
    cr_keep=1
    cr_src=$STOCK
  else
    csc_bound && owe "callrec: carrier config"
    csc_unbind
    keep_stock $CSCF cscfeature.xml
  fi
  if ! callrec_make $R/csc_callrec.new $cr_src; then
    [ $cr_keep = 1 ] && { owe "callrec: carrier config"; csc_unbind; }
    return 1
  fi
  if [ $cr_keep = 1 ]; then
    if cmp -s $R/csc_callrec.new $CSCF; then
      rm -f $R/csc_callrec.new
      log "callrec: call recording already on in $SC carrier config (Phone > Settings > Record calls)"
      return 0
    fi
    owe "callrec: carrier config"
    csc_unbind
  fi
  mv -f $R/csc_callrec.new $R/csc_callrec.xml
  chmod 644 $R/csc_callrec.xml
  chcon u:object_r:vendor_configs_file:s0 $R/csc_callrec.xml
  owe "callrec: carrier config"
  mount --bind $R/csc_callrec.xml $CSCF || fail "bind $CSCF"
  log "callrec: call recording on in $SC carrier config (Phone > Settings > Record calls)"
}

nr_ours() { [ -n "$CCF" ] && grep " $CCF " /proc/self/mountinfo 2>/dev/null | tail -n 1 | grep -q "/$CCF_NR "; }

nr_drop() {
  owe "nronly: carrier features"
  n=0
  while nr_ours && [ $n -lt 5 ]; do umount -l $CCF || break; n=$((n + 1)); done
  nr_ours && { log "nronly: warning: couldn't unmount $CCF; reboot clears it"; return 1; }
  return 0
}

nronly_apply() {
  mkdir -p $R
  chmod 755 $OMCDEC 2>/dev/null
  nr_keep=0
  nr_src=$CCF
  if nr_ours; then
    set -- $(mnt_roots $CCF)
    if [ $# = 1 ] && keep_stock $CCF customer_carrier_feature.json; then
      nr_keep=1
      nr_src=$STOCK
    else
      nr_drop || return 1
    fi
  fi
  [ $nr_keep = 1 ] || bound $CCF || keep_stock $CCF customer_carrier_feature.json
  $OMCDEC $nr_src > $R/ccf_nr.dec 2>>$L || { [ $nr_keep = 1 ] && nr_drop; log "nronly: couldn't decode $CCF"; rm -f $R/ccf_nr.dec; return 1; }
  awk 'function v(l) { sub(/^[^:]*: *"/, "", l); sub(/" *,? *$/, "", l); return l }
    /"feature": *\{ *$/ { print; inb = 1; n = 0; next }
    inb && /^[ \t]*\}/ {
      nl = ""; sm = ""; k = 0; ind = ""
      for (i = 1; i <= n; i++) {
        if (b[i] !~ /^[ \t]*"[^"]+": *"([^"\\]|\\.)*" *,? *$/) bad = 1
        if (ind == "") { ind = b[i]; sub(/[^ \t].*/, "", ind) }
        if (b[i] ~ /"CarrierFeature_VoiceCall_ConfigNetworkList"/) nl = v(b[i])
        else if (b[i] ~ /"CarrierFeature_Setting_CustNetworkSelMenu4"/) sm = v(b[i])
        else { e = b[i]; sub(/ *, *$/, "", e); o[++k] = e }
      }
      if (ind == "") { ind = $0; sub(/[^ \t].*/, "", ind); ind = ind "  " }
      if (index(nl, "_Add5gOnly") == 0) nl = nl "_Add5gOnly"
      if (index(sm, "LTEONLY") == 0) sm = (sm == "" ? "LTEONLY" : sm ",LTEONLY")
      o[++k] = ind "\"CarrierFeature_Setting_CustNetworkSelMenu4\": \"" sm "\""
      o[++k] = ind "\"CarrierFeature_VoiceCall_ConfigNetworkList\": \"" nl "\""
      for (i = 1; i <= k; i++) print o[i] (i < k ? "," : "")
      print; inb = 0; next }
    inb { b[++n] = $0; next }
    { print }
    END { if (bad || inb) exit 1 }' $R/ccf_nr.dec > $R/ccf_nr.txt
  ok=$?
  blocks=$(grep -c '"feature": *{ *$' $R/ccf_nr.dec)
  if [ $ok != 0 ] || [ "$blocks" -lt 1 ] || [ "$(grep -c '_Add5gOnly' $R/ccf_nr.txt)" != "$blocks" ] ||
     [ "$(grep -c '"CarrierFeature_Setting_CustNetworkSelMenu4": "[^"]*LTEONLY' $R/ccf_nr.txt)" != "$blocks" ]; then
    [ $nr_keep = 1 ] && nr_drop
    log "nronly: $CCF isn't laid out as expected; skipped"
    rm -f $R/ccf_nr.dec $R/ccf_nr.txt
    return 1
  fi
  if [ $nr_keep = 1 ]; then
    if $OMCDEC $CCF 2>/dev/null | cmp -s - $R/ccf_nr.txt; then
      rm -f $R/ccf_nr.dec $R/ccf_nr.txt
      log "nronly: LTE only and 5G only already in Network mode"
      return 0
    fi
    nr_drop || { rm -f $R/ccf_nr.dec $R/ccf_nr.txt; return 1; }
  fi
  $OMCDEC -e $R/ccf_nr.txt > $R/$CCF_NR.new 2>>$L && $OMCDEC $R/$CCF_NR.new 2>/dev/null | cmp -s - $R/ccf_nr.txt || {
    log "nronly: encoding edited carrier features failed; skipped"
    rm -f $R/$CCF_NR.new $R/ccf_nr.dec $R/ccf_nr.txt
    return 1
  }
  mv $R/$CCF_NR.new $R/$CCF_NR
  rm -f $R/ccf_nr.dec $R/ccf_nr.txt
  chmod 644 $R/$CCF_NR
  chcon u:object_r:vendor_configs_file:s0 $R/$CCF_NR
  owe "nronly: carrier features"
  mount --bind $R/$CCF_NR $CCF || { log "nronly: couldn't bind $CCF"; return 1; }
  log "nronly: LTE only and 5G only added to Network mode for both SIMs"
}

nronly_off() {
  nr_ours || return 1
  nr_drop || return 1
  log "nronly: not picked; Network mode back to stock"
}

PB_AWK='
  function byte(k) { return k < n ? b[k] : oob }
  function varint(   v, m, c) { v = 0; m = 1
    while (i < n) { c = byte(i); i++; v += (c % 128) * m; m *= 128; if (c < 128) break }
    return v }
  function isname(p, l,   k) { if (p + l > n) l = n - p; if (l != nf) return 0
    for (k = 1; k <= nf; k++) if (b[p + k - 1] != F[k]) return 0
    return 1 }
  BEGIN { for (j = 0; j < 256; j++) H[sprintf("%02x", j)] = j
    nf = split(fb, F, " "); for (j = 1; j <= nf; j++) F[j] = H[F[j]]
    oob = (index("0123456789abcdef", "") - 1) * 17 }
  { for (j = 1; j <= NF; j++) b[n++] = H[$j] }'

pb_hex() { printf '%s' "$1" | od -An -v -tx1 | tr -s ' \n' ' '; }

pb_drop_flag() {
  pd_f=$1
  pd_r=$(od -An -v -tx1 "$pd_f" | awk -v fb="$(pb_hex "$2")" "$PB_AWK"'
    END { i = 0; m = 0
      while (i < n && m < 8) {
        st = i; key = varint(); wt = key % 8; fn = int(key / 8)
        if (wt == 0) varint()
        else if (wt == 1) i += 8
        else if (wt == 5) i += 4
        else if (wt == 2) { len = varint(); p = i; i += len
          if (fn == 5 && byte(p) == 10) { q = p + 1; save = i; i = q; nl = varint(); nstart = i; i = save
            if (nl == nf && isname(nstart, nl)) { m++; s[m] = st; e[m] = (i > n ? n : i) } } }
        else break
      }
      for (k = m; k >= 1; k--) print s[k], e[k] }')
  set -- $pd_r
  while [ $# -ge 2 ]; do
    head -c $1 "$pd_f" > "$pd_f.a" && tail -c +$(($2 + 1)) "$pd_f" > "$pd_f.b" && cat "$pd_f.a" "$pd_f.b" > "$pd_f" || break
    shift 2
  done
  rm -f "$pd_f.a" "$pd_f.b"
}

db_copy() {
  dc_k=$(stat -c '%s %y' "$1" "$1-wal" 2>/dev/null)
  cp "$1" "$2/p.db" && { [ ! -f "$1-wal" ] || cp "$1-wal" "$2/p.db-wal"; } || return 1
  [ -n "$dc_k" ] && [ "$(stat -c '%s %y' "$1" "$1-wal" 2>/dev/null)" = "$dc_k" ]
}

wr_live() { [ -f $WR_SNAP ] && grep -qF $WR_FLAG $WR_SNAP; }
wr_entry() { printf "\\052\\$(printf '%03o' $(( ${#WR_FLAG} + 4 )))\\012\\$(printf '%03o' ${#WR_FLAG})%s\\030\\001" $WR_FLAG; }
wr_key() { echo "${gms:-0} $WR_FLAG"; }

wr_snap_ok() {
  ws_w=$R/gmsq
  [ -f $WR_SNAP ] || return 1
  rm -rf $ws_w
  mkdir -p $ws_w
  cp $WR_SNAP $ws_w/s.pb && pb_drop_flag $ws_w/s.pb $WR_FLAG && wr_entry >> $ws_w/s.pb && cmp -s $ws_w/s.pb $WR_SNAP
  ws_r=$?
  rm -rf $ws_w
  return $ws_r
}

wr_settled() {
  ws_w=$R/gmsq
  [ -f $WR_MARK ] && [ "$(cat $WR_MARK)" = "$(wr_key)" ] && wr_snap_ok || return 1
  rm -rf $ws_w
  mkdir -p $ws_w
  db_copy $DB $ws_w || { rm -rf $ws_w; return 1; }
  ws_id=$($SQ $ws_w/p.db "select config_package_id from config_packages where name='$WR_CFG'" 2>/dev/null)
  [ -n "$ws_id" ] || { rm -rf $ws_w; return 1; }
  ws_o=$($SQ $ws_w/p.db "PRAGMA integrity_check;
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$ws_id AND o.config_package_id=$ws_id AND o.name='$WR_FLAG';
    SELECT 'changed', total_changes();
    SELECT 'row', count(*), sum(value = 1 AND type = 2) FROM flag_overrides
      WHERE config_package_id=$ws_id AND account_id=0 AND name='$WR_FLAG';" 2>/dev/null | tr '\n' ' ')
  rm -rf $ws_w
  [ "$ws_o" = "ok changed|0 row|1|1 " ]
}

wr_set() {
  G=/data/data/com.google.android.gms
  DB=$G/databases/phenotype.db
  W=$R/gmsw
  [ -x $SQ ] || { log "wearretry: files/sqlite3 missing"; return 1; }
  if [ ! -f $DB ]; then
    if [ "${S25T_BOOT:-0}" = 1 ]; then log "wearretry: Play services storage locked until first unlock; previous flag stays"
    else log "wearretry: Play services database not found; not changed"; fi
    return 1
  fi
  if [ $1 = on ] && wr_settled; then
    [ "${S25T_BOOT:-0}" = 1 ] || GMS_RESTART=1
    return 0
  fi
  rm -f $WR_MARK
  rm -rf $W
  mkdir -p $W
  am force-stop com.google.android.gms
  GMS_RESTART=1
  cp $DB $W/p.db
  [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
  id=$($SQ $W/p.db "select config_package_id from config_packages where name='$WR_CFG'")
  [ -n "$id" ] || { log "wearretry: Play services has no Wear OS config yet (no watch paired); not changed"; rm -rf $W; return 1; }
  sql="PRAGMA integrity_check;
    DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE config_package_id=$id AND account_id=0 AND name='$WR_FLAG');
    DELETE FROM flag_overrides WHERE config_package_id=$id AND account_id=0 AND name='$WR_FLAG';"
  [ $1 = on ] && sql="$sql INSERT INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($id, 0, '$WR_FLAG', 1, 2, 0);
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$id AND o.config_package_id=$id AND o.name='$WR_FLAG';"
  ok=$($SQ $W/p.db "$sql PRAGMA wal_checkpoint(TRUNCATE);" | head -1)
  [ "$ok" = ok ] || { log "wearretry: Play services database check failed ($ok); not changed"; rm -rf $W; return 1; }
  am force-stop com.google.android.gms
  cat $W/p.db > $DB && rm -f $DB-wal $DB-shm
  sync
  if [ -f $WR_SNAP ]; then
    cp $WR_SNAP $W/s.pb && pb_drop_flag $W/s.pb $WR_FLAG &&
      { [ $1 = off ] || wr_entry >> $W/s.pb; } &&
      cat $W/s.pb > $WR_SNAP
  fi
  rm -rf $W
  [ $1 = on ] && wr_live && wr_key > $WR_MARK
  return 0
}

wr_step() {
  if has wearretry; then
    wr_set on && log "wearretry: on; Play services honours OFF retry strategy while watch is away"
  elif wr_live; then
    wr_set off && log "wearretry: not picked; Play services watch retry setting restored"
  fi
}

nsec_on() { dumpsys window windows 2>/dev/null | grep -q 'mDisableSecureWindows=true'; }
nsec_known() { dumpsys window windows 2>/dev/null | grep -q 'mDisableSecureWindows='; }

nsec_set() {
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || { log "nosecure: KernelSU resetprop not found; skipped"; return 1; }
  nsec_dbg=$(getprop ro.debuggable)
  [ -n "$nsec_dbg" ] || nsec_dbg=0
  $RP ro.debuggable 1 || { log "nosecure: couldn't set ro.debuggable; skipped"; return 1; }
  settings put secure disable_secure_windows $((1 - $1))
  settings put secure disable_secure_windows $1
  n=15
  while [ $n -gt 0 ]; do
    if [ $1 = 1 ]; then nsec_on && break; else nsec_on || break; fi
    sleep 0.2
    n=$((n - 1))
  done
  $RP ro.debuggable $nsec_dbg
  settings delete secure disable_secure_windows >/dev/null 2>&1
  [ $n -gt 0 ]
}

nosecure_apply() {
  nsec_on && { log "nosecure: on (apps can't block screenshots)"; return 0; }
  if nsec_set 1; then log "nosecure: on; screenshots, screen recording and Circle to Search work in FLAG_SECURE apps"
  else log "nosecure: window manager didn't take the switch"; return 1; fi
}

roccet_cc() { cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null; }
roccet_qdisc() { cat /proc/sys/net/core/default_qdisc 2>/dev/null; }
roccet_on() { [ "$(roccet_cc)" = roccet ] && [ -e $ROCCET_PIN ]; }

roccet_reapply_qdisc() {
  [ -x /system/bin/tc ] || return 0
  for rc_if in /sys/class/net/rmnet_ipa* /sys/class/net/rmnet_data* /sys/class/net/wlan*; do
    [ -e "$rc_if" ] || continue
    rc_dev=${rc_if##*/}
    rc_cur=$(/system/bin/tc qdisc show dev "$rc_dev" 2>/dev/null | head -n 1)
    case "$rc_cur" in
      "qdisc mq "*) /system/bin/tc qdisc replace dev "$rc_dev" root mq 2>/dev/null || true ;;
      "qdisc pfifo_fast "*|"qdisc fq "*) /system/bin/tc qdisc replace dev "$rc_dev" root "$1" 2>/dev/null || true ;;
    esac
  done
}

roccet_apply() {
  roccet_on && { roccet_reapply_qdisc fq; log "roccet: on (tcp_congestion_control=roccet, default_qdisc=$(roccet_qdisc))"; return 0; }
  [ -x $ROCCETCTL ] || { log "roccet: files/roccetctl is missing; skipped"; return 1; }
  mkdir -p $V/undo
  if [ ! -f $ROCCET_UNDO ]; then
    rc_cc=$(roccet_cc)
    rc_qd=$(roccet_qdisc)
    [ "$rc_cc" = roccet ] && rc_cc=cubic
    printf '%s %s\n' "${rc_cc:-cubic}" "${rc_qd:-pfifo_fast}" > $ROCCET_UNDO
  fi
  if ! $ROCCETCTL load >> $L 2>&1; then
    log "roccet: failed to load eBPF struct_ops"
    return 1
  fi
  echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null || true
  roccet_reapply_qdisc fq
  if ! echo roccet > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null; then
    log "roccet: failed to activate tcp_congestion_control=roccet"
    return 1
  fi
  roccet_on || { log "roccet: activated, but live is $(roccet_cc)"; return 1; }
  log "roccet: on (tcp_congestion_control=roccet, default_qdisc=$(roccet_qdisc))"
}

roccet_off() {
  [ -f $ROCCET_UNDO ] || [ -e $ROCCET_PIN ] || [ "$(roccet_cc)" = roccet ] || return 1
  rc_cc=cubic
  rc_qd=pfifo_fast
  if [ -f $ROCCET_UNDO ]; then
    read -r rc_cc rc_qd < $ROCCET_UNDO 2>/dev/null || true
    rm -f $ROCCET_UNDO
    [ -n "$rc_cc" ] && [ "$rc_cc" != roccet ] || rc_cc=cubic
    [ -n "$rc_qd" ] || rc_qd=pfifo_fast
  fi
  echo "$rc_cc" > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || echo cubic > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || true
  echo "$rc_qd" > /proc/sys/net/core/default_qdisc 2>/dev/null || true
  roccet_reapply_qdisc "$rc_qd"
  if [ -x $ROCCETCTL ]; then $ROCCETCTL unload >/dev/null 2>&1 || rm -f $ROCCET_PIN
  else rm -f $ROCCET_PIN; fi
  return 0
}

lmk_eff() {
  v=$(getprop $LMK_DC)
  case "$v" in ''|*[!0-9]*) v=$(getprop $LMK_RO) ;; esac
  case "$v" in ''|*[!0-9]*) v=1 ;; esac
  echo $v
}
lmk_swap() { cat /proc/sys/vm/swappiness 2>/dev/null; }
lmk_on() { [ "$(lmk_eff)" = $LMK_VAL ] && [ "$(lmk_swap)" = $LMK_SWAP ]; }

lmkfix_apply() {
  lmk_on && { log "lmkfix: on (lmkd counts zram at ${LMK_VAL}x, swappiness $LMK_SWAP)"; return 0; }
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || { log "lmkfix: KernelSU resetprop not found; skipped"; return 1; }
  mkdir -p $V/undo
  [ -f $LMK_UNDO ] || { v=$(getprop $LMK_RO); echo "$v" > $LMK_UNDO; }
  [ -f $LMK_SWAP_UNDO ] || { sv=$(lmk_swap); echo "${sv:-100}" > $LMK_SWAP_UNDO; }
  $RP $LMK_RO $LMK_VAL
  setprop lmkd.reinit 1
  setprop $LMK_SWAP_PROP $LMK_SWAP
  [ "$(lmk_swap)" = $LMK_SWAP ] || echo $LMK_SWAP > /proc/sys/vm/swappiness 2>/dev/null
  lmk_on || { log "lmkfix: set $LMK_RO=$LMK_VAL and swappiness=$LMK_SWAP, but live is $(lmk_eff)x / $(lmk_swap) ($LMK_DC=$(getprop $LMK_DC))"; return 1; }
  log "lmkfix: on; lmkd counts zram at ${LMK_VAL}x, swappiness $LMK_SWAP"
}

lmk_off() {
  [ -f $LMK_UNDO ] || [ -f $LMK_SWAP_UNDO ] || return 1
  if [ -f $LMK_UNDO ]; then
    v=$(cat $LMK_UNDO 2>/dev/null)
    rm -f $LMK_UNDO
    RP=/data/adb/ksu/bin/resetprop
    case "$v" in ''|*[!0-9]*) $RP -d $LMK_RO >/dev/null 2>&1 ;; *) $RP $LMK_RO "$v" ;; esac
    setprop lmkd.reinit 1
  fi
  if [ -f $LMK_SWAP_UNDO ]; then
    sv=$(cat $LMK_SWAP_UNDO 2>/dev/null)
    rm -f $LMK_SWAP_UNDO
    case "$sv" in ''|*[!0-9]*) sv=100 ;; esac
    setprop $LMK_SWAP_PROP "$sv"
    [ "$(lmk_swap)" = "$sv" ] || echo "$sv" > /proc/sys/vm/swappiness 2>/dev/null
  fi
  return 0
}

ns_on() { [ "$(settings get system $NS_KEY 2>/dev/null)" = 1 ]; }

netspeed_apply() {
  ns_on && { log "netspeed: on"; return 0; }
  mkdir -p $V/undo
  [ -f $NS_UNDO ] || { v=$(settings get system $NS_KEY 2>/dev/null); echo "$v" > $NS_UNDO; }
  settings put system $NS_KEY 1 >/dev/null 2>&1
  ns_on || { log "netspeed: couldn't set $NS_KEY"; return 1; }
  log "netspeed: on; status bar shows network speed"
}

ns_off() {
  [ -f $NS_UNDO ] || return 1
  v=$(cat $NS_UNDO 2>/dev/null)
  rm -f $NS_UNDO
  case "$v" in ''|null|*[!0-9]*) settings delete system $NS_KEY >/dev/null 2>&1 ;; *) settings put system $NS_KEY "$v" >/dev/null 2>&1 ;; esac
  return 0
}

volmon_on() { [ -f $VM_UNDO ] && [ "$(settings get global $VM_KEY 2>/dev/null)" = 0 ]; }

volmon_apply() {
  mkdir -p $V/undo
  [ -f $VM_UNDO ] || { v=$(settings get global $VM_KEY 2>/dev/null); echo "$v" > $VM_UNDO; }
  if [ "$(settings get global $VM_KEY 2>/dev/null)" = 0 ]; then
    log "volmonfix: on ($VM_KEY=0)"
    return 0
  fi
  settings put global $VM_KEY 0 >/dev/null 2>&1
  [ "$(settings get global $VM_KEY 2>/dev/null)" = 0 ] || { log "volmonfix: couldn't set $VM_KEY=0"; return 1; }
  log "volmonfix: on; volume_monitor disabled to prevent audioserver fd leak"
}

volmon_off() {
  [ -f $VM_UNDO ] || return 1
  v=$(cat $VM_UNDO 2>/dev/null)
  rm -f $VM_UNDO
  case "$v" in ''|null|*[!0-9]*) settings delete global $VM_KEY >/dev/null 2>&1 ;; *) settings put global $VM_KEY "$v" >/dev/null 2>&1 ;; esac
  return 0
}

hks_ours() { grep -F " $KSUJAR " /proc/self/mountinfo 2>/dev/null | grep -q " - tmpfs s25tweaks_svc "; }

hks_oat_key() {
  echo "v$HKS_OAT_V $(getprop ro.build.fingerprint)"
  echo "jar $(md5 "$ho_jar") stock $(md5 $KSUJAR) prof $(md5 $KSUJAR.prof) odex $(md5 $KSUOAT/services.odex)"
  echo "clc $ho_clc"
  echo "bcp $ho_bcp"
  echo "art $(grep -o '<apex-info [^>]*>' /apex/apex-info-list.xml 2>/dev/null | grep 'moduleName="com.android.art"' | grep 'isActive="true"' |
    grep -oE 'versionCode="[0-9]*"|lastUpdateMillis="[0-9]*"' | tr '\n' ' ')"
  stat -c 'boot %n %s %Y' /data/misc/apexdata/com.android.art/dalvik-cache/arm64/boot* 2>/dev/null
}

hks_oat() {
  A=/apex/com.android.art/bin
  [ -x $A/dex2oat64 ] && [ -x $A/profman ] && [ -f $KSUOAT/services.odex ] && [ -f $KSUJAR.prof ] || {
    log "hideksu: warning: ART compiler or stock odex unavailable; framework runs patched jar uncompiled"
    return 1
  }
  ho_clc=$(grep -a -o -m 1 'PCL\[[^]]*\]' $KSUOAT/services.odex | head -n 1 | sed 's/\*[0-9]*//g')
  ho_bcp=${BOOTCLASSPATH:-$(tr '\0' '\n' < /proc/$(pidof zygote64 | cut -d' ' -f1)/environ 2>/dev/null | sed -n 's/^BOOTCLASSPATH=//p')}
  [ -n "$ho_clc" ] && [ -n "$ho_bcp" ] || {
    log "hideksu: warning: couldn't read stock odex classpath; framework runs patched jar uncompiled"
    return 1
  }
  ho_key=$(hks_oat_key)
  if [ -s $HKS_OAT_KEEP/services.odex ] && [ -s $HKS_OAT_KEEP/services.vdex ] && [ "$(cat $HKS_OAT_KEEP/key 2>/dev/null)" = "$ho_key" ] &&
     cp $HKS_OAT_KEEP/services.odex $HKS_OAT_KEEP/services.vdex $T/ &&
     chmod 644 $T/services.odex $T/services.vdex && chcon u:object_r:system_file:s0 $T/services.odex $T/services.vdex; then
    log "hideksu: compiled code for patched services.jar reused"
    return 0
  fi
  rm -f $T/services.odex $T/services.vdex
  log "hideksu: compiling patched services.jar for ART (once per firmware/ART/patch update)"
  $A/profman --profile-file=$KSUJAR.prof --apk=$KSUJAR --dex-location=$KSUJAR --dump-classes-and-methods > $T/prof.txt 2>/dev/null &&
  $A/profman --create-profile-from=$T/prof.txt --apk=$T/services.jar --dex-location=$KSUJAR --reference-profile-file=$T/services.prof 2>/dev/null &&
  nice -n 19 $A/dex2oat64 --dex-file=$T/services.jar --dex-location=$KSUJAR --oat-file=$T/services.odex --output-vdex=$T/services.vdex \
    --instruction-set=arm64 --compiler-filter=speed-profile --profile-file=$T/services.prof --compilation-reason=prebuilt \
    --boot-image=/apex/com.android.art/javalib/boot.art:/system/framework/boot-framework.art --class-loader-context="$ho_clc" \
    --runtime-arg -Xbootclasspath:$ho_bcp --runtime-arg -Xbootclasspath-locations:$ho_bcp \
    --cpu-set=0,1,2 -j3 --runtime-arg -Xms64m --runtime-arg -Xmx1024m > /dev/null 2>&1 &&
  [ -s $T/services.odex ] && [ -s $T/services.vdex ] &&
  chmod 644 $T/services.odex $T/services.vdex && chcon u:object_r:system_file:s0 $T/services.odex $T/services.vdex
  ho_rc=$?
  rm -f $T/prof.txt $T/services.prof
  if [ $ho_rc = 0 ]; then
    log "hideksu: compiled code made for patched services.jar"
    rm -rf $HKS_OAT_KEEP.new
    mkdir -p $HKS_OAT_KEEP.new &&
      cp $T/services.odex $T/services.vdex $HKS_OAT_KEEP.new/ && echo "$ho_key" > $HKS_OAT_KEEP.new/key &&
      rm -rf $HKS_OAT_KEEP && mv $HKS_OAT_KEEP.new $HKS_OAT_KEEP || rm -rf $HKS_OAT_KEEP.new
  else
    log "hideksu: warning: compiling patched services.jar failed; running uncompiled"
  fi
  return $ho_rc
}

hks_oat_check() {
  [ -f /dev/s25tweaks_svc/services.odex ] && bound $KSUOAT/services.odex || return 0
  hc_i=$(stat -c %i /dev/s25tweaks_svc/services.odex 2>/dev/null)
  hc_p=$(pidof system_server)
  [ -n "$hc_i" ] && [ -n "$hc_p" ] || return 0
  awk -v i="$hc_i" '$5 == i && $6 ~ /services\.odex$/ { f = 1 } END { exit !f }' /proc/$hc_p/maps 2>/dev/null && return 0
  rm -rf $HKS_OAT_KEEP
  log "hideksu: warning: framework didn't map cached odex; cache dropped for next apply"
}

hideksu_apply() {
  hideksu_on && { log "hideksu: patched services.jar already loaded"; return 1; }
  T=/dev/s25tweaks_svc
  mkdir -p $T
  mounted $T tmpfs || mount -t tmpfs -o mode=755 s25tweaks_svc $T
  bound $KSUJAR && { owe "hideksu: services.jar"; umount $KSUJAR 2>/dev/null; }
  for f in $KSUOAT/services.odex $KSUOAT/services.vdex; do bound $f && umount $f 2>/dev/null; done
  set -- $(hks_row)
  [ -n "$1" ] && [ "$(md5 $KSUJAR)" = "$1" ] || { log "hideksu: this phone's services.jar isn't matched in manifest; skipped"; return 1; }
  pf=$MFD/hideksu/$3
  [ -f "$pf" ] || { log "hideksu: bundled patch $pf missing; skipped"; return 1; }
  [ -x $ZSTD ] || { log "hideksu: files/zstd missing; skipped"; return 1; }
  mkdir -p $PL/hideksu
  ho_jar=$PL/hideksu/services.jar
  if [ "$(md5 "$ho_jar")" != "$2" ]; then
    $ZSTD -q -f -d --long=28 --patch-from="$KSUJAR" "$pf" -o "$ho_jar.new" || {
      rm -f "$ho_jar.new"
      log "hideksu: zstd patch apply failed; skipped"
      return 1
    }
    [ "$(md5 "$ho_jar.new")" = "$2" ] || {
      rm -f "$ho_jar.new"
      log "hideksu: rebuilt services.jar MD5 mismatch; skipped"
      return 1
    }
    mv "$ho_jar.new" "$ho_jar"
  fi
  cp "$ho_jar" $T/services.jar && chmod 644 $T/services.jar && chcon u:object_r:system_file:s0 $T $T/services.jar || fail "hideksu stage"
  hks_oat || rm -f $T/services.odex $T/services.vdex
  owe "hideksu: services.jar"
  mount -o bind $T/services.jar $KSUJAR || fail "bind services.jar"
  if [ -f $T/services.odex ]; then
    mount -o bind $T/services.odex $KSUOAT/services.odex && mount -o bind $T/services.vdex $KSUOAT/services.vdex || {
      bound $KSUOAT/services.odex && umount $KSUOAT/services.odex
      log "hideksu: warning: couldn't bind compiled odex; running uncompiled"
    }
  fi
  pidof system_server > $T/ss_at_bind
  HKS_BOUND=1
  log "hideksu: patched services.jar bound; KernelSU manager hidden after framework restart"
}

hideksu_on() {
  bound $KSUJAR && [ -f /dev/s25tweaks_svc/ss_at_bind ] || return 1
  ss=$(pidof system_server) && [ "$ss" != "$(cat /dev/s25tweaks_svc/ss_at_bind)" ]
}

seed_hideapps() {
  [ -f $HIDEAPPS ] && return
  printf '%s\n' "# Optional hidemnt overrides: <pkg> force-hides system app, -<pkg> force-keeps user app" > $HIDEAPPS
  chmod 644 $HIDEAPPS
}

hidemnt_count() { grep -cvE '^[[:space:]]*(#|$)' $HIDEAPPS 2>/dev/null || echo 0; }
hidemnt_running() { ps -A -o ARGS 2>/dev/null | grep -q "[h]idemnt daemon"; }

hidemnt_stop() {
  for p in $(ps -A -o PID,ARGS 2>/dev/null | grep "[h]idemnt daemon" | awk '{print $1}'); do kill "$p" 2>/dev/null; done
  rm -f $V/hidemnt.pid
}

hidemnt_list() {
  pm list packages -s -u 2>/dev/null | sed -n 's/^package://p' > $HIDESYS.tmp && mv $HIDESYS.tmp $HIDESYS
  HM_LISTED=1
}

hidemnt_start() {
  [ -x $HIDEMNT ] || { chmod 755 $HIDEMNT 2>/dev/null; [ -x $HIDEMNT ] || { log "hideksu: files/hidemnt missing; mount-hiding skipped"; return 1; }; }
  seed_hideapps
  hidemnt_stop
  [ "${HM_LISTED:-0}" = 1 ] || hidemnt_list
  ns=$(grep -c . $HIDESYS 2>/dev/null)
  ns=${ns:-0}
  setsid $HIDEMNT daemon $HIDEAPPS $HIDESYS </dev/null >/dev/null 2>&1 &
  echo $! > $V/hidemnt.pid
  n=$(hidemnt_count)
  [ "$n" -gt 0 ] 2>/dev/null && ov=" ($n override(s) in ${HIDEAPPS##*/})" || ov=""
  if [ "$ns" -lt 32 ] 2>/dev/null; then
    log "hideksu: warning: only $ns system apps listed; hiding mounts only for ${HIDEAPPS##*/}"
  else
    log "hideksu: hiding module mounts from user-installed apps ($ns system apps keep them)$ov"
  fi
}

aod_apk() { pm path $AOD_PKG 2>/dev/null | sed -n 's/^package://p' | head -n 1; }
cw_patched() { [ -n "$2" ] && bound "$2" && [ "$(md5 "$2")" = "$(cw_rowof $1 "$2" | cut -d' ' -f3)" ]; }
cw_on() { cw_patched systemui $SYSUI; }
cw_ours() { grep " $1 " /proc/1/mountinfo 2>/dev/null | grep -q "/payload/chargewatts/"; }
cw_aod_data() { a=$(aod_apk); case "$a" in /data/*) cw_ours "$a" && echo "$a" ;; esac; }
cw_aod_on() { a=$(aod_apk); cw_patched aod "$a"; }
sysui_restart() { p=$(pidof com.android.systemui) && kill $p; }

sysui_stable() {
  ss_n=0; ss_p=""; ss_c=0; ss_x=0
  while [ $ss_n -lt 60 ]; do
    ss_q=$(pidof com.android.systemui | cut -d' ' -f1)
    if [ -n "$ss_q" ]; then
      ss_s=$(sed 's/.*) //' /proc/$ss_q/stat 2>/dev/null | cut -d' ' -f20)
      ss_s=${ss_s%??}
      case "$ss_s" in ''|*[!0-9]*) ;; *) [ $ss_s -ge $1 ] && [ $(($(cut -d. -f1 /proc/uptime) - ss_s)) -ge 10 ] && return 0 ;; esac
      if [ "$ss_q" = "$ss_p" ]; then ss_c=$((ss_c + 1)); [ $ss_c -ge 10 ] && return 0; else ss_c=0; fi
    else
      ss_c=0
    fi
    [ -n "$ss_p" ] && [ "$ss_q" != "$ss_p" ] && { ss_x=$((ss_x + 1)); [ $ss_x -ge 3 ] && return 1; }
    ss_p=$ss_q
    [ $ss_n = 0 ] && log "chargewatts: checking that SystemUI stays up (~10 s)"
    sleep 1
    ss_n=$((ss_n + 1))
  done
  return 1
}

cw_bad() { [ "${S25T_BOOT:-0}" = 1 ] && [ -s $CW_BAD ] && [ "$(cut -d' ' -f1 $CW_BAD)" = "$(cw_row | cut -d' ' -f3)" ]; }
cw_mark() { set -- $(cw_row); [ -n "$3" ] && echo "$3 ?" > $CW_BAD && sync; }

cw_rollback() {
  set -- $(cw_row)
  [ -n "$3" ] && echo "$3" > $CW_BAD
  if cw_off; then sysui_restart; cr_w="stock SystemUI restored"
  else cr_w="couldn't unmount; reboot to restore stock SystemUI"; fi
  log "chargewatts: skipped: SystemUI didn't stay up with patched copy, $cr_w. Apply again to retry."
}

cw_settle() {
  [ "${cw_check:-0}" = 1 ] || return 0
  cw_check=0
  if sysui_stable $cw_t0; then rm -f $CW_BAD; touch /dev/s25tweaks_cw; else cw_rollback; fi
}

cw_bind() {
  k=$1; t=$2
  set -- $(cw_rowof $k "$t")
  [ -n "$4" ] || { log "chargewatts: no patch built for $t; left stock"; return 1; }
  [ $k = systemui ] && n=SystemUI || n=AOD-$3
  pf=$MFD/chargewatts/$4
  cw_patched $k "$t" && return 2
  bound "$t" && umount -l "$t"
  mkdir -p $PL/chargewatts
  P=$PL/chargewatts/$n.apk
  if [ "$(md5 $P)" != "$3" ]; then
    [ -f "$pf" ] || { log "chargewatts: bundled patch $pf missing"; return 1; }
    [ -x $ZSTD ] || { log "chargewatts: files/zstd missing"; return 1; }
    $ZSTD -q -f -d --long=28 --patch-from="$t" "$pf" -o "$P.new" || {
      rm -f "$P.new"
      log "chargewatts: zstd patch apply failed for $n"
      return 1
    }
    [ "$(md5 $P.new)" = "$3" ] || { rm -f $P.new; log "chargewatts: rebuilt $n MD5 mismatch"; return 1; }
    mv $P.new $P
  fi
  set_meta $P 644 "$(ls -Z "$t" | cut -d' ' -f1)"
  cb_t=$(stat -c %y "$t" 2>/dev/null)
  [ -n "$cb_t" ] && [ "$(stat -c %y $P 2>/dev/null)" = "$cb_t" ] || touch -r "$t" $P
  mount -o bind $P "$t" || { log "chargewatts: couldn't bind patched $n"; return 1; }
  [ -x $HIDEMNT ] || chmod 755 $HIDEMNT 2>/dev/null
  $HIDEMNT rdonly "$t" 2>/dev/null || log "chargewatts: warning: couldn't make $n bind read-only"
  return 0
}

dtu32() { for h in $(od -An -tx1 -v "$1" 2>/dev/null | tr -d ' \n' | sed 's/\(........\)/\1 /g'); do echo $((0x$h)); done | tr '\n' ' '; }

cw_steps() {
  T=/proc/device-tree/samsung_mobile_device/battery
  F=${CW_STEPS%/*}
  [ -d $F ] && [ -f $T/battery,dc_step_chg_val_iout ] || return 0
  n=$(dtu32 $T/battery,dc_step_chg_step | cut -d' ' -f1)
  soc=$(dtu32 $T/battery,dc_step_chg_cond_soc | cut -d' ' -f1-$n)
  iout=$(dtu32 $T/battery,dc_step_chg_val_iout | cut -d' ' -f1-$n)
  [ -n "$n" ] && [ -n "$soc" ] && [ -n "$iout" ] || return 0
  printf '%s\n%s\n' "$soc" "$iout" > $CW_STEPS.new && chown $(stat -c %u:%g $F) $CW_STEPS.new && chmod 644 $CW_STEPS.new &&
    chcon "$(ls -Zd $F | cut -d' ' -f1)" $CW_STEPS.new && mv $CW_STEPS.new $CW_STEPS || rm -f $CW_STEPS.new
}

cw_apply() {
  cw_ours $SYSUI && [ -z "$(cw_row)" ] && umount -l $SYSUI
  [ -n "$(cw_row)" ] || { log "chargewatts: this phone's SystemUI (md5 $(md5 $SYSUI)) isn't in manifest; skipped"; return 1; }
  cw_steps
  ch=0
  cw_bind systemui $SYSUI
  r=$?
  [ $r = 1 ] && return 1
  [ $r = 0 ] && ch=1
  aod=0
  a=$(aod_apk)
  [ -n "$a" ] && cw_ours "$a" && [ -z "$(cw_rowof aod "$a")" ] && umount -l "$a"
  if [ -z "$a" ]; then
    log "chargewatts: no Always On Display app; lock screen only"
  elif [ -z "$(cw_rowof aod "$a")" ]; then
    log "chargewatts: AOD (md5 $(md5 "$a"), $(dumpsys package $AOD_PKG | sed -n 's/^ *versionName=//p' | head -n 1)) not in manifest ($(cw_builds aod)); lock screen only"
  else
    [ "$a" != "$AOD_SYS" ] && bound $AOD_SYS && umount -l $AOD_SYS
    cw_bind aod "$a"
    r=$?
    [ $r = 0 ] && ch=1
    [ $r != 1 ] && aod=1
  fi
  if [ $ch = 0 ] && [ -f /dev/s25tweaks_cw ]; then
    log "chargewatts: already on"
    return 1
  fi
  cmd package compile -m speed-profile com.android.systemui >/dev/null 2>&1 ||
    log "chargewatts: warning: precompiling SystemUI failed"
  [ $aod = 1 ] && cmd package compile -m speed-profile $AOD_PKG >/dev/null 2>&1
  log "chargewatts: $([ $aod = 1 ] && echo "lock screen, AOD and charging notification show" || echo "lock screen and charging notification show") live charging watts"
  return 0
}

cw_off() {
  a=$(aod_apk)
  aodp=0
  [ -n "$a" ] && cw_patched aod "$a" && aodp=1
  for t in $SYSUI $AOD_SYS "$a"; do [ -n "$t" ] && bound "$t" && umount -l "$t"; done
  bound $SYSUI && return 1
  rm -f /dev/s25tweaks_cw $CW_STEPS
  cmd package compile -m speed-profile com.android.systemui >/dev/null 2>&1
  [ $aodp = 1 ] && cmd package compile -m speed-profile $AOD_PKG >/dev/null 2>&1
  return 0
}

cw_job() {
  cw_restart=0
  if has chargewatts; then
    if cw_bad; then
      cb_w="SystemUI didn't stay up with patched copy last time"
      grep -qF ' ?' $CW_BAD && cb_w="last apply ended before SystemUI stability check finished"
      log "chargewatts: skipped: $cb_w; apply from WebUI to retry"
    else
      cw_apply && { cw_restart=1; cw_mark; }
    fi
  else
    cw_off && { log "chargewatts: not picked; stock SystemUI restored"; cw_restart=1; }
  fi
  echo $cw_restart > $R/cw.restart
}

bt_apk() {
  bta=$(pm path $BT_PKG 2>/dev/null | sed -n 's/^package://p' | head -n 1)
  if [ -n "$bta" ] && [ -f "$bta" ]; then echo "$bta"; return 0; fi
  for bta in /apex/com.android.bt/app/Bluetooth*/Bluetooth.apk; do
    [ -f "$bta" ] && { echo "$bta"; return 0; }
  done
  return 1
}

bt_ver_apk() {
  [ -n "$1" ] || return 1
  bt_rel=${1#/apex/com.android.bt/}
  [ "$bt_rel" != "$1" ] || return 1
  for bt_v in /apex/com.android.bt@*/"$bt_rel"; do
    [ -f "$bt_v" ] && { echo "$bt_v"; return 0; }
  done
  return 1
}

bt_row() {
  btr_a=$(bt_apk)
  [ -n "$btr_a" ] && [ -f $MF ] || return 1
  btr_m=$(md5 "$btr_a")
  awk -v m="$btr_m" '$1 == "btoffload" && ($2 == m || $3 == m) { print $2, $3, $4, $5; exit }' $MF
}

bt_builds() { [ -f $MF ] && awk '$1 == "btoffload" { print $5 }' $MF | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g'; }
bt_prop_on() { case "$(getprop $BT_PROP)" in *ldac*) return 0 ;; *) return 1 ;; esac; }
bt_zbound() { bt_zp=$(pidof zygote64 | cut -d' ' -f1); [ -n "$bt_zp" ] && grep -q " $1 " /proc/$bt_zp/mountinfo 2>/dev/null; }
bt_patched() {
  btp_a=$(bt_apk)
  [ -n "$btp_a" ] && bound "$btp_a" && bt_zbound "$btp_a" || return 1
  set -- $(bt_row)
  [ -n "$2" ] && [ "$(md5 "$btp_a")" = "$2" ]
}
bt_proc_using() {
  btu_p=$(pidof $BT_PKG | cut -d' ' -f1)
  [ -z "$btu_p" ] && return 0
  btu_i=$(stat -c %i $BT_TMP/Bluetooth.apk 2>/dev/null)
  [ -n "$btu_i" ] && awk -v i="$btu_i" '$5 == i && $6 ~ /Bluetooth\.apk$/ { f = 1 } END { exit !f }' /proc/$btu_p/maps 2>/dev/null
}
bt_on() { bt_prop_on && bt_patched && bt_proc_using; }
bt_bad() { [ "${S25T_BOOT:-0}" = 1 ] && [ -s $BT_BAD ] && [ "$(cut -d' ' -f1 $BT_BAD)" = "$(bt_row | cut -d' ' -f2)" ]; }

bt_umount_ns() {
  bt_zp=$(pidof zygote64 | cut -d' ' -f1)
  for bt_t in "$1" "$2"; do
    [ -n "$bt_t" ] || continue
    [ -n "$bt_zp" ] && grep -q " $bt_t " /proc/$bt_zp/mountinfo 2>/dev/null &&
      nsenter -t "$bt_zp" -m -- umount -l "$bt_t" 2>/dev/null || true
    bound "$bt_t" && umount -l "$bt_t" 2>/dev/null || true
  done
}

bt_mount_ns() {
  bt_zp=$(pidof zygote64 | cut -d' ' -f1)
  [ -n "$bt_zp" ] || return 1
  for bt_t in "$2" "$3"; do
    [ -n "$bt_t" ] || continue
    mount -o bind "$1" "$bt_t" || return 1
    [ -x $HIDEMNT ] && $HIDEMNT rdonly "$bt_t" 2>/dev/null || mount -o remount,ro,bind "$bt_t" 2>/dev/null || true
    nsenter -t "$bt_zp" -m -- mount -o bind "$1" "$bt_t" || return 1
    nsenter -t "$bt_zp" -m -- mount -o remount,ro,bind "$bt_t" 2>/dev/null || true
  done
  return 0
}

bt_stable() {
  bts_n=0; bts_p=""; bts_c=0; bts_x=0
  while [ $bts_n -lt 15 ]; do
    bts_q=$(pidof $BT_PKG | cut -d' ' -f1)
    if [ -n "$bts_q" ]; then
      if [ "$bts_q" = "$bts_p" ]; then bts_c=$((bts_c + 1)); [ $bts_c -ge 3 ] && return 0
      else bts_c=0; [ -n "$bts_p" ] && { bts_x=$((bts_x + 1)); [ $bts_x -ge 3 ] && return 1; }; fi
      bts_p=$bts_q
    else
      bts_c=0
    fi
    sleep 1
    bts_n=$((bts_n + 1))
  done
  return 1
}

bt_restart() {
  btr_en=$(settings get global bluetooth_on 2>/dev/null)
  case "$btr_en" in
    1|2)
      svc bluetooth disable >/dev/null 2>&1
      btr_n=20
      while [ $btr_n -gt 0 ] && [ -n "$(pidof $BT_PKG)" ]; do btr_n=$((btr_n - 1)); sleep 0.2; done
      btr_p=$(pidof $BT_PKG)
      [ -n "$btr_p" ] && { kill $btr_p 2>/dev/null; sleep 0.5; }
      svc bluetooth enable >/dev/null 2>&1
      return 0 ;;
    *)
      btr_p=$(pidof $BT_PKG)
      [ -n "$btr_p" ] && kill $btr_p 2>/dev/null
      return 2 ;;
  esac
}

btoffload_off() {
  bto_a=$(bt_apk)
  bto_va=$(bt_ver_apk "$bto_a")
  bto_was=0
  if bt_prop_on || { [ -n "$bto_a" ] && { bound "$bto_a" || bt_zbound "$bto_a"; }; } || [ -f $BT_TMP/Bluetooth.apk ]; then
    bto_was=1
  fi
  [ $bto_was = 1 ] || return 1
  RP=/data/adb/ksu/bin/resetprop
  if bt_prop_on && [ -x $RP ]; then
    $RP -n $BT_PROP $BT_CAP_STOCK 2>/dev/null || true
  fi
  bt_umount_ns "$bto_a" "$bto_va"
  rm -f $BT_TMP/Bluetooth.apk
  mounted $BT_TMP tmpfs && umount -l $BT_TMP 2>/dev/null || true
  bt_restart >/dev/null 2>&1 || true
  bt_restarted=1
  return 0
}

lea_props_off() {
  for lp_p in $LEA_PROPS; do
    [ "$(getprop "$lp_p")" = false ] || return 1
  done
  return 0
}

lea_live_off() {
  ! dumpsys bluetooth_manager 2>/dev/null | grep -q '^Profile: LeAudioService'
}

lea_on() {
  lea_props_off && lea_live_off
}

noleaudio_apply() {
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || { log "noleaudio: KernelSU resetprop not found; skipped"; return 1; }
  mkdir -p $V/undo
  if [ ! -f $LEA_UNDO ]; then
    : > $LEA_UNDO.new
    for lp_p in $LEA_PROPS; do
      echo "$lp_p $(getprop "$lp_p")" >> $LEA_UNDO.new
    done
    mv -f $LEA_UNDO.new $LEA_UNDO
  fi
  lp_chg=0
  for lp_p in $LEA_PROPS; do
    if [ "$(getprop "$lp_p")" != false ]; then
      $RP -n "$lp_p" false || { log "noleaudio: failed to set $lp_p"; return 1; }
      lp_chg=1
    fi
  done
  if [ $lp_chg = 0 ] && lea_live_off; then
    log "noleaudio: already on (LE Audio and Auracast profiles disabled)"
    return 0
  fi
  BT_DIRTY=1
  log "noleaudio: LE Audio and Auracast profiles disabled"
  return 0
}

noleaudio_off() {
  lp_need=0
  if [ -f $LEA_UNDO ]; then
    lp_need=1
  else
    for lp_p in $LEA_PROPS; do
      [ "$(getprop "$lp_p")" = false ] && { lp_need=1; break; }
    done
  fi
  [ $lp_need = 1 ] || return 1
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || return 1
  if [ -f $LEA_UNDO ]; then
    while read -r lp_p lp_v; do
      [ -n "$lp_p" ] || continue
      if [ -n "$lp_v" ]; then $RP -n "$lp_p" "$lp_v" 2>/dev/null || true
      else $RP -d "$lp_p" 2>/dev/null || true; fi
    done < $LEA_UNDO
    rm -f $LEA_UNDO
  else
    for lp_p in $LEA_PROPS; do
      $RP -n "$lp_p" true 2>/dev/null || true
    done
  fi
  BT_DIRTY=1
  return 0
}

btoffload_apply() {
  bt_a=$(bt_apk)
  [ -n "$bt_a" ] || { log "btoffload: Bluetooth.apk not found; skipped"; return 1; }
  bt_va=$(bt_ver_apk "$bt_a")
  set -- $(bt_row)
  [ -n "$3" ] || { log "btoffload: Bluetooth.apk (md5 $(md5 "$bt_a")) isn't in bundled payloads ($(bt_builds)); skipped"; return 1; }
  if bt_bad; then
    log "btoffload: skipped: Bluetooth didn't stay up with patched copy last time; apply from WebUI to retry"
    return 1
  fi
  if bt_on; then
    log "btoffload: already on (LDAC/AAC A2DP hardware offload)"
    return 0
  fi
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || { log "btoffload: KernelSU resetprop not found; skipped"; return 1; }
  pf=$MFD/btoffload/$3
  mkdir -p $PL/btoffload
  P=$PL/btoffload/Bluetooth.apk
  if [ "$(md5 $P)" != "$2" ]; then
    [ -f "$pf" ] || { log "btoffload: bundled patch $pf missing"; return 1; }
    [ -x $ZSTD ] || { log "btoffload: files/zstd missing"; return 1; }
    bound "$bt_a" && bt_umount_ns "$bt_a" "$bt_va"
    [ "$(md5 "$bt_a")" = "$1" ] || { log "btoffload: stock Bluetooth.apk MD5 mismatch"; return 1; }
    $ZSTD -q -f -d --long=28 --patch-from="$bt_a" "$pf" -o "$P.new" || {
      rm -f "$P.new"
      log "btoffload: zstd patch apply failed"
      return 1
    }
    [ "$(md5 $P.new)" = "$2" ] || { rm -f "$P.new"; log "btoffload: rebuilt Bluetooth.apk MD5 mismatch"; return 1; }
    mv "$P.new" "$P"
  fi
  mkdir -p $BT_TMP
  mounted $BT_TMP tmpfs || mount -t tmpfs -o mode=755,seclabel s25tweaks_btoffload $BT_TMP || {
    log "btoffload: couldn't mount tmpfs"
    return 1
  }
  cp "$P" $BT_TMP/Bluetooth.apk &&
    chmod 644 $BT_TMP/Bluetooth.apk &&
    chcon "$(ls -Z "$bt_a" | cut -d' ' -f1)" $BT_TMP/Bluetooth.apk || {
    log "btoffload: couldn't stage patched Bluetooth.apk"
    return 1
  }
  bt_t=$(stat -c %y "$bt_a" 2>/dev/null)
  [ -n "$bt_t" ] && touch -r "$bt_a" $BT_TMP/Bluetooth.apk
  $RP -n $BT_PROP $BT_CAP_ON || { log "btoffload: failed to set $BT_PROP"; return 1; }
  bt_umount_ns "$bt_a" "$bt_va"
  if ! bt_mount_ns $BT_TMP/Bluetooth.apk "$bt_a" "$bt_va"; then
    btoffload_off
    log "btoffload: couldn't bind patched Bluetooth.apk"
    return 1
  fi
  bt_restart
  bt_rc=$?
  bt_restarted=1
  if [ $bt_rc = 0 ]; then
    if bt_stable; then
      rm -f $BT_BAD
    else
      echo "$2" > $BT_BAD
      btoffload_off
      log "btoffload: skipped: com.android.bluetooth didn't stay up with patched copy; stock restored"
      return 1
    fi
  else
    rm -f $BT_BAD
  fi
  log "btoffload: on (LDAC/AAC A2DP hardware offload enabled)"
  return 0
}

d5g_mccs() {
  for n in $(getprop gsm.sim.operator.numeric | tr ',' ' ') $(getprop gsm.operator.numeric | tr ',' ' '); do
    m=$(echo "$n" | cut -c1-3)
    case $m in
      404|405|406) echo 404 405 406 ;;
      310|311|312|313|314|315|316) echo 310 311 312 313 314 315 316 ;;
      440|441) echo 440 441 ;;
      234|235) echo 234 235 ;;
      [0-9][0-9][0-9]) echo $m ;;
    esac
  done | tr ' ' '\n' | grep -E '^[0-9]{3}$' | sort -u | tr '\n' ' '
}

d5g_line() { grep -v '<!--' "$1" | grep '<plmn_list name="msim_plmns"'; }
d5g_list() { d5g_line "$1" | sed -E 's/.*<plmn_list name="msim_plmns"[^>]*>([^<]*)<\/plmn_list>.*/\1/'; }
d5g_added() { grep -m1 -o 's25tweaks dual5g added:[ 0-9]*' "$1" 2>/dev/null | cut -d: -f2; }

d5g_strip() {
  rm_list=$(d5g_added "$1")
  awk -v rm="$rm_list" 'BEGIN { n = split(rm, a, " ") }
    /s25tweaks dual5g added:/ { next }
    /<plmn_list name="msim_plmns"/ && !/<!--/ { for (i = 1; i <= n; i++) gsub(" " a[i] "-\\*", "") }
    { print }' "$1" > "$2"
}

modem_restart() {
  r=""
  for x in /sys/class/remoteproc/remoteproc*; do grep -q 'remoteproc-mss' $x/name 2>/dev/null && r=$x; done
  [ -n "$r" ] || { log "modem: can't find modem remoteproc; reboot to apply"; return 1; }
  log "modem: restarting modem (no signal for ~15 s)"
  sync
  echo stop > $r/state 2>/dev/null
  sleep 2
  modem_running() { [ "$(cat $r/state)" = running ]; }
  for i in 1 2 3; do echo start > $r/state 2>/dev/null; wait_for 20 modem_running && break; done
  [ "$(cat $r/state)" = running ] || { log "modem: modem didn't come back; reboot phone"; return 1; }
  wait_for 60 sh -c 'getprop gsm.sim.state | grep -q LOADED'
  log "modem: modem back up"
}

d5g_put() {
  sync
  $EFST put "$1" $D5G_F 2>>$L && $EFST get $D5G_F $R/d5g_check.xml 2>>$L && cmp -s "$1" $R/d5g_check.xml && return 0
  log "dual5g: write verification failed; rolling back"
  $EFST put "$2" $D5G_F 2>>$L && $EFST get $D5G_F $R/d5g_check.xml 2>>$L && cmp -s "$2" $R/d5g_check.xml && {
    log "dual5g: previous file restored"
    return 1
  }
  log "dual5g: COULD NOT RESTORE modem file. Backup in $D5G/stock and $D5G_SD; run tweaks.sh dual5g-restore"
  return 1
}

d5g_prefetch() {
  mkdir -p $R
  rm -f $R/d5g_pre.*
  : > $R/d5g_pre.run
  ( $EFST get $D5G_F $R/d5g_pre.tmp 2>>$L && mv $R/d5g_pre.tmp $R/d5g_pre.xml; rm -f $R/d5g_pre.run ) </dev/null >/dev/null 2>&1 &
}

d5g_get() {
  dg_n=150
  while [ -e $R/d5g_pre.run ] && [ $dg_n -gt 0 ]; do dg_n=$((dg_n - 1)); sleep 0.1; done
  if [ ! -e $R/d5g_pre.run ] && [ -s $R/d5g_pre.xml ] && mv $R/d5g_pre.xml "$1"; then
    rm -f $R/d5g_pre.*
    return 0
  fi
  [ -e $R/d5g_pre.run ] && return 1
  rm -f $R/d5g_pre.*
  $EFST get $D5G_F "$1" 2>>$L
}

d5g_backup_stock() {
  [ -f $D5G/stock/global_defines.xml ] && return 0
  mkdir -p $D5G/stock
  if [ -n "$(d5g_added $1)" ]; then d5g_strip $1 $D5G/stock/global_defines.xml
  else cp $1 $D5G/stock/global_defines.xml; fi
  for f in device_config.xml disable_sa_ndds.xml; do $EFST get /policyman/$f $D5G/stock/$f 2>/dev/null; done
  mkdir -p $D5G_SD && cp $D5G/stock/* $D5G_SD/ && cat > $D5G_SD/README.txt <<EOF
Original modem files before s25-ultra-tweaks "dual5g" modified /policyman/global_defines.xml
(model $(getprop ro.product.model), firmware $(getprop ro.build.PDA), saved $(date '+%Y-%m-%d %H:%M')).
Restore: unpick dual5g and apply, or run as root: sh <module dir>/tweaks.sh dual5g-restore
Without module: dial *#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD.
EOF
  log "dual5g: stock modem files backed up to $D5G/stock and $D5G_SD"
}

d5g_sim_wait() {
  d5g_n=90; d5g_ab=0; d5g_why="no SIM is ready"
  while [ $d5g_n -gt 0 ]; do
    d5g_s=$(getprop gsm.sim.state)
    case "$d5g_s" in *LOADED*) return 0 ;; esac
    case "$d5g_s" in ABSENT,ABSENT|ABSENT,ABSENT,ABSENT) d5g_ab=$((d5g_ab + 1)) ;; *) d5g_ab=0 ;; esac
    [ $d5g_ab -ge 6 ] && { d5g_why="no SIM in the phone"; return 1; }
    d5g_n=$((d5g_n - 1))
    sleep 1
  done
  return 1
}

d5g_settled() {
  for d5g_x in $(getprop gsm.sim.state | tr ',' ' '); do
    case "$d5g_x" in LOADED|ABSENT|PIN_REQUIRED|PUK_REQUIRED|NETWORK_LOCKED|PERM_DISABLED|CARD_IO_ERROR|CARD_RESTRICTED) ;; *) return 1 ;; esac
  done
  case "$(getprop gsm.sim.state)" in ''|,*|*,|*,,*) return 1 ;; esac
  getprop gsm.operator.numeric | grep -qE '(^|,)[0-9]{5,6}(,|$)'
}

d5g_same() {
  [ -f $D5G/applied ] && d5g_m=$(d5g_mccs) && [ -n "$d5g_m" ] || return 1
  for m in $d5g_m; do grep -q " $m-\* " $D5G/applied || return 1; done
}

dual5g_apply() {
  mkdir -p $R $D5G
  d5g_sim_wait || { log "dual5g: skipped: $d5g_why"; return 1; }
  d5g_settled || sleep 3
  mccs=$(d5g_mccs)
  [ -n "$mccs" ] || { log "dual5g: skipped: SIMs report no network code yet"; return 1; }
  d5g_get $R/d5g_live.xml || { log "dual5g: can't read $D5G_F from modem"; return 1; }
  [ "$(d5g_line $R/d5g_live.xml | wc -l)" = 1 ] || { log "dual5g: skipped: no single msim_plmns list in $D5G_F"; return 1; }
  d5g_backup_stock $R/d5g_live.xml || { log "dual5g: couldn't back up stock file; aborting"; return 1; }
  cur=" $(d5g_list $R/d5g_live.xml) "
  add=""
  for m in $mccs; do case "$cur" in *" $m-* "*) ;; *) add="$add $m" ;; esac; done
  if [ -z "$add" ]; then
    log "dual5g: on; modem already allows 5G+5G for $(echo $mccs | sed 's/[0-9][0-9]*/&-*/g')"
    echo "$cur" > $D5G/applied
    return 0
  fi
  cp $R/d5g_live.xml $D5G/before-$(date +%Y%m%d-%H%M%S).xml
  ours=$(echo $(d5g_added $R/d5g_live.xml) $add | tr ' ' '\n' | sort -u | tr '\n' ' ' | sed 's/ $//')
  plmns=$(echo $add | sed 's/[0-9][0-9]*/&-*/g')
  awk -v plmns="$plmns" -v ours="$ours" '
    /s25tweaks dual5g added:/ { next }
    /<plmn_list name="msim_plmns"/ && !/<!--/ { sub(/ *<\/plmn_list>/, " " plmns " </plmn_list>"); print
      print "    <!-- s25tweaks dual5g added: " ours " -->"; next }
    { print }' $R/d5g_live.xml > $R/d5g_new.xml
  [ "$(d5g_line $R/d5g_new.xml | wc -l)" = 1 ] && grep -q '</policy>' $R/d5g_new.xml || {
    log "dual5g: failed to build updated XML; nothing changed"
    return 1
  }
  d5g_put $R/d5g_new.xml $R/d5g_live.xml || return 1
  log "dual5g: msim_plmns is now$(d5g_list $R/d5g_new.xml)"
  echo " $(d5g_list $R/d5g_new.xml) " > $D5G/applied
  MODEM_DIRTY=1
}

dual5g_restore() {
  mkdir -p $R
  $EFST get $D5G_F $R/d5g_live.xml 2>>$L || { log "dual5g: can't read $D5G_F from modem"; return 1; }
  if [ -f $D5G/stock/global_defines.xml ]; then src=$D5G/stock/global_defines.xml
  elif [ -f $D5G_SD/global_defines.xml ]; then src=$D5G_SD/global_defines.xml
  elif [ -n "$(d5g_added $R/d5g_live.xml)" ]; then d5g_strip $R/d5g_live.xml $R/d5g_orig.xml; src=$R/d5g_orig.xml
  else log "dual5g: no backup and no change in modem file; nothing to restore"; rm -f $D5G/applied; return 0; fi
  if cmp -s $src $R/d5g_live.xml; then
    log "dual5g: modem file is already stock"
    rm -f $D5G/applied
    return 0
  fi
  d5g_put $src $R/d5g_live.xml || return 1
  rm -f $D5G/applied
  log "dual5g: stock modem file restored (msim_plmns:$(d5g_list $src))"
  MODEM_DIRTY=1
}

mb_prune_list() {
  cat <<'EOF'
lte_prune_ca_combos /nv/item_files/modem/lte/rrc/cap/prune_ca_combos
lte_prune_ca_combos_sub1 /nv/item_files/modem/lte/rrc/cap/prune_ca_combos_Subscription01
nr5g_cap_prune /nv/item_files/modem/nr5g/RRC/cap_prune
nr5g_cap_prune_sub1 /nv/item_files/modem/nr5g/RRC/cap_prune_Subscription01
EOF
}

mb_zero_list() {
  cat <<'EOF'
mdb_ca_lte /mdb/lte/plmn2cacombos_lte.mdb
mdb_ca_nr /mdb/nr/plmn2cacombos_nr.mdb
mdb_feat_lte /mdb/lte/plmn2features_lte.mdb
mdb_feat_nr /mdb/nr/plmn2features.mdb
EOF
}

mb_item_list() {
  cat <<'EOF'
lte_feature_enable 32 ff /nv/item_files/modem/lte/rrc/efs/lte_feature_enable
lte_feature_enable_sub1 32 ff /nv/item_files/modem/lte/rrc/efs/lte_feature_enable_Subscription01
lte_feature_disable 32 00 /nv/item_files/modem/lte/rrc/efs/lte_feature_disable
lte_feature_disable_sub1 32 00 /nv/item_files/modem/lte/rrc/efs/lte_feature_disable_Subscription01
srch_prx_only_thresh 12 prx0 /nv/item_files/modem/lte/ML1/srch_prx_only_thresh
nr5g_full_voice_support 1 one /nv/item_files/modem/mmode/nr5g_full_voice_support
EOF
}

mb_plmn_list() {
  cat <<'EOF'
sa_plmn_permit /nv/item_files/modem/nas/sa_plmn_permit_list
sa_plmn_permit_sub1 /nv/item_files/modem/nas/sa_plmn_permit_list_Subscription01
vonr_allowed /nv/item_files/modem/nas/ss_vonr_allowed_list
vonr_allowed_sub1 /nv/item_files/modem/nas/ss_vonr_allowed_list_Subscription01
EOF
}

mb_make_want() {
  case "$1" in
    ff) printf '\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377\377' > "$3" ;;
    00) dd if=/dev/zero bs=32 count=1 > "$3" 2>/dev/null ;;
    prx0) { dd if=/dev/zero bs=4 count=1 2>/dev/null; dd if="$2" bs=1 skip=4 count=8 2>/dev/null; } > "$3" ;;
    one) printf '\001' > "$3" ;;
    *) return 1 ;;
  esac
}

mb_plmn_want() {
  cp "$1" "$2" || return 1
  mp_hex=$(od -An -v -tx1 "$1" | tr -s ' \n' ' ' | awk '{ for (i = 1; i + 2 <= NF; i += 3) print $i, $(i+1), $(i+2) }')
  for mp_m in $3; do
    case "$mp_m" in [0-9][0-9][0-9]) ;; *) continue ;; esac
    mp_d1=$(echo "$mp_m" | cut -c1)
    mp_d2=$(echo "$mp_m" | cut -c2)
    mp_d3=$(echo "$mp_m" | cut -c3)
    mp_t="${mp_d2}${mp_d1} f${mp_d3} ff"
    echo "$mp_hex" | grep -qxF "$mp_t" && continue
    mp_b0=$((mp_d2 * 16 + mp_d1))
    mp_b1=$((240 + mp_d3))
    printf "\\$(printf '%03o' $mp_b0)\\$(printf '%03o' $mp_b1)\\377" >> "$2"
    mp_hex="${mp_hex}${NL}${mp_t}"
  done
}

mb_ims_apply() {
  mbi_chg=0
  for mbi_i in 0 1; do
    mbi_f=/data/user_de/0/com.sec.imsservice/shared_prefs/imsprofile_$mbi_i.xml
    [ -f "$mbi_f" ] || continue
    grep -q 'evs_channel_aware_receive&quot;:&quot;-1&quot;' "$mbi_f" 2>/dev/null || continue
    mkdir -p $MB/stock
    [ -f "$MB/stock/imsprofile_$mbi_i.xml" ] || cp -p "$mbi_f" "$MB/stock/imsprofile_$mbi_i.xml" 2>/dev/null
    sed 's/evs_channel_aware_receive&quot;:&quot;-1&quot;/evs_channel_aware_receive\&quot;:\&quot;2\&quot;/g' "$mbi_f" > "$mbi_f.s25t" || { rm -f "$mbi_f.s25t"; continue; }
    chown system:system "$mbi_f.s25t" 2>/dev/null
    chmod 660 "$mbi_f.s25t" 2>/dev/null
    chcon u:object_r:system_app_data_file:s0 "$mbi_f.s25t" 2>/dev/null
    mv -f "$mbi_f.s25t" "$mbi_f" || { rm -f "$mbi_f.s25t"; continue; }
    grep -qx "$mbi_i" $MB/ims_patched 2>/dev/null || echo "$mbi_i" >> $MB/ims_patched
    mbi_chg=$((mbi_chg + 1))
  done
  if [ $mbi_chg -gt 0 ]; then
    mbi_p=$(pidof com.sec.imsservice 2>/dev/null)
    [ -n "$mbi_p" ] && kill $mbi_p 2>/dev/null
    log "modemboost: enabled EVS Channel-Aware FEC in $mbi_chg IMS profile(s)"
  fi
}

mb_ims_restore() {
  [ -f $MB/ims_patched ] || return 0
  mbi_chg=0
  for mbi_i in 0 1; do
    grep -qx "$mbi_i" $MB/ims_patched 2>/dev/null || continue
    mbi_f=/data/user_de/0/com.sec.imsservice/shared_prefs/imsprofile_$mbi_i.xml
    [ -f "$mbi_f" ] || continue
    grep -q 'evs_channel_aware_receive&quot;:&quot;2&quot;' "$mbi_f" 2>/dev/null || continue
    sed 's/evs_channel_aware_receive&quot;:&quot;2&quot;/evs_channel_aware_receive\&quot;:\&quot;-1\&quot;/g' "$mbi_f" > "$mbi_f.s25t" || { rm -f "$mbi_f.s25t"; continue; }
    chown system:system "$mbi_f.s25t" 2>/dev/null
    chmod 660 "$mbi_f.s25t" 2>/dev/null
    chcon u:object_r:system_app_data_file:s0 "$mbi_f.s25t" 2>/dev/null
    mv -f "$mbi_f.s25t" "$mbi_f" || { rm -f "$mbi_f.s25t"; continue; }
    mbi_chg=$((mbi_chg + 1))
  done
  rm -f $MB/ims_patched
  if [ $mbi_chg -gt 0 ]; then
    mbi_p=$(pidof com.sec.imsservice 2>/dev/null)
    [ -n "$mbi_p" ] && kill $mbi_p 2>/dev/null
    log "modemboost: restored EVS Channel-Aware setting in $mbi_chg IMS profile(s)"
  fi
}

mb_write_readme() {
  mkdir -p $MB_SD
  cat > $MB_SD/README.txt <<EOF
Original modem EFS files before s25-ultra-tweaks "modemboost" modified LTE/5G CA prune, MDB, SA/VoNR PLMN, and RRC/ML1/NAS items
(model $(getprop ro.product.model), firmware $(getprop ro.build.PDA), saved $(date '+%Y-%m-%d %H:%M')).
Restore: unpick modemboost and apply, or run as root: sh <module dir>/tweaks.sh modemboost-restore
Without module: dial *#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD.
EOF
}

mb_same() {
  mb_m=$(d5g_mccs)
  [ -f $MB/applied ] && [ -n "$mb_m" ] && [ "$(cat $MB/sig 2>/dev/null)" = "$(getprop ro.build.PDA) $mb_m" ]
}

modemboost_apply() {
  mb_w=$R/mb
  rm -rf $mb_w
  mkdir -p $mb_w $MB/stock
  mb_pda=$(getprop ro.build.PDA)
  mb_old_pda=$(cat $MB/pda 2>/dev/null)
  mb_mccs=$(d5g_mccs)
  if [ -z "$mb_mccs" ] && d5g_sim_wait; then mb_mccs=$(d5g_mccs); fi
  {
    mb_prune_list | while read -r k p; do echo "get $p $mb_w/live.$k"; done
    mb_zero_list | while read -r k p; do echo "get $p $mb_w/live.$k"; done
    mb_item_list | while read -r k sz mode p; do echo "get $p $mb_w/live.$k"; done
    mb_plmn_list | while read -r k p; do echo "get $p $mb_w/live.$k"; done
  } | $EFST batch > $mb_w/read.out 2>>$L || { log "modemboost: can't read modem EFS"; return 1; }

  mb_chg=0
  mb_prunes=0
  mb_mdbs=0
  mb_items=0
  mb_plmns=0
  mb_bak_new=0
  : > $mb_w/write.cmd
  : > $mb_w/verify.cmd
  : > $mb_w/rollback.cmd
  : > $mb_w/changed.items
  : > $mb_w/changed.prunes

  if [ -n "$mb_old_pda" ] && [ "$mb_old_pda" != "$mb_pda" ] && [ -n "$(ls -A $MB/stock 2>/dev/null)" ]; then
    mb_has_regen=0
    while read -r k p; do [ -f "$mb_w/live.$k" ] && mb_has_regen=1; done <<EOF
$(mb_prune_list)
EOF
    while read -r k p; do [ -s "$mb_w/live.$k" ] && mb_has_regen=1; done <<EOF
$(mb_zero_list)
EOF
    if [ $mb_has_regen = 1 ] && [ ! -d "$MB/stock-$mb_old_pda" ]; then
      mv $MB/stock "$MB/stock-$mb_old_pda" && mkdir -p $MB/stock
      log "modemboost: firmware changed ($mb_old_pda -> $mb_pda); archived prior stock backup"
    fi
  fi

  while read -r k p; do
    [ -n "$k" ] || continue
    [ -f "$mb_w/live.$k" ] || continue
    if [ ! -f "$MB/stock/$k" ]; then
      cp "$mb_w/live.$k" "$MB/stock/$k" || { log "modemboost: backup failed for $k; aborting"; return 1; }
      mkdir -p $MB_SD && cp "$MB/stock/$k" "$MB_SD/$k" 2>/dev/null
      mb_bak_new=1
    fi
    echo "rm $p" >> $mb_w/write.cmd
    echo "stat $p" >> $mb_w/verify.cmd
    echo "put $mb_w/live.$k $p" >> $mb_w/rollback.cmd
    echo "$k $p" >> $mb_w/changed.prunes
    mb_chg=$((mb_chg + 1))
    mb_prunes=$((mb_prunes + 1))
  done <<EOF
$(mb_prune_list)
EOF

  while read -r k p; do
    [ -n "$k" ] || continue
    [ -s "$mb_w/live.$k" ] || continue
    if [ ! -f "$MB/stock/$k" ]; then
      cp "$mb_w/live.$k" "$MB/stock/$k" || { log "modemboost: backup failed for $k; aborting"; return 1; }
      mkdir -p $MB_SD && cp "$MB/stock/$k" "$MB_SD/$k" 2>/dev/null
      mb_bak_new=1
    fi
    : > "$mb_w/want.$k"
    echo "put $mb_w/want.$k $p" >> $mb_w/write.cmd
    echo "get $p $mb_w/chk.$k" >> $mb_w/verify.cmd
    echo "put $mb_w/live.$k $p" >> $mb_w/rollback.cmd
    echo "$k $p" >> $mb_w/changed.items
    mb_chg=$((mb_chg + 1))
    mb_mdbs=$((mb_mdbs + 1))
  done <<EOF
$(mb_zero_list)
EOF

  while read -r k sz mode p; do
    [ -n "$k" ] || continue
    [ -f "$mb_w/live.$k" ] || continue
    lsz=$(wc -c < "$mb_w/live.$k" | tr -d ' ')
    if [ "$lsz" != "$sz" ]; then
      log "modemboost: skipped $k (size $lsz != expected $sz)"
      continue
    fi
    mb_make_want "$mode" "$mb_w/live.$k" "$mb_w/want.$k" || continue
    wsz=$(wc -c < "$mb_w/want.$k" | tr -d ' ')
    [ "$wsz" = "$sz" ] || { log "modemboost: internal size error for $k; aborting"; return 1; }
    cmp -s "$mb_w/live.$k" "$mb_w/want.$k" && continue
    if [ ! -f "$MB/stock/$k" ]; then
      cp "$mb_w/live.$k" "$MB/stock/$k" || { log "modemboost: backup failed for $k; aborting"; return 1; }
      mkdir -p $MB_SD && cp "$MB/stock/$k" "$MB_SD/$k" 2>/dev/null
      mb_bak_new=1
    fi
    echo "put $mb_w/want.$k $p" >> $mb_w/write.cmd
    echo "get $p $mb_w/chk.$k" >> $mb_w/verify.cmd
    echo "put $mb_w/live.$k $p" >> $mb_w/rollback.cmd
    echo "$k $p" >> $mb_w/changed.items
    mb_chg=$((mb_chg + 1))
    mb_items=$((mb_items + 1))
  done <<EOF
$(mb_item_list)
EOF

  if [ -n "$mb_mccs" ]; then
    while read -r k p; do
      [ -n "$k" ] || continue
      [ -s "$mb_w/live.$k" ] || continue
      lsz=$(wc -c < "$mb_w/live.$k" | tr -d ' ')
      if [ $((lsz % 3)) != 0 ] || [ "$lsz" -lt 3 ]; then
        log "modemboost: skipped $k (unexpected size $lsz)"
        continue
      fi
      mb_plmn_want "$mb_w/live.$k" "$mb_w/want.$k" "$mb_mccs" || continue
      cmp -s "$mb_w/live.$k" "$mb_w/want.$k" && continue
      if [ ! -f "$MB/stock/$k" ]; then
        cp "$mb_w/live.$k" "$MB/stock/$k" || { log "modemboost: backup failed for $k; aborting"; return 1; }
        mkdir -p $MB_SD && cp "$MB/stock/$k" "$MB_SD/$k" 2>/dev/null
        mb_bak_new=1
      fi
      echo "put $mb_w/want.$k $p" >> $mb_w/write.cmd
      echo "get $p $mb_w/chk.$k" >> $mb_w/verify.cmd
      echo "put $mb_w/live.$k $p" >> $mb_w/rollback.cmd
      echo "$k $p" >> $mb_w/changed.items
      mb_chg=$((mb_chg + 1))
      mb_plmns=$((mb_plmns + 1))
    done <<EOF
$(mb_plmn_list)
EOF
  fi

  if [ $mb_bak_new = 1 ]; then
    mb_write_readme
    log "modemboost: stock modem EFS files backed up to $MB/stock and $MB_SD"
  fi

  if [ $mb_chg = 0 ]; then
    mb_ims_apply
    echo "$mb_pda" > $MB/pda
    [ -n "$mb_mccs" ] && echo "$mb_pda $mb_mccs" > $MB/sig
    echo "EFS/MDB/SA/VoNR unlocked, EVS FEC" > $MB/applied
    log "modemboost: on; modem EFS already unlocked"
    return 0
  fi

  echo "sync" >> $mb_w/write.cmd
  mb_ok=1
  $EFST batch < $mb_w/write.cmd > $mb_w/write.out 2>>$L || mb_ok=0
  if [ $mb_ok = 1 ]; then
    $EFST batch < $mb_w/verify.cmd > $mb_w/verify.out 2>>$L || mb_ok=0
  fi
  if [ $mb_ok = 1 ]; then
    while read -r k p; do
      [ -n "$k" ] || continue
      [ -f "$mb_w/chk.$k" ] && cmp -s "$mb_w/want.$k" "$mb_w/chk.$k" || { log "modemboost: verify mismatch on $k"; mb_ok=0; }
    done < $mb_w/changed.items
    if [ $mb_prunes -gt 0 ]; then
      mb_pchk=$(head -n $mb_prunes $mb_w/verify.out | grep -c '^ENOENT$')
      [ "$mb_pchk" = "$mb_prunes" ] || { log "modemboost: verify failed (prune file still present)"; mb_ok=0; }
    fi
  fi
  if [ $mb_ok != 1 ]; then
    log "modemboost: write verification failed; rolling back"
    echo "sync" >> $mb_w/rollback.cmd
    if $EFST batch < $mb_w/rollback.cmd >/dev/null 2>>$L; then
      log "modemboost: previous modem EFS files restored"
    else
      log "modemboost: COULD NOT RESTORE modem EFS files. Backup in $MB/stock and $MB_SD; run tweaks.sh modemboost-restore"
    fi
    return 1
  fi
  mb_ims_apply
  echo "$mb_pda" > $MB/pda
  [ -n "$mb_mccs" ] && echo "$mb_pda $mb_mccs" > $MB/sig
  echo "prune -$mb_prunes, mdb -$mb_mdbs, items $mb_items, plmn $mb_plmns" > $MB/applied
  log "modemboost: applied ($mb_prunes prune removed, $mb_mdbs mdb cleared, $mb_items items unlocked, $mb_plmns PLMN lists updated)"
  MODEM_DIRTY=1
}

modemboost_restore() {
  mb_w=$R/mb_rst
  rm -rf $mb_w
  mkdir -p $mb_w
  mb_ims_restore
  if [ -d $MB/stock ] && [ -n "$(ls -A $MB/stock 2>/dev/null)" ]; then mb_src=$MB/stock
  elif [ -d $MB_SD ] && [ -n "$(ls -A $MB_SD 2>/dev/null)" ]; then mb_src=$MB_SD
  else
    log "modemboost: no backup to restore"
    rm -f $MB/applied $MB/sig
    return 0
  fi

  {
    mb_prune_list | while read -r k p; do [ -f "$mb_src/$k" ] && echo "get $p $mb_w/live.$k"; done
    mb_zero_list | while read -r k p; do [ -f "$mb_src/$k" ] && echo "get $p $mb_w/live.$k"; done
    mb_item_list | while read -r k sz mode p; do [ -f "$mb_src/$k" ] && echo "get $p $mb_w/live.$k"; done
    mb_plmn_list | while read -r k p; do [ -f "$mb_src/$k" ] && echo "get $p $mb_w/live.$k"; done
  } | $EFST batch > $mb_w/read.out 2>>$L || { log "modemboost: can't read modem EFS"; return 1; }

  mb_chg=0
  : > $mb_w/write.cmd
  : > $mb_w/verify.cmd
  : > $mb_w/restored.list

  while read -r k p; do
    [ -n "$k" ] && [ -f "$mb_src/$k" ] || continue
    [ -f "$mb_w/live.$k" ] && cmp -s "$mb_src/$k" "$mb_w/live.$k" && continue
    echo "put $mb_src/$k $p" >> $mb_w/write.cmd
    echo "get $p $mb_w/chk.$k" >> $mb_w/verify.cmd
    echo "$k $p" >> $mb_w/restored.list
    mb_chg=$((mb_chg + 1))
  done <<EOF
$(mb_prune_list)
$(mb_zero_list)
$(mb_plmn_list)
EOF

  while read -r k sz mode p; do
    [ -n "$k" ] && [ -f "$mb_src/$k" ] || continue
    [ -f "$mb_w/live.$k" ] && cmp -s "$mb_src/$k" "$mb_w/live.$k" && continue
    echo "put $mb_src/$k $p" >> $mb_w/write.cmd
    echo "get $p $mb_w/chk.$k" >> $mb_w/verify.cmd
    echo "$k $p" >> $mb_w/restored.list
    mb_chg=$((mb_chg + 1))
  done <<EOF
$(mb_item_list)
EOF

  if [ $mb_chg = 0 ]; then
    log "modemboost: modem EFS files are already stock"
    rm -f $MB/applied $MB/sig
    return 0
  fi

  echo "sync" >> $mb_w/write.cmd
  if ! $EFST batch < $mb_w/write.cmd > $mb_w/write.out 2>>$L || ! $EFST batch < $mb_w/verify.cmd > $mb_w/verify.out 2>>$L; then
    log "modemboost: restore failed; backups stay in $mb_src"
    return 1
  fi
  mb_ok=1
  while read -r k p; do
    [ -n "$k" ] || continue
    [ -f "$mb_w/chk.$k" ] && cmp -s "$mb_src/$k" "$mb_w/chk.$k" || { log "modemboost: restore verify mismatch on $k"; mb_ok=0; }
  done < $mb_w/restored.list
  [ $mb_ok = 1 ] || return 1
  rm -f $MB/applied $MB/sig
  log "modemboost: stock modem EFS files restored ($mb_chg file(s))"
  MODEM_DIRTY=1
}

nocpthrot_on() {
  [ -f $SDHMS_CP ] && [ -f $SDHMS_TM ] && [ "$(getprop dev.sdhms.mstc_disable)" = 1 ]
}

nocpthrot_restart() {
  nc_old=$(pidof com.sec.android.sdhms 2>/dev/null)
  [ -n "$nc_old" ] && kill $nc_old 2>/dev/null
  nc_n=30
  while [ $nc_n -gt 0 ]; do
    nc_cur=$(pidof com.sec.android.sdhms 2>/dev/null)
    if [ -n "$nc_cur" ] && [ "$nc_cur" != "$nc_old" ]; then
      if [ "$1" = 1 ]; then
        [ "$(getprop dev.sdhms.mstc_disable)" = 1 ] && return 0
      else
        [ "$(getprop dev.sdhms.mstc_disable)" != 1 ] && return 0
      fi
    fi
    nc_n=$((nc_n - 1))
    sleep 0.5
  done
  return 1
}

nocpthrot_apply() {
  [ -d $SDHMS_DIR ] || { log "nocpthrot: $SDHMS_DIR missing"; return 1; }
  nc_chg=0
  for nc_f in $SDHMS_CP $SDHMS_TM; do
    if [ ! -f "$nc_f" ]; then
      : > "$nc_f" || { log "nocpthrot: can't create $nc_f"; return 1; }
      nc_chg=1
    fi
    chown system:system "$nc_f" 2>/dev/null
    chmod 600 "$nc_f" 2>/dev/null
    chcon u:object_r:system_app_data_file:s0 "$nc_f" 2>/dev/null
  done
  if [ $nc_chg = 0 ] && nocpthrot_on; then
    log "nocpthrot: on; SDHMS modem throttling already disabled"
    return 0
  fi
  if nocpthrot_restart 1; then
    log "nocpthrot: SDHMS modem throttling disabled (CP TM Off, dev.sdhms.mstc_disable=1)"
  else
    log "nocpthrot: flag files written; waiting for SDHMS (dev.sdhms.mstc_disable=$(getprop dev.sdhms.mstc_disable))"
  fi
}

nocpthrot_off() {
  [ -f $SDHMS_CP ] || [ -f $SDHMS_TM ] || return 1
  rm -f $SDHMS_CP $SDHMS_TM
  nocpthrot_restart 0 >/dev/null 2>&1 || true
  return 0
}

tb_same() {
  [ -f $TB/applied ] && [ -f $TB/pda ] && [ "$(cat $TB/pda 2>/dev/null)" = "$(getprop ro.build.PDA)" ]
}

txboost_apply() {
  mkdir -p $R $TB
  tb_w=$R/tb
  rm -rf $tb_w
  mkdir -p $tb_w
  tb_pda=$(getprop ro.build.PDA)

  if ! $EFST get $TB_F $tb_w/live 2>>$L || [ ! -s $tb_w/live ]; then
    log "txboost: can't read $TB_F from modem"
    return 1
  fi

  if [ -f $TB/pda ] && [ "$(cat $TB/pda 2>/dev/null)" != "$tb_pda" ] && [ -f $TB/stock/rtsar_config ]; then
    log "txboost: firmware changed ($(cat $TB/pda 2>/dev/null) -> $tb_pda); refreshing stock backup"
    rm -f $TB/stock/rtsar_config
  fi

  if [ ! -f $TB/stock/rtsar_config ]; then
    mkdir -p $TB/stock $TB_SD
    $RTSARP patch $tb_w/live $tb_w/probe 230 >/dev/null 2>&1
    tb_prc=$?
    if [ $tb_prc = 2 ] && $EFST get $TB_FB $tb_w/bak 2>>$L && [ -s $tb_w/bak ]; then
      cp -f $tb_w/bak $TB/stock/rtsar_config || { log "txboost: failed to save stock backup"; return 1; }
    else
      cp -f $tb_w/live $TB/stock/rtsar_config || { log "txboost: failed to save stock backup"; return 1; }
    fi
    cp -f $TB/stock/rtsar_config $TB_SD/rtsar_config 2>/dev/null
    cat > $TB_SD/README.txt <<EOF
Original Smart Transmit rtsar_config before s25-ultra-tweaks "txboost" raised DSI0 (non-head) LTE/NR Plimit to 23.0 dBm
(model $(getprop ro.product.model), firmware $tb_pda, saved $(date '+%Y-%m-%d %H:%M')).
Restore: unpick txboost and apply, or run as root: sh <module dir>/tweaks.sh txboost-restore
EOF
    log "txboost: stock rtsar_config backed up to $TB/stock and $TB_SD"
  fi

  tb_msg=$($RTSARP patch $TB/stock/rtsar_config $tb_w/patched 230 2>>$L)
  tb_rc=$?
  if [ $tb_rc = 1 ] || [ ! -s $tb_w/patched ]; then
    log "txboost: failed to patch rtsar_config (rc=$tb_rc)"
    return 1
  fi
  if [ $tb_rc = 2 ]; then
    log "txboost: stock rtsar_config already has DSI0 >= 23.0 dBm; nothing to change"
    echo "$tb_pda" > $TB/pda
    echo "already >= 23.0 dBm" > $TB/applied
    return 0
  fi

  if cmp -s $tb_w/live $tb_w/patched; then
    echo "$tb_pda" > $TB/pda
    echo "$tb_msg" > $TB/applied
    log "txboost: on; $tb_msg (already applied)"
    return 0
  fi

  if ! { echo "put $tb_w/patched $TB_F"; echo "sync"; } | $EFST batch >/dev/null 2>>$L ||
     ! $EFST get $TB_F $tb_w/chk 2>>$L || ! cmp -s $tb_w/patched $tb_w/chk; then
    log "txboost: write verification failed; rolling back"
    { echo "put $tb_w/live $TB_F"; echo "sync"; } | $EFST batch >/dev/null 2>>$L &&
      $EFST get $TB_F $tb_w/chk 2>>$L && cmp -s $tb_w/live $tb_w/chk &&
      log "txboost: previous rtsar_config restored" ||
      log "txboost: COULD NOT RESTORE rtsar_config; backup in $TB/stock and $TB_SD"
    return 1
  fi

  echo "$tb_pda" > $TB/pda
  echo "$tb_msg" > $TB/applied
  log "txboost: applied ($tb_msg)"
  MODEM_DIRTY=1
}

txboost_restore() {
  tb_w=$R/tb_rst
  rm -rf $tb_w
  mkdir -p $tb_w
  if [ -f $TB/stock/rtsar_config ]; then tb_src=$TB/stock/rtsar_config
  elif [ -f $TB_SD/rtsar_config ]; then tb_src=$TB_SD/rtsar_config
  else
    log "txboost: no backup to restore"
    rm -f $TB/applied
    return 0
  fi

  if $EFST get $TB_F $tb_w/live 2>>$L && cmp -s "$tb_src" $tb_w/live; then
    log "txboost: rtsar_config is already stock"
    rm -f $TB/applied
    return 0
  fi

  if ! { echo "put $tb_src $TB_F"; echo "sync"; } | $EFST batch >/dev/null 2>>$L ||
     ! $EFST get $TB_F $tb_w/chk 2>>$L || ! cmp -s "$tb_src" $tb_w/chk; then
    log "txboost: restore failed; backup stays in $tb_src"
    return 1
  fi

  rm -f $TB/applied
  log "txboost: stock rtsar_config restored"
  MODEM_DIRTY=1
}

lp_bands() {
  if [ -f $LP_BANDS_FILE ]; then
    lpb_v=$(tr ',\t\r\n' '    ' < $LP_BANDS_FILE | tr -s ' ' | sed 's/^ //; s/ $//')
    [ -n "$lpb_v" ] && { echo "$lpb_v"; return; }
  fi
  echo "7 3 8 20"
}

lp_thresh() {
  if [ -f $LP_THRESH_FILE ]; then
    lpt_v=$(tr -cd '0-9' < $LP_THRESH_FILE)
    case "$lpt_v" in
      ''|*[!0-9]*) ;;
      *) [ "$lpt_v" -ge 80 ] && [ "$lpt_v" -le 140 ] && { echo "$lpt_v"; return; } ;;
    esac
  fi
  echo 125
}

lp_item_list() {
  cat <<EOF
bpl bpl $LP_BPL
bpl_sub1 bpl $LP_BPL_SUB1
lfs lfs $LP_LFS
lfs_sub1 lfs $LP_LFS_SUB1
EOF
}

lp_make_bpl() {
  : > "$2" || return 1
  for lpb_b in $1; do
    lpb_lo=$((lpb_b & 255))
    lpb_hi=$((lpb_b >> 8))
    printf "\\$(printf '%03o' $lpb_lo)\\$(printf '%03o' $lpb_hi)" >> "$2" || return 1
  done
}

lp_make_lfs() {
  lpt_lo=$(($1 & 255))
  lpt_hi=$(($1 >> 8))
  printf "\\001\\000\\$(printf '%03o' $lpt_lo)\\$(printf '%03o' $lpt_hi)" > "$2" || return 1
}

lp_write_readme() {
  mkdir -p $LP_SD
  cat > $LP_SD/README.txt <<EOF
Original modem EFS files before s25-ultra-tweaks "lteprio" set LTE scan band priority and LFS reorder threshold
(model $(getprop ro.product.model), firmware $(getprop ro.build.PDA), saved $(date '+%Y-%m-%d %H:%M')).
Restore: unpick lteprio and apply, or run as root: sh <module dir>/tweaks.sh lteprio-restore
Without module: dial *#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD.
EOF
}

lp_same() {
  [ -f $LP/applied ] && [ "$(cat $LP/sig 2>/dev/null)" = "$(getprop ro.build.PDA) $(lp_bands) | $(lp_thresh)" ]
}

lteprio_apply() {
  lp_w=$R/lp
  rm -rf $lp_w
  mkdir -p $lp_w $LP/stock
  lp_pda=$(getprop ro.build.PDA)
  lp_old_pda=$(cat $LP/pda 2>/dev/null)
  lp_b=$(lp_bands)
  lp_t=$(lp_thresh)
  lp_make_bpl "$lp_b" $lp_w/want.bpl || { log "lteprio: failed to encode band list '$lp_b'"; return 1; }
  lp_make_lfs "$lp_t" $lp_w/want.lfs || { log "lteprio: failed to encode threshold -$lp_t dBm"; return 1; }

  {
    lp_item_list | while read -r k kind p; do echo "get $p $lp_w/live.$k"; done
  } | $EFST batch > $lp_w/read.out 2>>$L || { log "lteprio: can't read modem EFS"; return 1; }

  if [ -n "$lp_old_pda" ] && [ "$lp_old_pda" != "$lp_pda" ] && [ -n "$(ls -A $LP/stock 2>/dev/null)" ]; then
    lp_has_regen=0
    if [ -f $lp_w/live.bpl ] && ! cmp -s $lp_w/live.bpl $lp_w/want.bpl; then lp_has_regen=1; fi
    if [ $lp_has_regen = 1 ] && [ ! -d "$LP/stock-$lp_old_pda" ]; then
      mv $LP/stock "$LP/stock-$lp_old_pda" && mkdir -p $LP/stock
      log "lteprio: firmware changed ($lp_old_pda -> $lp_pda); archived prior stock backup"
    fi
  fi

  lp_chg=0
  lp_bak_new=0
  : > $lp_w/write.cmd
  : > $lp_w/verify.cmd
  : > $lp_w/rollback.cmd
  : > $lp_w/changed.items

  while read -r k kind p; do
    [ -n "$k" ] || continue
    lp_want="$lp_w/want.$kind"
    if [ -f "$lp_w/live.$k" ] && cmp -s "$lp_w/live.$k" "$lp_want"; then continue; fi
    if [ ! -f "$LP/stock/$k" ] && [ ! -f "$LP/stock/$k.absent" ]; then
      mkdir -p $LP_SD
      if [ -f "$lp_w/live.$k" ]; then
        cp "$lp_w/live.$k" "$LP/stock/$k" || { log "lteprio: backup failed for $k; aborting"; return 1; }
        cp "$LP/stock/$k" "$LP_SD/$k" 2>/dev/null
      else
        : > "$LP/stock/$k.absent" || { log "lteprio: backup marker failed for $k; aborting"; return 1; }
        : > "$LP_SD/$k.absent" 2>/dev/null
      fi
      lp_bak_new=1
    fi
    echo "put-item $lp_want $p" >> $lp_w/write.cmd
    echo "get $p $lp_w/chk.$k" >> $lp_w/verify.cmd
    if [ -f "$lp_w/live.$k" ]; then
      echo "put-item $lp_w/live.$k $p" >> $lp_w/rollback.cmd
    else
      echo "rm $p" >> $lp_w/rollback.cmd
    fi
    echo "$k $kind $p" >> $lp_w/changed.items
    lp_chg=$((lp_chg + 1))
  done <<EOF
$(lp_item_list)
EOF

  if [ $lp_bak_new = 1 ]; then
    lp_write_readme
    log "lteprio: stock modem EFS files backed up to $LP/stock and $LP_SD"
  fi

  if [ $lp_chg = 0 ]; then
    echo "$lp_pda" > $LP/pda
    echo "$lp_pda $lp_b | $lp_t" > $LP/sig
    echo "bands [$lp_b], thresh -${lp_t} dBm" > $LP/applied
    log "lteprio: on; bands [$lp_b], thresh -${lp_t} dBm (already applied)"
    return 0
  fi

  echo "sync" >> $lp_w/write.cmd
  lp_ok=1
  $EFST batch < $lp_w/write.cmd > $lp_w/write.out 2>>$L || lp_ok=0
  if [ $lp_ok = 1 ]; then
    $EFST batch < $lp_w/verify.cmd > $lp_w/verify.out 2>>$L || lp_ok=0
  fi
  if [ $lp_ok = 1 ]; then
    while read -r k kind p; do
      [ -n "$k" ] || continue
      [ -f "$lp_w/chk.$k" ] && cmp -s "$lp_w/want.$kind" "$lp_w/chk.$k" || { log "lteprio: verify mismatch on $k"; lp_ok=0; }
    done < $lp_w/changed.items
  fi
  if [ $lp_ok != 1 ]; then
    log "lteprio: write verification failed; rolling back"
    echo "sync" >> $lp_w/rollback.cmd
    if $EFST batch < $lp_w/rollback.cmd >/dev/null 2>>$L; then
      log "lteprio: previous modem EFS files restored"
    else
      log "lteprio: COULD NOT RESTORE modem EFS files; backup in $LP/stock and $LP_SD"
    fi
    return 1
  fi

  echo "$lp_pda" > $LP/pda
  echo "$lp_pda $lp_b | $lp_t" > $LP/sig
  echo "bands [$lp_b], thresh -${lp_t} dBm" > $LP/applied
  log "lteprio: applied (bands [$lp_b], LFS reorder threshold -${lp_t} dBm, $lp_chg EFS item(s))"
  MODEM_DIRTY=1
}

lteprio_restore() {
  lp_w=$R/lp_rst
  rm -rf $lp_w
  mkdir -p $lp_w
  if [ -d $LP/stock ] && [ -n "$(ls -A $LP/stock 2>/dev/null)" ]; then lp_src=$LP/stock
  elif [ -d $LP_SD ] && [ -n "$(ls -A $LP_SD 2>/dev/null)" ]; then lp_src=$LP_SD
  else
    log "lteprio: no backup to restore"
    rm -f $LP/applied $LP/sig
    return 0
  fi

  {
    lp_item_list | while read -r k kind p; do echo "get $p $lp_w/live.$k"; done
  } | $EFST batch > $lp_w/read.out 2>>$L || { log "lteprio: can't read modem EFS"; return 1; }

  lp_chg=0
  lp_rms=0
  : > $lp_w/write.cmd
  : > $lp_w/verify_rm.cmd
  : > $lp_w/verify_put.cmd
  : > $lp_w/restored.list

  while read -r k kind p; do
    [ -n "$k" ] || continue
    if [ -f "$lp_src/$k" ]; then
      [ -f "$lp_w/live.$k" ] && cmp -s "$lp_src/$k" "$lp_w/live.$k" && continue
      echo "put-item $lp_src/$k $p" >> $lp_w/write.cmd
      echo "get $p $lp_w/chk.$k" >> $lp_w/verify_put.cmd
      echo "$k $p" >> $lp_w/restored.list
      lp_chg=$((lp_chg + 1))
    elif [ -f "$lp_src/$k.absent" ]; then
      [ -f "$lp_w/live.$k" ] || continue
      echo "rm $p" >> $lp_w/write.cmd
      echo "stat $p" >> $lp_w/verify_rm.cmd
      lp_rms=$((lp_rms + 1))
      lp_chg=$((lp_chg + 1))
    fi
  done <<EOF
$(lp_item_list)
EOF

  if [ $lp_chg = 0 ]; then
    log "lteprio: modem EFS files are already stock"
    rm -f $LP/applied $LP/sig
    return 0
  fi

  echo "sync" >> $lp_w/write.cmd
  if ! $EFST batch < $lp_w/write.cmd > $lp_w/write.out 2>>$L; then
    log "lteprio: restore failed; backups stay in $lp_src"
    return 1
  fi
  lp_ok=1
  if [ -s $lp_w/verify_put.cmd ]; then
    $EFST batch < $lp_w/verify_put.cmd > $lp_w/verify_put.out 2>>$L || lp_ok=0
    while read -r k p; do
      [ -n "$k" ] || continue
      [ -f "$lp_w/chk.$k" ] && cmp -s "$lp_src/$k" "$lp_w/chk.$k" || { log "lteprio: restore verify mismatch on $k"; lp_ok=0; }
    done < $lp_w/restored.list
  fi
  if [ $lp_rms -gt 0 ]; then
    $EFST batch < $lp_w/verify_rm.cmd > $lp_w/verify_rm.out 2>>$L || lp_ok=0
    lp_rchk=$(grep -c '^ENOENT$' $lp_w/verify_rm.out 2>/dev/null)
    [ "$lp_rchk" = "$lp_rms" ] || { log "lteprio: restore verify failed (item still present)"; lp_ok=0; }
  fi
  [ $lp_ok = 1 ] || return 1
  rm -f $LP/applied $LP/sig
  log "lteprio: stock LTE band priority restored ($lp_chg item(s))"
  MODEM_DIRTY=1
}

modem_job() {
  MODEM_DIRTY=0
  if has dual5g; then
    if quick dual5g && d5g_same; then
      log "dual5g: on (quick apply: SIM MCCs unchanged)"
      qk_ok dual5g
    else
      dual5g_apply && qk_ok dual5g
    fi
  elif [ -f $D5G/applied ]; then
    dual5g_restore && log "dual5g: not picked; stock modem file restored"
  fi
  if has modemboost; then
    if quick modemboost && mb_same; then
      log "modemboost: on (quick apply: firmware unchanged)"
      qk_ok modemboost
    else
      mb_w0=150
      while [ -e $R/d5g_pre.run ] && [ $mb_w0 -gt 0 ]; do mb_w0=$((mb_w0 - 1)); sleep 0.1; done
      modemboost_apply && qk_ok modemboost
    fi
  elif [ -f $MB/applied ]; then
    mb_w0=150
    while [ -e $R/d5g_pre.run ] && [ $mb_w0 -gt 0 ]; do mb_w0=$((mb_w0 - 1)); sleep 0.1; done
    modemboost_restore && log "modemboost: not picked; stock modem EFS files restored"
  fi
  if has txboost; then
    if quick txboost && tb_same; then
      log "txboost: on (quick apply: firmware unchanged)"
      qk_ok txboost
    else
      tb_w0=150
      while [ -e $R/d5g_pre.run ] && [ $tb_w0 -gt 0 ]; do tb_w0=$((tb_w0 - 1)); sleep 0.1; done
      txboost_apply && qk_ok txboost
    fi
  elif [ -f $TB/applied ]; then
    tb_w0=150
    while [ -e $R/d5g_pre.run ] && [ $tb_w0 -gt 0 ]; do tb_w0=$((tb_w0 - 1)); sleep 0.1; done
    txboost_restore && log "txboost: not picked; stock rtsar_config restored"
  fi
  if has lteprio; then
    if quick lteprio && lp_same; then
      log "lteprio: on (quick apply: settings unchanged)"
      qk_ok lteprio
    else
      lp_w0=150
      while [ -e $R/d5g_pre.run ] && [ $lp_w0 -gt 0 ]; do lp_w0=$((lp_w0 - 1)); sleep 0.1; done
      lteprio_apply && qk_ok lteprio
    fi
  elif [ -f $LP/applied ]; then
    lp_w0=150
    while [ -e $R/d5g_pre.run ] && [ $lp_w0 -gt 0 ]; do lp_w0=$((lp_w0 - 1)); sleep 0.1; done
    lteprio_restore && log "lteprio: not picked; stock LTE band priority restored"
  fi
  [ "$MODEM_DIRTY" = 1 ] && modem_restart
}

net_job() {
  if has nronly; then nronly_apply && rst_was=1
  else nronly_off; fi
  if has nocpthrot; then nocpthrot_apply
  elif nocpthrot_off; then log "nocpthrot: not picked; SDHMS modem throttling restored"; fi
  if has roccet; then roccet_apply
  elif roccet_off; then log "roccet: not picked; stock TCP congestion control restored"; fi
  if has lmkfix; then lmkfix_apply
  elif lmk_off; then log "lmkfix: not picked; lmkd swap ratio restored"; fi
  if has netspeed; then netspeed_apply
  elif ns_off; then log "netspeed: not picked; status bar network speed restored"; fi
  if has volmonfix; then volmon_apply
  elif volmon_off; then log "volmonfix: not picked; volume_monitor setting restored"; fi
  wr_step
}

sb_hide() {
  SB_T=""
  wifi_off && return 0
  SB_CUR=$(settings get secure icon_blacklist 2>/dev/null)
  [ "$SB_CUR" = null ] && SB_CUR=""
  case ",$SB_CUR," in *,wifi,*) return 0 ;; esac
  settings put secure icon_blacklist "${SB_CUR:+$SB_CUR,}wifi" 2>/dev/null || return 0
  sleep 1 &
  SB_T=$!
}

sb_show() {
  [ -n "${SB_T:-}" ] || return 0
  wait $SB_T
  SB_T=""
  sb_restore() {
    if [ -n "$SB_CUR" ]; then settings put secure icon_blacklist "$SB_CUR" >/dev/null 2>&1
    else settings delete secure icon_blacklist >/dev/null 2>&1; fi
  }
  wait_for 10 sb_restore || log "status bar: couldn't restore icon_blacklist"
  log "status bar: nudged SystemUI to redraw Wi-Fi icon"
}

apply_up() {
  if has hideksu; then hidemnt_start
  elif hidemnt_running; then hidemnt_stop; log "hideksu: app mount-hiding stopped (not picked)"; fi
  [ "${HKS_BOUND:-0}" = 1 ] && hks_oat_check
  MNT=$(cat /proc/mounts 2>/dev/null)
  ON_E=""
  for x in $picks; do
    case $x in
      chargewatts|btoffload|noleaudio|hotspot5g|hotspot6g|nosecure) continue ;;
    esac
    is_on $x && ON_E="$ON_E $x"
  done
  MNT=""
}

restart_framework() {
  old=$(pidof system_server)
  log "restarting Android framework (screen goes black for ~20 s)"
  sync
  setprop ctl.restart zygote
  n=600
  until p=$(pidof system_server) && [ -n "$p" ] && [ "$p" != "$old" ] && pm path android >/dev/null 2>&1; do
    n=$((n - 1))
    [ $n = 0 ] && fail "framework did not come back"
    sleep 0.25
  done
  log "framework up; waiting for screen"
  for a in $(awk '$2 ~ /\.apk$/ {print $2}' /proc/mounts | sort -u); do
    n=${a%/*}; n=${n##*/}
    rm -f /data/system/package_cache/*/$n-[0-9]*
  done
  [ -n "${RF_UP:-}" ] && $RF_UP
  n=100
  until [ "$(getprop service.bootanim.exit)" = 1 ] && [ "$(getprop init.svc.bootanim)" != running ]; do
    n=$((n - 1))
    [ $n = 0 ] && break
    sleep 0.2
  done
  log "framework back"
}

mod_ver() { if [ $MODULE = 1 ]; then grep -m1 '^version=' $D/module.prop | cut -d= -f2; else echo "script"; fi; }

gms_code() {
  gc_v=""
  [ -n "$PKGS" ] && gc_v=$(pkg_code com.google.android.gms)
  [ -n "$gc_v" ] || gc_v=$(pm list packages --show-versioncode --user 0 com.google.android.gms 2>/dev/null |
    sed -n 's/^package:com\.google\.android\.gms versionCode:\([0-9][0-9]*\).*/\1/p' | head -n 1)
  [ -n "$gc_v" ] || gc_v=$(dumpsys package com.google.android.gms 2>/dev/null | grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2)
  echo "$gc_v"
}

phone_facts() {
  model=$(getprop ro.product.model)
  build=$(getprop ro.build.PDA)
  csc=$(getprop ro.csc.sales_code)
  PDA=$build
  : "${KREL:=$(uname -r)}"
  gms=$(gms_code)
}

why_not() {
  case "$model" in SM-S938*|SC-52F|SCG32) ;; *) echo "this module is for Galaxy S25 Ultra (SM-S938*), not $model"; return ;; esac
  case $1 in
    hotspot5g)
      cmd wifi get-country-code >/dev/null 2>&1 || echo "cmd wifi is unavailable" ;;
    hotspot6g)
      [ -x /data/adb/ksu/bin/resetprop ] || echo "needs KernelSU resetprop" ;;
    callrec)
      [ -f "$CSCF" ] || { echo "can't find carrier config (mdc.system.path is '$CSYS')"; return; }
      [ -f $OMCDEC ] || echo "files/omcdec is missing" ;;
    nronly)
      [ -f "$CCF" ] || { echo "can't find customer_carrier_feature.json (mdc.system.path is '$CSYS')"; return; }
      [ -f $OMCDEC ] || { echo "files/omcdec is missing"; return; }
      pkg_has com.samsung.android.app.telephonyui || echo "Samsung TelephonyUI is missing" ;;
    dual5g)
      [ -x $EFST ] || { echo "files/efstool is missing"; return; }
      [ -x /vendor/bin/diag_socket_log ] || { echo "this firmware has no /vendor/bin/diag_socket_log"; return; }
      [ "$(getprop persist.radio.multisim.config)" = dsds ] || echo "needs a dual-SIM phone in DSDS mode" ;;
    modemboost)
      [ -x $EFST ] || { echo "files/efstool is missing"; return; }
      [ -x /vendor/bin/diag_socket_log ] || echo "this firmware has no /vendor/bin/diag_socket_log" ;;
    nocpthrot)
      [ -d $SDHMS_DIR ] || echo "Samsung SDHMS data directory is missing" ;;
    txboost)
      [ -x $EFST ] || { echo "files/efstool is missing"; return; }
      [ -x $RTSARP ] || { echo "files/rtsarpatch is missing"; return; }
      [ -x /vendor/bin/diag_socket_log ] || echo "this firmware has no /vendor/bin/diag_socket_log" ;;
    lteprio)
      [ -x $EFST ] || { echo "files/efstool is missing"; return; }
      [ -x /vendor/bin/diag_socket_log ] || echo "this firmware has no /vendor/bin/diag_socket_log" ;;
    roccet)
      [ -x $ROCCETCTL ] || { echo "files/roccetctl is missing"; return; }
      [ -r /sys/kernel/btf/vmlinux ] || { echo "kernel BTF (/sys/kernel/btf/vmlinux) is unavailable"; return; }
      [ -d /sys/fs/bpf ] || echo "bpffs (/sys/fs/bpf) is not mounted" ;;
    features)
      ff_ok || echo "this firmware's $FF can't be edited" ;;
    hideksu)
      [ -x $ZSTD ] || { echo "files/zstd is missing"; return; }
      set -- $(hks_row)
      m=$(md5 $KSUJAR)
      if [ -n "$1" ] && [ -f "$MFD/hideksu/$3" ] && { [ "$m" = "$1" ] || bound $KSUJAR; }; then :
      elif hks_ours; then :
      else
        echo "services.jar (md5 $m) isn't in bundled payloads ($(hks_builds)); run tools/hideksupatch.sh"
        return
      fi
      pkg_has me.weishu.kernelsu || echo "KernelSU manager (me.weishu.kernelsu) isn't installed" ;;
    chargewatts)
      [ -x $ZSTD ] || { echo "files/zstd is missing"; return; }
      set -- $(cw_row)
      if [ -n "$4" ] && [ -f "$MFD/chargewatts/$4" ]; then :
      elif cw_ours $SYSUI; then :
      else
        echo "SystemUI (md5 $(md5 $SYSUI)) isn't in bundled payloads ($(cw_builds systemui)); run tools/chargewatts/build.sh"
      fi ;;
    btoffload)
      [ -x $ZSTD ] || { echo "files/zstd is missing"; return; }
      [ -x /data/adb/ksu/bin/resetprop ] || { echo "needs KernelSU resetprop"; return; }
      set -- $(bt_row)
      if [ -n "$3" ] && [ -f "$MFD/btoffload/$3" ]; then :
      else
        echo "Bluetooth.apk (md5 $(md5 "$(bt_apk)")) isn't in bundled payloads ($(bt_builds)); run tools/btoffload/build.sh"
      fi ;;
    noleaudio)
      [ -x /data/adb/ksu/bin/resetprop ] || echo "needs KernelSU resetprop" ;;
    lmkfix)
      grep -qs ro.lmk.swap_compression_ratio /system/bin/lmkd || { echo "this phone's lmkd has no swap_compression_ratio setting"; return; }
      [ -x /data/adb/ksu/bin/resetprop ] || echo "needs KernelSU resetprop" ;;
    nosecure)
      [ -x /data/adb/ksu/bin/resetprop ] || { echo "needs KernelSU resetprop"; return; }
      nsec_known || echo "window manager has no disable_secure_windows switch" ;;
    battery)
      ff_ok || { echo "this firmware's $FF can't be edited"; return; }
      for f in $BATT_EFS; do [ -f /efs/FactoryApp/$f ] || { echo "missing /efs/FactoryApp/$f"; return; }; done ;;
    wearretry)
      [ -x $SQ ] || echo "files/sqlite3 is missing" ;;
    netspeed|volmonfix) ;;
  esac
}

qk_key() { echo "$(mod_ver) $(md5 $D/tweaks.sh)"; }
qk_in() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }
qk_get() { echo "$QK_PREV" | sed -n "s/^$1 //p"; }
quick() { qk_in "$1" "${QKEEP:-}"; }
qk_ok() { QOK="${QOK:-} $1"; }

quick_plan() {
  QKEEP=""
  [ -z "${QFULL:-}" ] && [ "${S25T_BOOT:-0}" != 1 ] && [ -n "${QK_PREV:-}" ] &&
    [ "$(qk_get key)" = "$(qk_key)" ] && [ "$(qk_get hist)" = "${QK_HIST:-}" ] || return 0
  qp_last=$(qk_get picks)
  qp_chg=""
  qp_add() { qk_in $1 "$qp_chg" || qp_chg="$qp_chg $1"; }
  for qp_x in $picks $qp_last; do qk_in $qp_x "$picks" && qk_in $qp_x "$qp_last" || qp_add $qp_x; done
  [ -n "$qp_chg" ] || return 0
  qp_ok=$(qk_get ok)
  for qp_x in $QGATED; do has $qp_x && qk_in $qp_x "$qp_ok" && ! qk_in $qp_x "$qp_chg" && QKEEP="$QKEEP $qp_x"; done
  [ -z "$QKEEP" ] || log "quick apply (changed:$qp_chg): skipping slow check for$QKEEP"
  return 0
}

qk_save() {
  qs_ok=""
  for qp_x in ${QOK:-}; do qk_in $qp_x "$on" && ! qk_in $qp_x "$qs_ok" && qs_ok="$qs_ok $qp_x"; done
  { echo "key $(qk_key)"; echo "hist $rk_n"; echo "gms ${gms:-0}"; echo "picks $picks"; echo "ok$qs_ok"; } > $QK.new 2>/dev/null &&
    mv -f $QK.new $QK
}

is_on() {
  case $1 in
    hotspot5g) h5_on ;;
    hotspot6g) h6_offered ;;
    callrec) bound $CSCF && grep -q 'ConfigRecording>RecordingAllowed<' $CSCF 2>/dev/null ;;
    nronly) nr_ours ;;
    dual5g) [ -f $D5G/applied ] ;;
    modemboost) [ -f $MB/applied ] ;;
    nocpthrot) nocpthrot_on ;;
    txboost) [ -f $TB/applied ] ;;
    lteprio) [ -f $LP/applied ] ;;
    roccet) roccet_on ;;
    hideksu) hideksu_on ;;
    chargewatts) cw_on ;;
    btoffload) bt_on ;;
    noleaudio) lea_on ;;
    lmkfix) lmk_on ;;
    nosecure) nsec_on ;;
    netspeed) ns_on ;;
    volmonfix) volmon_on ;;
    battery) mounted /sys/class/power_supply tmpfs ;;
    wearretry) wr_live ;;
    features) bound $FF && grep -q SETTINGS_SUPPORT_AUTO_POWER_ON_OFF $FF 2>/dev/null ;;
    *) return 1 ;;
  esac
}

dead_daemons() {
  lock_alive && return 0
  dd_ps=$(ps -A -o ARGS 2>/dev/null)
  [ -n "$dd_ps" ] || return 0
  dd_picks=" $(cat $V/choices 2>/dev/null) "
  dd_o=""
  dd_miss() { case "$dd_ps" in *"$1"*) ;; *) dd_o="$dd_o${dd_o:+,}\"$2\"" ;; esac; }
  case "$dd_picks" in *" hideksu "*) hideksu_on && dd_miss "hidemnt daemon" hidemnt ;; esac
  printf '%s' "$dd_o"
}

case "$1" in
  probe|status|report|hotspot5g-set|lteprio-set)
    if [ -z "${S25T_NS:-}" ]; then
      ns_me=$(readlink /proc/$$/ns/mnt 2>/dev/null)
      ns_init=$(readlink /proc/1/ns/mnt 2>/dev/null)
      if [ -n "$ns_me" ] && [ -n "$ns_init" ] && [ "$ns_me" != "$ns_init" ] && ( nsenter -t 1 -m -- true ) >/dev/null 2>&1; then
        S25T_NS=1; export S25T_NS
        exec nsenter -t 1 -m -- sh "$D/${0##*/}" "$@"
      fi
    fi ;;
esac

case "$1" in
apply)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup
  if [ "${S25T_LOCKED:-0}" = 1 ] && [ -d $APPLY_LOCK ]; then
    echo $$ > $APPLY_LOCK/pid
  else
    take_lock || { echo "another apply is already running (see $L)" >&2; exit 3; }
  fi
  trap apply_exit EXIT
  restart=0; rst_was=0; QFULL=""; [ "${3:-}" = full ] && QFULL=1
  rk_n=$(grep -c '^[0-9.]* applying:' $HIST 2>/dev/null); rk_n=${rk_n:-0}; rk_k=$(cat $RST_KEPT 2>/dev/null)
  case "$rk_k" in
    ''|*[!0-9]*) [ -e /dev/s25tweaks_applied ] || [ "$rk_n" -gt 0 ] ;;
    *) [ "$rk_n" -gt "$rk_k" ] ;;
  esac && owe "an earlier apply in this boot kept no restart account"
  echo "$rk_n" > $RST_KEPT
  QK_PREV=$(cat $QK 2>/dev/null); QK_HIST=$rk_n; rm -f $QK
  [ -e $REMOVED ] && { : > $L; fail "$REMOVED_MSG"; }
  picks=$(echo $2)
  TWEAKS=" $picks "
  : > $L
  log "applying:$TWEAKS"
  rk_n=$(grep -c '^[0-9.]* applying:' $HIST 2>/dev/null) && echo "$rk_n" > $RST_KEPT
  [ -n "$picks" ] || log "nothing picked: reversible settings undone; mounts stay until reboot"
  pk_ok=""
  for x in $picks; do
    case " $TWEAK_IDS " in
      *" $x "*) pk_ok="$pk_ok${pk_ok:+ }$x" ;;
      *) [ "${S25T_BOOT:-0}" = 1 ] || fail "unknown tweak: $x"
         log "$x: skipped: unknown tweak in this version; dropped from saved picks" ;;
    esac
  done
  picks=$pk_ok
  TWEAKS=" $picks "
  echo "$picks" > $V/choices
  sync
  pkgs_take
  phone_facts
  keep=""
  log "module $(mod_ver) on $model $build ($csc), Android $(getprop ro.build.version.release), kernel $KREL"
  if ff_ok; then FF_OK=1; else FF_OK=0; fi
  wn_all=$(for x in $picks; do echo "@$x"; why_not $x; done)
  FF_OK=""
  wn_x=""; wn_w=""
  while IFS= read -r wn_l; do
    case "$wn_l" in
      @*) [ -n "$wn_x" ] && { if [ -n "$wn_w" ]; then log "$wn_x: skipped: $wn_w"; else keep="$keep $wn_x"; fi; }
          wn_x=${wn_l#@}; wn_w="" ;;
      *) wn_w="$wn_w${wn_w:+ }$wn_l" ;;
    esac
  done <<WN_EOF
$wn_all
@
WN_EOF
  TWEAKS=" $keep "
  has dual5g && d5g_prefetch
  for x in $STAYS_TILL_REBOOT; do
    has $x && continue
    is_on $x && log "$x: not picked, still on from earlier apply in this boot; reboot turns it off"
  done
  has chargewatts && cw_ours $SYSUI && [ -z "$(cw_row)" ] && umount -l $SYSUI
  PKGS=""
  quick_plan
  [ -s $RST_SIG ] || fw_sig > $RST_SIG

  has callrec && callrec_apply && rst_was=1

  JOBS=""
  { has dual5g || [ -f $D5G/applied ] || has modemboost || [ -f $MB/applied ] || has txboost || [ -f $TB/applied ] || has lteprio || [ -f $LP/applied ]; } && job modem modem_job
  job net net_job
  rm -f $R/cw.restart
  if has chargewatts || cw_ours $SYSUI; then job cw cw_job
  else rm -f $CW_STEPS; fi

  has battery && { ff_tags="$ff_tags BATTERY_SUPPORT_BSOH_SETTINGS SETTINGS_ENABLE_EU_BATTERY_REGULATORY"; battery_auth; }
  has features && ff_tags="$ff_tags SETTINGS_SUPPORT_AUTO_POWER_ON_OFF AUDIO_SUPPORT_VOIP_SOUND_LOUDER"

  has hideksu && hideksu_apply
  ff_apply && rst_was=1

  if has hotspot6g; then
    hotspot6g_pre
  elif [ "$(getprop $H6_PROP)" = 1 ]; then
    RP=/data/adb/ksu/bin/resetprop
    if [ -x $RP ]; then $RP $H6_PROP 0 && log "hotspot6g: not picked; 6 GHz override off"
    else log "hotspot6g: KernelSU resetprop not found; override stays until reboot"; fi
  fi

  job_wait
  [ $restart = 1 ] || [ "$(fw_sig)" = "$(cat $RST_SIG 2>/dev/null)" ] ||
    owe "a mount in /system, /system_ext, /product or carrier folders changed"
  cw_restart=$(cat $R/cw.restart 2>/dev/null); cw_restart=${cw_restart:-0}; rm -f $R/cw.restart
  cw_check=0
  cw_t0=$(cut -d. -f1 /proc/uptime)
  [ -e $RST_OWED ] && restart=1
  if [ $restart = 1 ]; then
    has hideksu && hidemnt_list
    pkgs_take
    cwd=$(cw_aod_data)
    [ -n "$cwd" ] && umount -l "$cwd"
    RF_UP=apply_up
    restart_framework
    RF_UP=""
    rm -f $RST_OWED $RST_SIG
    [ -n "$cwd" ] && has chargewatts && cw_bind aod "$(aod_apk)" && sysui_restart
  else
    rm -f $RST_SIG
    [ $rst_was = 1 ] && log "no framework restart needed: nothing changed"
    [ "${GMS_RESTART:-0}" = 1 ] && am force-stop com.google.android.gms
  fi

  [ $cw_restart = 1 ] && { [ $restart = 1 ] || sysui_restart; has chargewatts && cw_check=1; }
  if [ $restart = 0 ]; then
    if has hideksu; then hidemnt_start
    elif hidemnt_running; then hidemnt_stop; log "hideksu: app mount-hiding stopped (not picked)"; fi
  fi

  has hotspot6g && hotspot6g_post
  if has hotspot5g; then hotspot5g_apply
  elif hotspot5g_off; then log "hotspot5g: not picked; Wi-Fi country override cleared"; fi

  if has nosecure; then nosecure_apply
  elif nsec_on; then nsec_set 0 && log "nosecure: not picked; FLAG_SECURE restored"; fi

  BT_DIRTY=0
  bt_restarted=0
  if has noleaudio; then noleaudio_apply
  elif noleaudio_off; then log "noleaudio: not picked; stock LE Audio and Auracast profiles restored"; fi

  if has btoffload; then btoffload_apply
  elif btoffload_off; then log "btoffload: not picked; stock Bluetooth A2DP offload restored"; fi

  if [ "$BT_DIRTY" = 1 ] && [ "$bt_restarted" = 0 ]; then
    bt_restart >/dev/null 2>&1
    [ $? = 0 ] && bt_stable >/dev/null 2>&1 || true
  fi

  cw_settle

  if has hotspot6g && case "${ON_E:-} " in *" hotspot6g "*) false ;; esac; then
    h6_n=20
    until h6_offered; do h6_n=$((h6_n - 1)); [ $h6_n = 0 ] && break; sleep 0.5; done
    [ $h6_n -gt 0 ] && ON_E="${ON_E:-} hotspot6g"
  fi

  [ $restart = 1 ] && sb_hide
  if [ $restart = 1 ]; then MNT=$(cat /proc/mounts 2>/dev/null); else snap_take; fi
  on=""; off=""
  for x in $picks; do
    case "${ON_E:-} " in *" $x "*) on="$on $x"; continue ;; esac
    if is_on $x; then on="$on $x"; else off="$off $x"; fi
  done
  sb_show
  log "on:${on:- none}"
  [ -n "$off" ] && log "not on:$off (see lines above)"
  qk_save
  touch /dev/s25tweaks_applied
  log "DONE"
  APPLY_END=done
  ;;

start)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup
  take_lock || { echo "another apply is already running (see $L)" >&2; exit 3; }
  : > $L
  S25T_LOCKED=1 nsenter -t 1 -m -- setsid sh $D/tweaks.sh apply "$2" "$3" </dev/null >/dev/null 2>&1 &
  n=30
  while [ $n -gt 0 ] && [ "$(cat $APPLY_LOCK/pid 2>/dev/null)" = $$ ]; do n=$((n - 1)); sleep 0.1; done
  echo "started; progress in $L"
  ;;

probe)
  snap_take
  phone_facts
  kern=$KREL
  android=$(getprop ro.build.version.release)
  ver=$(mod_ver)
  sim=$(getprop gsm.sim.operator.numeric | cut -d, -f1)
  printf '{"version":"%s","module":%s,"phone":{"model":"%s","firmware":"%s","csc":"%s","android":"%s","kernel":"%s","gms":%s,"sim":"%s"},' \
    "$ver" "$( [ $MODULE = 1 ] && echo true || echo false)" "$model" "$build" "$csc" "$android" "$kern" "${gms:-0}" "$sim"
  h5_hp=false
  set -- $(h5_row)
  [ -n "$1" ] && h5_hp=true
  printf '"picked":"%s","autostart":%s,"applying":%s,"dead":[%s],"h5":{"cc":"%s","freq":"%s","hostapd":%s},"lp":{"bands":"%s","thresh":%s},"tweaks":[' "$(cat $V/choices 2>/dev/null)" \
    "$( [ -f $V/autostart ] && echo true || echo false)" "$( lock_alive && echo true || echo false)" "$(dead_daemons)" \
    "$(h5_cc)" "$(fl=$(h5_fl); echo "${fl:-stock}")" "$h5_hp" "$(lp_bands)" "$(lp_thresh)"
  pj_sep=""
  for pj_x in $TWEAK_IDS; do
    pj_w=$(why_not $pj_x)
    if [ -z "$pj_w" ]; then pj_av=true; else pj_av=false; fi
    if is_on $pj_x; then pj_on=true; else pj_on=false; fi
    printf '%s{"id":"%s","available":%s,"why":"%s","active":%s}' "$pj_sep" "$pj_x" $pj_av "$pj_w" $pj_on
    pj_sep=","
  done
  printf ']}\n'
  ;;

status)
  snap_take
  [ -e $REMOVED ] && echo "note: $REMOVED_MSG"
  echo "saved choices: $(cat $V/choices 2>/dev/null); $(sh $D/tweaks.sh autostart)"
  dd=$(dead_daemons | tr -d '"' | sed 's/,/, /g')
  [ -n "$dd" ] && echo "daemons:  not running: $dd (apply again to start)"
  echo "hotspot5g: $(h5_on && echo "on (CC=$(h5_live), 5G=$(fl=$(h5_fl); echo "${fl:-stock}"), hostapd=$(bound $H5_HOSTAPD && echo patched || echo stock))" || echo "off (CC=$(h5_live), target=$(h5_cc), 5G=$(fl=$(h5_fl); echo "${fl:-stock}"))")"
  echo "hotspot6g: $(h6_offered && echo offered || echo "not offered") (CSC country $(getprop ro.csc.countryiso_code), override $(getprop $H6_PROP | grep . || echo unset))"
  echo "callrec:  $(is_on callrec && echo "on ($SC)" || echo off) ($CSYS)"
  echo "nronly:   $(nr_ours && echo "on (LTE only + 5G only)" || echo off)"
  echo "dual5g:   $([ -f $D5G/applied ] && echo "on (msim_plmns:$(cat $D5G/applied))" || echo off)$([ -f $D5G/stock/global_defines.xml ] && echo "; stock backup in $D5G/stock")"
  echo "modemboost: $([ -f $MB/applied ] && echo "on ($(cat $MB/applied))" || echo off)$([ -d $MB/stock ] && [ -n "$(ls -A $MB/stock 2>/dev/null)" ] && echo "; stock backup in $MB/stock")"
  echo "nocpthrot: $(nocpthrot_on && echo "on (dev.sdhms.mstc_disable=1)" || echo off)"
  echo "txboost:  $([ -f $TB/applied ] && echo "on ($(cat $TB/applied))" || echo off)$([ -f $TB/stock/rtsar_config ] && echo "; stock backup in $TB/stock")"
  echo "lteprio:  $([ -f $LP/applied ] && echo "on ($(cat $LP/applied))" || echo "off (target [$(lp_bands)], -$(lp_thresh) dBm)")$([ -d $LP/stock ] && [ -n "$(ls -A $LP/stock 2>/dev/null)" ] && echo "; stock backup in $LP/stock")"
  echo "roccet:   $(roccet_on && echo "on ($(roccet_cc), qdisc $(roccet_qdisc))" || echo "off ($(roccet_cc), qdisc $(roccet_qdisc))")"
  echo "hideksu:  $(hideksu_on && echo "on (services.jar patched)" || { bound $KSUJAR && echo "bound, waiting for restart" || echo off; }); mounts $(hidemnt_running && echo "hidden" || echo "visible")"
  echo "chargewatts: $(if cw_on; then echo "lock screen on, AOD $(cw_aod_on && echo on || echo off)"; else echo off; fi)"
  echo "btoffload: $(bt_on && echo "on ($(getprop $BT_PROP))" || echo "off ($(getprop $BT_PROP))")"
  echo "noleaudio: $(lea_on && echo "on (LE Audio and Auracast profiles off)" || echo off)"
  echo "lmkfix:   $(lmk_on && echo on || echo off) (ratio $(lmk_eff), swappiness $(lmk_swap))"
  echo "nosecure: $(nsec_on && echo on || echo off)"
  echo "netspeed: $(ns_on && echo on || echo off) ($NS_KEY=$(settings get system $NS_KEY 2>/dev/null))"
  echo "volmonfix: $(volmon_on && echo on || echo off) ($VM_KEY=$(settings get global $VM_KEY 2>/dev/null))"
  echo "battery:  auth IC $(mounted /sys/class/power_supply tmpfs && echo presented || echo off), EU flag $(grep -q '<SEC_FLOATING_FEATURE_SETTINGS_ENABLE_EU_BATTERY_REGULATORY>TRUE<' $FF 2>/dev/null && echo on || echo off)"
  echo "wearretry: $(wr_live && echo on || echo off)"
  echo "features: $(is_on features && echo on || echo off)"
  ;;

cleanup)
  n=0
  until [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] &&
    pm path android >/dev/null 2>&1; do n=$((n + 1)); [ $n -gt 4320 ] && exit 1; sleep 5; done
  say() { /system/bin/log -t s25tweaks "cleanup: $*" 2>/dev/null; echo "$*"; }
  [ -s $HIST ] && : > $REMOVED
  rm -f $QK
  [ -x $SQ ] && sh "$0" unflag >/dev/null 2>&1 && say "Play services flag overrides removed"
  rm -f $CW_STEPS
  MODEM_DIRTY=0
  if [ -f $D5G/applied ] || [ -f $D5G/stock/global_defines.xml ]; then
    mkdir -p $R; : > $L
    if dual5g_restore; then say "dual5g: stock modem file restored"
    else say "dual5g: COULD NOT restore modem file; backup in $D5G_SD"; cp -r $D5G $D5G_SD/state 2>/dev/null; fi
  fi
  if [ -f $MB/applied ] || [ -d $MB/stock ]; then
    mkdir -p $R; [ -f $L ] || : > $L
    if modemboost_restore; then say "modemboost: stock modem EFS files restored"
    else say "modemboost: COULD NOT restore modem EFS files; backup in $MB_SD"; cp -r $MB $MB_SD/state 2>/dev/null; fi
  fi
  if [ -f $TB/applied ] || [ -f $TB/stock/rtsar_config ]; then
    mkdir -p $R; [ -f $L ] || : > $L
    if txboost_restore; then say "txboost: stock rtsar_config restored"
    else say "txboost: COULD NOT restore rtsar_config; backup in $TB_SD"; cp -r $TB $TB_SD/state 2>/dev/null; fi
  fi
  if [ -f $LP/applied ] || [ -d $LP/stock ]; then
    mkdir -p $R; [ -f $L ] || : > $L
    if lteprio_restore; then say "lteprio: stock LTE band priority restored"
    else say "lteprio: COULD NOT restore LTE band priority; backup in $LP_SD"; cp -r $LP $LP_SD/state 2>/dev/null; fi
  fi
  [ "$MODEM_DIRTY" = 1 ] && modem_restart
  nocpthrot_off && say "nocpthrot: SDHMS modem throttling restored"
  roccet_off && say "roccet: stock TCP congestion control restored"
  hotspot5g_off && say "hotspot5g: Wi-Fi country override cleared"
  lmk_off && say "lmkfix: lmkd swap ratio restored"
  btoffload_off && say "btoffload: stock Bluetooth A2DP offload restored"
  noleaudio_off && { bt_restart >/dev/null 2>&1 || true; say "noleaudio: stock LE Audio and Auracast profiles restored"; }
  ns_off && say "netspeed: network_speed restored"
  volmon_off && say "volmonfix: volume_monitor restored"
  rm -f /dev/s25tweaks_efstool /dev/s25tweaks_sqlite3
  cd /
  rm -rf $V
  say "done; next reboot removes remaining mounts"
  case "$0" in /dev/*) rm -f "$0" ;; esac
  exit 0
  ;;

report)
  to_root_cgroup
  phone_facts
  mkdir -p /sdcard/Download
  out=/sdcard/Download/s25-ultra-tweaks-report-$(date +%Y%m%d-%H%M%S).txt
  ver() { dumpsys package $1 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2; }
  sec() { printf '\n===== %s =====\n' "$1"; }
  sn=$(getprop ro.serialno)
  {
    echo "s25-ultra-tweaks report, $(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "module $(mod_ver)"
    sec phone
    echo "model $model, firmware $build, CSC $csc, Android $(getprop ro.build.version.release) (One UI $(o=$(getprop ro.build.version.oneui); echo $((o / 10000)).$((o / 100 % 100)))), patch $(getprop ro.build.version.security_patch)"
    echo "kernel $(uname -r)"
    echo "root: $(/data/adb/ksud -V 2>/dev/null || echo "no ksud"), SELinux $(getenforce)"
    echo "apps: GMS $(ver com.google.android.gms) ($gms), AOD $(ver $AOD_PKG)"
    echo "SIM operator $(getprop gsm.sim.operator.numeric | cut -d, -f1), free on /data $(df -h /data | awk 'NR == 2 {print $4}')"
    sec "tweaks (probe)"
    sh $D/tweaks.sh probe | tr '{' '\n' | grep '"id"'
    sec status
    sh $D/tweaks.sh status
    sec wifi
    cmd wifi get-country-code 2>/dev/null
    dumpsys wifi 2>/dev/null | grep -E 'mOverrideCountryCode|mDriverCountryCode|config_wifiStaDynamicCountryCodeUpdateSupported' | head -n 10
    dumpsys sem_wifi 2>/dev/null | grep -E '6g_Country|band|SupportedChannelList' | head -n 20
    sec mounts
    awk '$4 ~ /s25tweaks/ || $10 ~ /s25tweaks/ {print "  " $5 " <- " $4 " (" $9 ")"}' /proc/self/mountinfo | sort -u | head -n 80
    sec "manifest"
    cat $MF 2>/dev/null
    sec "apply history"
    tail -n 150 $HIST 2>/dev/null | cut -c1-220
    sec "tweaks.log"
    cat $L 2>/dev/null
    sec "boot.log"
    tail -n 60 $V/boot.log 2>/dev/null
    sec "recent crashes"
    logcat -d -b crash 2>/dev/null | tail -n 120 | cut -c1-300
    sec "kernel log (last 40 relevant)"
    klog | grep -iE 's25tweaks|kiwi_v2|cnss|wlan|remoteproc|sec_auth' | tail -n 40 | cut -c1-220
  } 2>&1 | scrub > $out
  [ -s "$out" ] || { echo "couldn't write report to $out" >&2; exit 1; }
  echo "$out"
  ;;

dual5g-restore)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $R
  L=$R/dual5g-restore.log
  : > $L
  rm -f $QK
  MODEM_DIRTY=0
  dual5g_restore
  rc=$?
  [ $rc = 0 ] && [ "$MODEM_DIRTY" = 1 ] && { modem_restart || rc=1; }
  cat $L
  cat $L >> $V/tweaks.log
  exit $rc
  ;;

modemboost-restore)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $R
  L=$R/modemboost-restore.log
  : > $L
  rm -f $QK
  MODEM_DIRTY=0
  modemboost_restore
  rc=$?
  [ $rc = 0 ] && [ "$MODEM_DIRTY" = 1 ] && { modem_restart || rc=1; }
  cat $L
  cat $L >> $V/tweaks.log
  exit $rc
  ;;

txboost-restore)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $R
  L=$R/txboost-restore.log
  : > $L
  rm -f $QK
  MODEM_DIRTY=0
  txboost_restore
  rc=$?
  [ $rc = 0 ] && [ "$MODEM_DIRTY" = 1 ] && { modem_restart || rc=1; }
  cat $L
  cat $L >> $V/tweaks.log
  exit $rc
  ;;

lteprio-restore)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $R
  L=$R/lteprio-restore.log
  : > $L
  rm -f $QK
  MODEM_DIRTY=0
  lteprio_restore
  rc=$?
  [ $rc = 0 ] && [ "$MODEM_DIRTY" = 1 ] && { modem_restart || rc=1; }
  cat $L
  cat $L >> $V/tweaks.log
  exit $rc
  ;;

lteprio-set)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $V
  case "$2" in
    bands)
      val=$(printf '%s' "$3" | tr ',\t\r\n' '    ' | tr -s ' ' | sed 's/^ //; s/ $//')
      out=""
      cnt=0
      for b in $val; do
        case "$b" in
          ''|*[!0-9]*) echo "invalid band '$b': use LTE band numbers 1-256 (e.g. 7 3 8 20)" >&2; exit 2 ;;
        esac
        [ "$b" -ge 1 ] && [ "$b" -le 256 ] || { echo "band '$b' out of range (1-256)" >&2; exit 2; }
        case " $out " in *" $b "*) continue ;; esac
        out="$out${out:+ }$b"
        cnt=$((cnt + 1))
      done
      [ "$cnt" -ge 1 ] && [ "$cnt" -le 16 ] || { echo "need 1 to 16 LTE bands (e.g. 7 3 8 20)" >&2; exit 2; }
      echo "$out" > $LP_BANDS_FILE
      rm -f $QK
      echo "$out"
      ;;
    thresh)
      val=$(printf '%s' "$3" | tr -d ' \t\r\n' | sed 's/^-//')
      case "$val" in
        ''|*[!0-9]*) echo "invalid threshold: use dBm magnitude 80-140 (e.g. 125 or -125)" >&2; exit 2 ;;
      esac
      [ "$val" -ge 80 ] && [ "$val" -le 140 ] || { echo "threshold out of range (80-140 dBm)" >&2; exit 2; }
      echo "$val" > $LP_THRESH_FILE
      rm -f $QK
      echo "$val"
      ;;
    *)
      echo "usage: tweaks.sh lteprio-set bands \"<b1 b2 ...>\" | thresh <80..140>" >&2
      exit 2
      ;;
  esac
  ;;

unflag)
  G=/data/data/com.google.android.gms
  DB=$G/databases/phenotype.db
  W=$R/gms
  [ -x $SQ ] || { echo "files/sqlite3 missing" >&2; exit 1; }
  [ -f $DB ] || { echo "Play services database not found" >&2; exit 1; }
  rm -rf $W
  mkdir -p $W
  am force-stop com.google.android.gms
  cp $DB $W/p.db
  [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
  $SQ $W/p.db "DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE name='$WR_FLAG' AND account_id=0);
    DELETE FROM flag_overrides WHERE name='$WR_FLAG' AND account_id=0; PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null
  am force-stop com.google.android.gms
  cat $W/p.db > $DB && rm -f $DB-wal $DB-shm
  sync
  rm -rf $W
  rm -f $WR_MARK $QK
  wr_live && cp $WR_SNAP $R/wr.pb && pb_drop_flag $R/wr.pb $WR_FLAG && cat $R/wr.pb > $WR_SNAP
  rm -f $R/wr.pb
  echo "Play services flag overrides removed"
  ;;

hotspot5g-set)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $V
  case "$2" in
    freq)
      val=$(printf '%s' "$3" | tr -s ' \t\r\n' ' ' | sed 's/^ //; s/ $//')
      case "$val" in
        stock|off|'')
          echo "stock" > $H5_FL_FILE
          bound $H5_HOSTAPD && setprop $H5_PROP ""
          echo "stock"
          ;;
        *[!0-9\ -]*)
          echo "invalid freqlist: use MHz ranges/list (e.g. 5180-5240) or a 5 GHz channel (e.g. 36)" >&2
          exit 2
          ;;
        *[0-9]*)
          [ ${#val} -le 80 ] || { echo "freqlist too long (max 80 chars)" >&2; exit 2; }
          echo "$val" > $H5_FL_FILE
          bound $H5_HOSTAPD && setprop $H5_PROP "$val"
          echo "$val"
          ;;
        *)
          echo "invalid freqlist" >&2
          exit 2
          ;;
      esac
      ;;
    cc)
      val=$(printf '%s' "$3" | tr '[:lower:]' '[:upper:]' | tr -d ' \t\r\n')
      case "$val" in
        [A-Z][A-Z]) echo "$val" > $H5_CC_FILE; echo "$val" ;;
        *) echo "invalid country code (need 2 letters, e.g. SG)" >&2; exit 2 ;;
      esac
      ;;
    *)
      echo "usage: tweaks.sh hotspot5g-set freq <val>|cc <CC>" >&2
      exit 2
      ;;
  esac
  ;;

autostart)
  case "$2" in
    on) rm -f $V/boot.skip $V/boot.pending; touch $V/autostart; echo "autostart on: saved tweaks ($(cat $V/choices 2>/dev/null)) re-apply at boot" ;;
    off) rm -f $V/autostart $V/boot.pending $V/boot.skip; echo "autostart off" ;;
    *) [ -f $V/autostart ] && echo "autostart on" || echo "autostart off" ;;
  esac
  ;;

boot)
  B=$V/boot.log
  blog() { echo "$(date '+%F %T') $*" >> $B; }
  note() { cmd notification post -S bigtext -t "S25 tweaks" s25tweaks "$1" >/dev/null 2>&1; }
  t=$(cat $V/choices 2>/dev/null)
  t=$(echo $t)
  [ -n "$t" ] || exit 0
  [ -f $V/autostart ] || exit 0
  mkdir /dev/s25tweaks_boot.lock 2>/dev/null || exit 0
  to_root_cgroup
  n=600
  until [ "$(getprop sys.boot_completed)" = 1 ]; do n=$((n - 1)); [ $n = 0 ] && break; sleep 1; done
  sleep 20
  why=""
  [ -f $V/boot.pending ] && why="the last automatic apply didn't finish"
  [ -f $V/boot.skip ] && why=$(cat $V/boot.skip)
  if [ -n "$why" ]; then
    rm -f $V/boot.pending $V/boot.skip
    blog "skipped: $why"
    note "Tweaks not applied at boot: $why. Apply from WebUI or reboot to retry."
    exit 0
  fi
  [ -f /dev/s25tweaks_applied ] && { blog "skipped: already applied in this boot"; exit 0; }
  touch $V/boot.pending
  sync
  blog "applying: $t"
  S25T_BOOT=1 sh $D/tweaks.sh apply "$t"
  rc=$?
  rm -f $V/boot.pending
  [ $rc = 3 ] && { blog "skipped: another apply was already running"; exit 0; }
  if [ "$(grep -E '^[0-9.]+ (DONE$|FAILED:)' $L | tail -n 1 | cut -d' ' -f2)" = DONE ]; then
    blog "done"
    t=$(cat $V/choices 2>/dev/null)
    note "Applied: ${t:-none}"
  else
    f=$(grep FAILED $L | tail -1 | cut -d' ' -f2-)
    blog "failed: $f"
    note "Applying tweaks failed: $f. Log: $L"
  fi
  ;;

*)
  echo "usage: tweaks.sh start|apply \"<tweaks>\" [full] | probe | status | report | unflag | dual5g-restore | modemboost-restore | txboost-restore | lteprio-restore | hotspot5g-set freq|cc <val> | lteprio-set bands|thresh <val> | autostart on|off"
  exit 2
  ;;
esac
