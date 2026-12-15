# s25-ultra-tweaks

KernelSU module with WebUI for Samsung Galaxy S25 Ultra (`SM-S938*`, One UI 9 / Android 17).
Offline all-in-one bundle: static `aarch64` native helpers (`hidemnt`, `omcdec`, `efstool`, `rtsarpatch`, `sqlite3`, `zstd`) and compact `zstd --patch-from` binary deltas are packaged inside the module zip with zero runtime downloads.

Based on and adapted from [dtechterminal/s23-ultra-tweaks](https://github.com/dtechterminal/s23-ultra-tweaks) (GPL-2.0).

## Install

Download `s25-ultra-tweaks-vX.Y.Z.zip` from [Releases](https://github.com/ElXreno/s25-ultra-tweaks/releases/latest), install it in KernelSU Manager, open the module WebUI, pick the desired tweaks, and tap **Apply**. KernelSU tracks updates via `updateJson` in the release assets.

## Bundled binary payloads

The release archive includes prebuilt `zstd --patch-from` deltas for `hideksu`, `chargewatts`, `hostapd`, and `btoffload` on:

- `S938BXXUCDZIF` (built-in AOD `8.9.65.90`)
- `S938BXXUDDZJB` (built-in AOD `8.9.65.90`; `hostapd` matches `S938BXXUCDZIF`)
- Galaxy Store AOD `8.9.67.3`

All other tweaks work without firmware-specific binary payloads.

## Warning

- `dual5g`, `modemboost`, and `txboost` modify modem EFS directly. Original files are backed up automatically to `/data/adb/s25tweaks/` and `/sdcard/Download/s25tweaks-modem-backup/`. If needed, restore from the WebUI (or `tweaks.sh *-restore`), or reset modem config via `*#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD`.
- `txboost` raises non-head (`DSI0`) Smart Transmit uplink `Plimit` to `23.0 dBm`, and `nocpthrot` disables SDHMS modem thermal/idle throttling. Both increase radio power, heat, and battery use; use at your own risk and in compliance with local regulations.

## Features (19 tweaks)

### Connectivity & Carrier
- `hotspot5g`: Forces Wi-Fi regulatory country code (`SG` by default; override via `/data/adb/s25tweaks/hotspot5g-cc`), enables dynamic STA country update, and bind-mounts a `hostapd` binary patch (`zstd --patch-from`) so 5 GHz Mobile Hotspot uses a configurable frequency list with survey-based ACS (default `5180-5240` = ch 36-48 on 80 MHz, visible to clients in BY/EU/US) or a fixed 5 GHz channel (configurable in WebUI or `/data/adb/s25tweaks/hotspot5g-freqlist`) instead of Samsung's hardcoded ch 149. 2.4 GHz and 6 GHz stay untouched.
- `hotspot6g`: Enables the 6 GHz band toggle in Mobile Hotspot on CSCs outside Samsung's 6 GHz region list (`vendor.wifiap.6gbandcountry=1`) without altering sales code.
- `callrec`: Unlocks Samsung native call recording (including held calls) via decoded carrier `cscfeature.xml` bind mount.
- `nronly`: Adds `LTE only` and `5G only` (SA) to Network mode for both SIMs.
- `dual5g`: Enables Dual SIM 5G (5G+5G DSDS) by adding active SIM MCCs to Qualcomm policyman `msim_plmns` in modem EFS (automatic stock backup to `/data/adb/s25tweaks/dual5g/stock` and `/sdcard/Download/s25tweaks-modem-backup`).
- `modemboost`: Removes carrier LTE/5G CA prune files (`prune_ca_combos*`, `cap_prune*`), clears `/mdb/` per-PLMN CA/feature restrictions (`plmn2cacombos_*.mdb`, `plmn2features*.mdb`, unlocking 3GPP Rel-16, EN-DC, DL 1024QAM, ROHC, and UDC), unlocks LTE RRC feature masks (`lte_feature_enable* = 0xFF`, `lte_feature_disable* = 0x00`), disables PRx-only weak-signal cell search (`srch_prx_only_thresh`), enables `nr5g_full_voice_support`, appends active SIM MCC wildcards (`<MCC>-FF`) to `sa_plmn_permit_list*` and `ss_vonr_allowed_list*`, and sets `evs_channel_aware_receive=2` in `imsservice` shared prefs (automatic stock backup to `/data/adb/s25tweaks/modemboost/stock` and `/sdcard/Download/s25tweaks-modem-backup/modemboost`, single modem restart shared with `dual5g`, auto-reapplies after firmware updates or SIM country changes). Leaves RF calibration and SAR `Plimit` untouched.
- `nocpthrot`: Disables Samsung SDHMS modem thermal/idle throttling (`CpLowMode`, `SCellDrop`, `LteCCDrop`, `CP TM Off`) via SDHMS's built-in flag files (`sdhms_cp_low_mode_disable`, `sdhms_lte_fallback_disable`) and restarts `com.sec.android.sdhms` without restarting Android (`dev.sdhms.mstc_disable=1`). Separate toggle so it can be turned off when battery life or heat matters more.
- `txboost`: Patches Qualcomm Smart Transmit `/nv/item_files/mcs/lmtsmgr/sar/rtsar/rtsar_config` (`STX2` zlib + Protobuf) using bundled `rtsarpatch`, raising only `DSI0` (non-head) mid/high-band LTE (`120..168`) and NR5G (`182..226`) `Plimit` values below `23.0 dBm` to `23.0 dBm` (3GPP Class 3 ceiling). Leaves `DSI1` (head), `DSI127` (fallback), low bands, GSM/WCDMA, and Wi-Fi/BT untouched; automatic stock backup to `/data/adb/s25tweaks/txboost/stock` and `/sdcard/Download/s25tweaks-modem-backup/txboost`, shared single modem restart with other EFS tweaks, auto-refreshes after firmware updates.

### System
- `hideksu`: Patches `services.jar` (`zstd --patch-from` delta + ART `speed-profile` odex cache) to hide `me.weishu.kernelsu`, plus runs `hidemnt` to detach module mounts in user-installed apps' mount namespaces.
- `chargewatts`: Displays real-time charging power in watts (microamp-corrected for S25U) and throttling reason on lock screen, charging notification, and Always On Display (built-in and Galaxy Store AOD), with automatic SystemUI crash-loop rollback.
- `btoffload`: Enables Qualcomm ADSP hardware A2DP offload for LDAC (96 kHz/32-bit with hardware ABR) and AAC by setting `persist.bluetooth.samsung.a2dp_offload.cap=sbc-aac-aptx-ldac-ssc-hifi` and bind-mounting a minimal `Bluetooth.apk` patch (`zstd --patch-from`, automatic rollback on crash) that removes Samsung's Java-side LDAC/AAC offload blocks while preserving Multi Sound, Dual Audio, Spatial Audio, and SSC UHQ fallbacks.
- `noleaudio`: Disables Bluetooth LE Audio and Auracast profiles (`bluetooth.profile.bap.*`, `csip.set_coordinator`, `hap.client`, `mcp.server`, `ccp.server`, `vcp.controller`, `persist.bluetooth.samsung.leaudio.livecast`) via `resetprop` and restarts Bluetooth, eliminating the 24/7 background LE Audio scan (`0x184e`/`0x1853`) while keeping classic A2DP/LDAC, HFP, HID, GATT, and Wear OS watches intact.
- `lmkfix`: Sets `ro.lmk.swap_compression_ratio=3` (reloading `lmkd`) and `sys.sysctl.swappiness=60` (kernel MGLRU default instead of Samsung's `100`) to prevent premature background app kills and excessive zram churn.
- `nosecure`: Enables WindowManager `mDisableSecureWindows` at runtime for screenshots/recording in `FLAG_SECURE` apps.
- `netspeed`: Enables Samsung's status bar network speed indicator.
- `volmonfix`: Sets `Settings.Global.volume_monitor=0` to prevent `audioserver` file-descriptor leaks.

### Battery & Extras
- `battery`: Enables `SETTINGS_ENABLE_EU_BATTERY_REGULATORY` and mounts `/sys/class/power_supply/sec_auth` from `/efs/FactoryApp` so Battery information displays health, cycle count, and first use date.
- `wearretry`: Sets Play services `enable_off_retry_strategy` using bundled `sqlite3` to stop wake-loop drain when a Wear OS watch is out of range.
- `features`: Enables VoIP louder voice (`AUDIO_SUPPORT_VOIP_SOUND_LOUDER`) and Scheduled auto power on/off (`SETTINGS_SUPPORT_AUTO_POWER_ON_OFF`).

## Build (Nix)

1. Build static `aarch64` helper binaries (`hidemnt`, `omcdec`, `efstool`, `rtsarpatch`, `sqlite3`, `zstd`):
   ```sh
   nix build .#native-tools
   ```
2. Build per-firmware delta payloads inside `nix develop` (from stock files pulled off the target build):
   ```sh
   nix develop -c tools/hideksupatch.sh /path/to/services.jar out/payloads/hideksu S938BXXUCDZIF
   nix develop -c tools/chargewatts/build.sh systemui /path/to/SystemUI.apk out/payloads/chargewatts S938BXXUCDZIF
   nix develop -c tools/chargewatts/build.sh aod /path/to/AODService_v80.apk out/payloads/chargewatts S938BXXUCDZIF-8.9.65.90
   nix develop -c tools/btoffload/build.sh /path/to/Bluetooth.apk out/payloads/btoffload S938BXXUCDZIF
   nix develop -c python3 tools/hostapdpatch.py /path/to/hostapd S938BXXUCDZIF out/payloads/hostapd
   ```
3. Build the KernelSU module zip (version and `versionCode` are generated from `version.txt`):
   ```sh
   module/build.sh
   ```
   Output: `out/s25-ultra-tweaks-vX.Y.Z.zip`.

### Downloading stock firmware (`tools/fusdl.go`)

`tools/fusdl.go` is a standalone zero-dependency Go CLI for Samsung FUS Smart 2.0 (no IMEI required) that lists ZIP entries and stream-extracts members such as `super.img.lz4` directly from `AP_*.tar.md5` using parallel HTTP Range requests:

```sh
go run tools/fusdl.go -model SM-S938B -region EUX \
  -version S938BXXUDDZJB/S938BOXMDDZJB/S938BXXUDDZJB/S938BXXUDDZJB -list

go run tools/fusdl.go -model SM-S938B -region EUX \
  -version S938BXXUDDZJB/S938BOXMDDZJB/S938BXXUDDZJB/S938BXXUDDZJB \
  -zip-member AP_ -tar-member super.img.lz4 -workers 16 -chunk-mb 8 -out super.img.lz4
```

### Releases and binary payload storage

`release-please` bumps `version.txt` and `CHANGELOG.md` from Conventional Commits, creates a draft release, builds `native-tools` with Nix, fetches and verifies `payloads.tar` against `payloads.sha256` from the rolling `payloads` prerelease, uploads the module zip, `SHA256SUMS`, and `update.json`, and publishes the release.

After adding new `.zstp`/`.row` payloads to `out/payloads/`:

```sh
(cd out/payloads && find . -type f \( -name '*.zstp' -o -name '*.row' \) | sed 's|^\./||' | LC_ALL=C sort | xargs sha256sum) > payloads.sha256
(cd out/payloads && find . -type f \( -name '*.zstp' -o -name '*.row' \) | sed 's|^\./||' | LC_ALL=C sort | tar --sort=name --mtime='UTC 2026-01-01' --owner=0 --group=0 --numeric-owner -cf ../payloads.tar -T -)
gh release upload payloads out/payloads.tar --clobber
```

Commit the updated `payloads.sha256` to `main` (e.g. `feat(payloads): add S938BXXU...`).

## License

GPL-2.0. See [LICENSE](LICENSE).
