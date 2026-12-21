# s25-ultra-tweaks

Offline KernelSU module with a Material 3 WebUI for **Samsung Galaxy S25 Ultra** (`SM-S938*`, `SC-52F`, `SCG32`) on **One UI 9 / Android 17**.

Static `aarch64` native helpers (`hidemnt`, `omcdec`, `efstool`, `rtsarpatch`, `roccetctl`, `sqlite3`, `zstd`) and compact `zstd --patch-from` binary deltas are bundled directly inside the module zip - zero runtime downloads, SELinux stays enforcing, and every change is backed up and reversible.

Based on and adapted from [dtechterminal/s23-ultra-tweaks](https://github.com/dtechterminal/s23-ultra-tweaks) (GPL-2.0).

<p align="center">
  <img src="docs/webui-dark.png" width="260" alt="WebUI dark theme" />
  <img src="docs/webui-apply.png" width="260" alt="WebUI apply progress" />
  <img src="docs/webui-light.png" width="260" alt="WebUI light theme" />
</p>

## Requirements

- Samsung Galaxy S25 Ultra (`SM-S938*`, `SC-52F`, or `SCG32`) with unlocked bootloader
- One UI 9 / Android 17 (firmware-independent tweaks also work on other builds of the same line)
- **KernelSU** (or compatible manager with WebUI support and `resetprop` at `/data/adb/ksu/bin/resetprop`)

## Install

1. Download `s25-ultra-tweaks-vX.Y.Z.zip` from [Releases](https://github.com/ElXreno/s25-ultra-tweaks/releases/latest) (verify against `SHA256SUMS` if desired).
2. Flash the zip in KernelSU Manager (uses `skip_mount`, so nothing is altered until you apply).
3. Open **Modules > S25 Ultra Tweaks > WebUI**, pick the tweaks you want, and tap **Apply**.
4. Optionally enable **Turn features back on after a restart** under **More options** to re-apply saved picks automatically after boot.

KernelSU picks up new releases automatically via `updateJson`.

## Supported firmware for binary patches

Four tweaks (`hideksu`, `chargewatts`, `btoffload`, and the 5 GHz channel override of `hotspot5g`) apply prebuilt `zstd --patch-from` binary deltas to stock files. The other 17 tweaks have no firmware-specific binary dependency.

| Firmware / Component | `hideksu` | `chargewatts` | `btoffload` | `hotspot5g` (`hostapd`) |
|---|:---:|:---:|:---:|:---:|
| `S938BXXUCDZIF` (stock AOD `8.9.65.90`) | Yes | Yes | Yes | Yes |
| `S938BXXUDDZJB` (stock AOD `8.9.65.90`) | Yes | Yes | Yes | Yes (same hash) |
| Galaxy Store AOD `8.9.67.3` | - | AOD | - | - |

On an unlisted firmware, those four rows appear greyed out with the stock file MD5, while everything else remains usable. To request a new build, open an issue with the PDA version and CSC (no APK uploads needed).

## Features (21 tweaks)

| ID | Category | What it does | Restart | Persistence | Binary delta |
|---|---|---|---|---|---|
| `hotspot5g` | Connectivity | Unlocks 5/6 GHz hotspot country and configurable 5 GHz channel/freqlist (default `5180-5240`, ch 36-48) | None | Per boot | `hostapd` (optional) |
| `hotspot6g` | Connectivity | Unlocks the 6 GHz band toggle in Mobile Hotspot without changing CSC | Android | Per boot | No |
| `callrec` | Connectivity | Enables Samsung native call recording (including held calls) | Android | Per boot | No |
| `nronly` | Connectivity | Adds `LTE only` and `5G only` (SA) to Network mode for both SIMs | Android | Per boot | No |
| `dual5g` | Connectivity | Enables Dual SIM 5G (5G+5G DSDS) in Qualcomm `policyman` | Modem (~15 s) | Until un-picked | No |
| `modemboost` | Connectivity | Removes CA/MDB pruning, unlocks Rel-16/SA/VoNR allowlists, multi-antenna search, and EVS FEC | Modem (~15 s) | Until un-picked | No |
| `nocpthrot` | Connectivity | Disables Samsung SDHMS modem thermal/idle throttling (`CP TM Off`) | SDHMS only | Until un-picked | No |
| `txboost` | Connectivity | Raises non-head (`DSI0`) Smart Transmit LTE/NR `Plimit` to `23.0 dBm` | Modem (~15 s) | Until un-picked | No |
| `lteprio` | Connectivity | Prioritizes configured LTE bands (default `B7 > B3 > B8 > B20`) during scan down to `-125 dBm` without locking bands | Modem (~15 s) | Until un-picked | No |
| `roccet` | Connectivity | Loads Linux 7.4 TCP ROCCET congestion control via eBPF `struct_ops` and sets `default_qdisc=fq` | None | Per boot | No |
| `hideksu` | System | Hides KernelSU manager (`services.jar`) and detaches module mounts (`hidemnt`) | Android | Per boot | `services.jar` |
| `chargewatts` | System | Shows live charging speed in watts and throttling reason on lock screen, AOD, and notification | SystemUI (~3 s) | Per boot | `SystemUI`, `AOD` |
| `btoffload` | System | Routes LDAC (96 kHz/32-bit, ABR) and AAC through Qualcomm ADSP hardware offload | Bluetooth (~2 s) | Per boot | `Bluetooth.apk` |
| `noleaudio` | System | Disables LE Audio and Auracast profiles to stop constant background BLE scanning | Bluetooth (~2 s) | Per boot | No |
| `lmkfix` | System | Sets `ro.lmk.swap_compression_ratio=3` and `vm.swappiness=60` | `lmkd` reload | Per boot | No |
| `nosecure` | System | Allows screenshots, screen recording, and Circle to Search in `FLAG_SECURE` apps | None | Per boot | No |
| `netspeed` | System | Enables the built-in status bar network speed indicator | None | Per boot | No |
| `volmonfix` | System | Disables `volume_monitor` to stop `audioserver` file-descriptor leaks | None | Per boot | No |
| `battery` | Battery | Enables battery health, cycle count, and first-use date in Settings | Android | Per boot | No |
| `wearretry` | Battery | Enables Play services `enable_off_retry_strategy` for out-of-range Wear OS watches | GMS | Until un-picked | No |
| `features` | Battery | Enables VoIP louder voice and Scheduled auto power on/off | Android | Per boot | No |

<details>
<summary>Technical details per tweak</summary>

### Connectivity & Carrier
- **`hotspot5g`**: Forces Wi-Fi regulatory country code (`SG` by default; override via `/data/adb/s25tweaks/hotspot5g-cc`), enables dynamic STA country update, and bind-mounts a minimal `hostapd` patch so 5 GHz SoftAp reads `vendor.wifiap.5g_freqlist` (saved in `/data/adb/s25tweaks/hotspot5g-freqlist`, configurable in WebUI). Supports survey-based ACS over a frequency list (default `5180-5240` = ch 36-48 on 80 MHz) or a fixed 5 GHz channel (36-177). 2.4 GHz and 6 GHz stay untouched.
- **`hotspot6g`**: Sets `vendor.wifiap.6gbandcountry=1` via `resetprop` so the 6 GHz band appears on CSCs outside Samsung's 6 GHz list without touching sales code or Samsung Wallet.
- **`callrec`**: Decodes carrier `cscfeature.xml` with `omcdec`, adds `RecordingAllowed` and `SupportVoiceRecordingDuringHoldCall`, and bind-mounts the result (`Phone > Settings > Record calls`).
- **`nronly`**: Edits decoded `customer_carrier_feature.json` to add `_Add5gOnly` and `LTEONLY` for both SIMs.
- **`dual5g`**: Appends active SIM MCCs to `/policyman/global_defines.xml` (`msim_plmns`) in modem EFS via `efstool`.
- **`modemboost`**: Removes `prune_ca_combos*`/`cap_prune*`, clears `/mdb/` `plmn2cacombos_*.mdb` and `plmn2features*.mdb` (unlocking 3GPP Rel-16, EN-DC, DL 1024QAM, ROHC, and UDC), sets `lte_feature_enable*=0xFF` and `lte_feature_disable*=0x00`, disables PRx-only search (`srch_prx_only_thresh`), enables `nr5g_full_voice_support`, appends active SIM MCCs to `sa_plmn_permit_list*` and `ss_vonr_allowed_list*`, and sets `evs_channel_aware_receive=2` in `imsservice` shared prefs. Leaves RF calibration and SAR `Plimit` untouched.
- **`nocpthrot`**: Creates `/data/data/com.sec.android.sdhms/sdhms_cp_low_mode_disable` and `sdhms_lte_fallback_disable` and restarts `com.sec.android.sdhms` (verifies `dev.sdhms.mstc_disable=1`).
- **`txboost`**: Patches `/nv/item_files/mcs/lmtsmgr/sar/rtsar/rtsar_config` (`STX2` zlib + Protobuf) using `rtsarpatch`, raising only `DSI0` (non-head) mid/high-band LTE (`120..168`) and NR5G (`182..226`) `Plimit` entries below `23.0 dBm` to `23.0 dBm` (3GPP Class 3 ceiling). Leaves `DSI1` (head), `DSI127` (fallback), low bands, GSM/WCDMA, and Wi-Fi/BT untouched. Auto-refreshes after firmware updates.
- **`lteprio`**: Writes configurable `uint16 LE` LTE band order (default `7 3 8 20`, saved in `/data/adb/s25tweaks/lteprio-bands`) to `/nv/item_files/modem/lte/rrc/efs/band_priority_list_v2` (and `_Subscription01`) and enables LFS scan reordering via `/nv/item_files/modem/lte/rrc/efs/lfs_sort_per_band_prio` (and `_Subscription01`, 4-byte struct with configurable RSRP threshold magnitude in `/data/adb/s25tweaks/lteprio-thresh`, default `125` = `-125 dBm`). Keeps all LTE bands and CA enabled everywhere while preferring cleaner high-capacity bands over interference-heavy ones on scan/recovery.
- **`roccet`**: Loads a CO-RE eBPF `struct_ops` port of Linux 7.4 `net/ipv4/tcp_roccet.c` (`LAUNCH` slow start, `ORBITER` RTT + ACK-rate congestion avoidance, 5 s min-RTT probing, 100% CA pacing, and ECN drain) pinned at `/sys/fs/bpf/s25tweaks_roccet` via bundled `roccetctl` (no kernel module or background daemon). Sets `net.core.default_qdisc=fq` (re-applying `fq` to active `rmnet_ipa*`, `rmnet_data*`, and `wlan*` queues via `tc`) and `net.ipv4.tcp_congestion_control=roccet`, saving the original values for rollback.

### System
- **`hideksu`**: Bind-mounts a patched `services.jar` (ART `speed-profile` compiled and cached with `dex2oat64`) that hides `me.weishu.kernelsu`, plus runs the native `hidemnt` daemon to detach module mounts inside user-installed apps' mount namespaces.
- **`chargewatts`**: Bind-mounts patched `SystemUI.apk` and `AODService_v80.apk` (with automatic SystemUI crash-loop rollback) showing live microamp-corrected watts and throttling reason.
- **`btoffload`**: Sets `persist.bluetooth.samsung.a2dp_offload.cap=sbc-aac-aptx-ldac-ssc-hifi` via `resetprop` and bind-mounts a patched `Bluetooth.apk` (preserving the stock APK signing block, with automatic rollback on crash) that removes Samsung's Java-side LDAC/AAC offload blocks while keeping Multi Sound, Dual Audio, Spatial Audio, and SSC UHQ fallbacks intact.
- **`noleaudio`**: Sets `bluetooth.profile.bap.*`, `csip.set_coordinator`, `hap.client`, `mcp.server`, `ccp.server`, `vcp.controller`, and `persist.bluetooth.samsung.leaudio.livecast` to `false` via `resetprop` (saving stock values for undo) and restarts Bluetooth once (shared with `btoffload`). Stops the 24/7 `com.android.bluetooth` LE Audio scan (`0x184e`/`0x1853`) while keeping classic A2DP/LDAC, HFP, HID, GATT, and Wear OS watches working.
- **`lmkfix`**: Sets `ro.lmk.swap_compression_ratio=3` (reloading `lmkd`) and `sys.sysctl.swappiness=60` (kernel MGLRU default instead of Samsung's `100`).
- **`nosecure`**: Enables WindowManager `mDisableSecureWindows` at runtime (DRM video may still render black).
- **`netspeed`**: Sets `Settings.System.network_speed=1`.
- **`volmonfix`**: Sets `Settings.Global.volume_monitor=0`.

### Battery & Extras
- **`battery`**: Sets `SETTINGS_ENABLE_EU_BATTERY_REGULATORY` and mounts `/sys/class/power_supply/sec_auth` from `/efs/FactoryApp` so **Settings > Battery > Battery information** displays health, cycle count, and first-use date.
- **`wearretry`**: Updates Play services `phenotype.db` and `com.google.android.gms.wearable.pb` via bundled `sqlite3` to enable `enable_off_retry_strategy`.
- **`features`**: Enables `AUDIO_SUPPORT_VOIP_SOUND_LOUDER` and `SETTINGS_SUPPORT_AUTO_POWER_ON_OFF` in `floating_feature.xml`.

</details>

## Warnings & Recovery

- **Modem EFS (`dual5g`, `modemboost`, `txboost`, `lteprio`)**: Originals are backed up automatically to `/data/adb/s25tweaks/` and `/sdcard/Download/s25tweaks-modem-backup/` before any write, and every write is read-back verified with automatic rollback on mismatch. To restore manually, un-pick the tweak and apply, use the restore buttons under **More options** in WebUI, or dial `*#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD`.
- **Radio power & heat (`txboost`, `nocpthrot`)**: Raising uplink `Plimit` and disabling SDHMS modem throttling increase RF power, heat, and battery drain. Use at your own risk and in compliance with local regulations.
- **Bootloop / crash protection**: `chargewatts` and `btoffload` automatically roll back to stock if SystemUI or Bluetooth fails to stay up. Boot autostart sets a pending guard file and skips itself on the next boot if the previous apply did not finish. Rebooting clears all non-EFS mounts and `resetprop` changes.
- **Uninstalling**: Remove the module in KernelSU Manager and reboot. The next boot runs cleanup automatically to restore EFS backups, Play services overrides, and modified settings.

## Building with Nix

Binary payloads are defined as per-firmware fixed-output derivations in [nix/payloads.nix](nix/payloads.nix), merged with `symlinkJoin`, and cached on `elxreno.cachix.org`. Because they are fixed-output derivations, their store paths depend only on `name` and `outputHash` - regular builds fetch the prebuilt deltas (~10 MB per firmware) from Cachix without downloading full Samsung firmware.

Build the complete module zip (includes `SHA256SUMS`):

```sh
nix build --accept-flake-config .#module
```

Other outputs:
- `nix build .#native-tools` - static `aarch64-musl` helpers (`hidemnt`, `omcdec`, `efstool`, `rtsarpatch`, `roccetctl`, `sqlite3`, `zstd`)
- `nix build .#fusdl` - standalone Go FUS Smart 2.0 firmware downloader (`tools/fusdl.go`)
- `nix build --accept-flake-config .#payload-S938BXXUDDZJB` - single firmware payload set
- `nix build .#checks.x86_64-linux.repo-check` - shell/Python syntax, LF endings, version, and WebUI/script tweak parity
- `nix develop` - shell with Android SDK 36, `apktool`, `jadx`, `lz4`, `erofs-utils`, `e2fsprogs`, `android-tools`, `go`, and `fusdl`

### Adding a new firmware

Add an entry to `individual` in [nix/payloads.nix](nix/payloads.nix) with a placeholder hash (`lib.fakeHash`), build while the firmware is still the latest on Samsung FUS (~30 GB free space required in `$TMPDIR` during extraction), replace the hash, and push and pin the resulting path to Cachix:

```sh
nix build .#payload-S938BXXU<PDA> -o result-payload
cachix push elxreno ./result-payload
cachix pin elxreno s25u-payload-S938BXXU<PDA> "$(readlink -f ./result-payload)" --keep-revisions 1
```

Commit `nix/payloads.nix` with a Conventional Commit (for example `feat(payloads): add S938BXXU<PDA>`). `release-please` bumps `version.txt` and `CHANGELOG.md`, opens the release PR, builds `.#module` on merge, and publishes the zip, `SHA256SUMS`, and `update.json`.

### Downloading stock firmware directly (`fusdl`)

`tools/fusdl.go` implements Samsung FUS Smart 2.0 (no IMEI required) with stateless AES-128-ECB decryption and parallel HTTP Range requests:

```sh
nix run .#fusdl -- -model SM-S938B -region EUX \
  -version S938BXXUDDZJB/S938BOXMDDZJB/S938BXXUDDZJB/S938BXXUDDZJB -list

nix run .#fusdl -- -model SM-S938B -region EUX \
  -version S938BXXUDDZJB/S938BOXMDDZJB/S938BXXUDDZJB/S938BXXUDDZJB \
  -zip-member AP_ -tar-member super.img.lz4 -workers 16 -chunk-mb 8 -out super.img.lz4
```

## License

GPL-2.0. See [LICENSE](LICENSE).
