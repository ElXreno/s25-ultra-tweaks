{
  pkgs,
  lib,
  fusdl,
  androidSdk,
  platformVersion,
  buildToolsVersion,
}:
let
  repoSrc = lib.fileset.toSource {
    root = ./..;
    fileset = lib.fileset.unions [
      ../tools
      ../src/hideksu
    ];
  };

  mkFirmwarePayload =
    {
      pda,
      csc,
      model ? "SM-S938B",
      region ? "EUX",
      cp ? pda,
      aodVersion ? "8.9.65.90",
      hash,
    }:
    pkgs.stdenvNoCC.mkDerivation {
      name = "s25u-payload-${pda}";
      src = repoSrc;
      dontUnpack = true;
      dontFixup = true;

      outputHashAlgo = "sha256";
      outputHashMode = "recursive";
      outputHash = hash;

      nativeBuildInputs = [
        pkgs.bash
        pkgs.coreutils
        pkgs.findutils
        pkgs.gnused
        pkgs.gnugrep
        pkgs.gawk
        pkgs.lz4
        pkgs.erofs-utils
        pkgs.e2fsprogs
        pkgs.unzip
        pkgs.zip
        pkgs.zstd
        pkgs.android-tools
        pkgs.apktool
        pkgs.jdk21_headless
        pkgs.python3
        pkgs.cacert
        fusdl
      ];

      SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      ANDROID_HOME = androidSdk;
      ANDROID_SDK_ROOT = androidSdk;
      ANDROID_JAR = "${androidSdk}/platforms/android-${platformVersion}/android.jar";
      APKTOOL_JAR = "${pkgs.apktool}/libexec/apktool/apktool.jar";

      buildCommand = ''
        export PATH="${androidSdk}/build-tools/${buildToolsVersion}:$PATH"
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME" "$TMPDIR/work/parts" "$TMPDIR/work/bt"
        W="$TMPDIR/work"

        fusdl \
          -model "${model}" \
          -region "${region}" \
          -version "${pda}/${csc}/${cp}/${pda}" \
          -zip-member AP_ \
          -tar-member super.img.lz4 \
          -workers 16 \
          -chunk-mb 8 \
          -out "$W/super.img.lz4"

        lz4 -q -d "$W/super.img.lz4" "$W/super.sparse.img"
        rm -f "$W/super.img.lz4"
        simg2img "$W/super.sparse.img" "$W/super.raw.img"
        rm -f "$W/super.sparse.img"
        lpunpack "$W/super.raw.img" "$W/parts"
        rm -f "$W/super.raw.img"

        dump.erofs --cat --path=/system/framework/services.jar "$W/parts/system_a.img" > "$W/services.jar"
        dump.erofs --cat --path=/system/priv-app/AODService_v80/AODService_v80.apk "$W/parts/system_a.img" > "$W/AODService_v80.apk"
        dump.erofs --cat --path=/priv-app/SystemUI/SystemUI.apk "$W/parts/system_ext_a.img" > "$W/SystemUI.apk"
        dump.erofs --cat --path=/bin/hw/hostapd "$W/parts/vendor_a.img" > "$W/hostapd"

        dump.erofs --cat --path=/system/apex/com.android.bt.apex "$W/parts/system_a.img" > "$W/bt.apex"
        rm -rf "$W/parts"
        unzip -q -o "$W/bt.apex" apex_payload.img -d "$W/bt"
        rm -f "$W/bt.apex"
        bt_path=$(debugfs -R "ls -p /app" "$W/bt/apex_payload.img" 2>/dev/null | awk -F/ '$6 ~ /^Bluetooth/ { print "/app/" $6 "/Bluetooth.apk"; exit }')
        test -n "$bt_path"
        debugfs -R "dump $bt_path $W/Bluetooth.apk" "$W/bt/apex_payload.img" >/dev/null
        rm -rf "$W/bt"

        mkdir -p "$out"/{hideksu,chargewatts,hostapd,btoffload}
        bash "$src/tools/hideksupatch.sh" "$W/services.jar" "$out/hideksu" "${pda}"
        bash "$src/tools/chargewatts/build.sh" systemui "$W/SystemUI.apk" "$out/chargewatts" "${pda}"
        bash "$src/tools/chargewatts/build.sh" aod "$W/AODService_v80.apk" "$out/chargewatts" "${pda}-${aodVersion}"
        bash "$src/tools/btoffload/build.sh" "$W/Bluetooth.apk" "$out/btoffload" "${pda}"
        python3 "$src/tools/hostapdpatch.py" "$W/hostapd" "${pda}" "$out/hostapd"

        rm -f "$out"/*/*.buildinfo
        chmod 644 "$out"/*/*
      '';
    };

  mkPrebuiltPayload =
    {
      name,
      hash,
      note,
    }:
    pkgs.stdenvNoCC.mkDerivation {
      inherit name;
      dontUnpack = true;
      dontFixup = true;
      outputHashAlgo = "sha256";
      outputHashMode = "recursive";
      outputHash = hash;
      buildCommand = ''
        echo "Prebuilt payload '${name}' is not in the Nix store or substituters." >&2
        echo "${note}" >&2
        exit 1
      '';
    };

  individual = {
    "payload-S938BXXUCDZIF" = mkFirmwarePayload {
      pda = "S938BXXUCDZIF";
      csc = "S938BOXMCDZIF";
      aodVersion = "8.9.65.90";
      hash = "sha256-mQBDPUEN2ACiWazVKwAIPtEK/YeVnn/CAhgZacVSo3Y=";
    };
    "payload-S938BXXUDDZJB" = mkFirmwarePayload {
      pda = "S938BXXUDDZJB";
      csc = "S938BOXMDDZJB";
      aodVersion = "8.9.65.90";
      hash = "sha256-lki9z8CwYZGIFJV0J5g5KuutZ0tG18/4jkUWUz3sDwA=";
    };
    "payload-aod-8_9_67_3" = mkPrebuiltPayload {
      name = "s25u-payload-aod-8.9.67.3";
      hash = "sha256-xdBFug1Nzw/8tM1gP1cV/mLceAwaaNG2oj/SvrwFGlY=";
      note = "Build from Galaxy Store AODService 8.9.67.3 with tools/chargewatts/build.sh aod <apk> <dir>/chargewatts Store-8.9.67.3, add via nix store add --mode nar --name s25u-payload-aod-8.9.67.3, and push to elxreno.cachix.org.";
    };
  };

  merged = pkgs.symlinkJoin {
    name = "s25u-payloads";
    paths = builtins.attrValues individual;
    ignoreCollisions = true;
  };
in
individual // { payloads = merged; }
