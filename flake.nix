{
  description = "Samsung Galaxy S25 Ultra tweaks";

  nixConfig = {
    extra-substituters = [ "https://elxreno.cachix.org" ];
    extra-trusted-public-keys = [
      "elxreno.cachix.org-1:ozSPSY5S3/TpbcXi+/DdtSj1JlK3CPz3G+F92yRBXDQ="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = import nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          android_sdk.accept_license = true;
        };
      };

      crossMusl = pkgs.pkgsCross.aarch64-multiplatform-musl;
      crossStatic = crossMusl.pkgsStatic;
      version = lib.trim (builtins.readFile ./version.txt);

      hidemnt = crossStatic.stdenv.mkDerivation {
        pname = "hidemnt";
        inherit version;
        src = ./src/hidemnt;
        buildPhase = ''
          $CC -O2 -static -s -Wall -Wextra -o hidemnt hidemnt.c
        '';
        installPhase = ''
          install -Dm755 hidemnt $out/bin/hidemnt
        '';
      };

      omcdec = crossStatic.stdenv.mkDerivation {
        pname = "omcdec";
        inherit version;
        src = ./src/omcdec;
        buildInputs = [ crossStatic.zlib ];
        buildPhase = ''
          $CC -O2 -static -s -Wall -Wextra -o omcdec omcdec.c -lz
        '';
        installPhase = ''
          install -Dm755 omcdec $out/bin/omcdec
        '';
      };

      efstool = crossStatic.stdenv.mkDerivation {
        pname = "efstool";
        inherit version;
        src = ./src/efstool;
        buildPhase = ''
          $CC -O2 -static -s -Wall -Wextra -o efstool efstool.c
        '';
        installPhase = ''
          install -Dm755 efstool $out/bin/efstool
        '';
      };

      rtsarpatch = crossStatic.stdenv.mkDerivation {
        pname = "rtsarpatch";
        inherit version;
        src = ./src/rtsarpatch;
        buildInputs = [ crossStatic.zlib ];
        buildPhase = ''
          $CC -O2 -static -s -Wall -Wextra -o rtsarpatch rtsarpatch.c -lz
        '';
        installPhase = ''
          install -Dm755 rtsarpatch $out/bin/rtsarpatch
        '';
      };

      roccetctl = crossStatic.stdenv.mkDerivation {
        pname = "roccetctl";
        inherit version;
        src = ./src/roccet;
        nativeBuildInputs = [
          pkgs.llvmPackages.clang-unwrapped
          pkgs.bpftools
        ];
        buildInputs = [
          crossStatic.zlib
          crossStatic.zstd
        ];
        buildPhase = ''
          clang -O2 -g -target bpf -D__TARGET_ARCH_arm64 \
            -I${pkgs.libbpf}/include \
            -I${pkgs.linuxHeaders}/include \
            -c roccet.bpf.c -o roccet.bpf.o
          bpftool gen skeleton roccet.bpf.o > roccet.skel.h
          clang -O2 -g -target bpf -D__TARGET_ARCH_arm64 \
            -I${pkgs.libbpf}/include \
            -I${pkgs.linuxHeaders}/include \
            -c roccet_probe.bpf.c -o roccet_probe.bpf.o
          bpftool gen skeleton roccet_probe.bpf.o > roccet_probe.skel.h
          $CC -O2 -static -s -Wall -Wextra \
            -I${crossMusl.libbpf}/include \
            -o roccetctl roccetctl.c \
            ${crossMusl.libbpf}/lib/libbpf.a \
            ${crossMusl.elfutils.out}/lib/libelf.a \
            -lz -lzstd
        '';
        installPhase = ''
          install -Dm755 roccetctl $out/bin/roccetctl
        '';
      };

      sqlite3 =
        pkgs.runCommand "sqlite3"
          {
            nativeBuildInputs = [ crossStatic.stdenv.cc.bintools ];
          }
          ''
            install -Dm755 ${crossStatic.sqlite.bin}/bin/sqlite3 $out/bin/sqlite3
            ${crossStatic.stdenv.cc.bintools.targetPrefix}strip --strip-all $out/bin/sqlite3
          '';

      zstd =
        pkgs.runCommand "zstd"
          {
            nativeBuildInputs = [ crossStatic.stdenv.cc.bintools ];
          }
          ''
            install -Dm755 ${crossStatic.zstd.bin}/bin/zstd $out/bin/zstd
            ${crossStatic.stdenv.cc.bintools.targetPrefix}strip --strip-all $out/bin/zstd
          '';

      native-tools = pkgs.runCommand "native-tools" { } ''
        install -Dm755 ${hidemnt}/bin/hidemnt $out/bin/hidemnt
        install -Dm755 ${omcdec}/bin/omcdec $out/bin/omcdec
        install -Dm755 ${efstool}/bin/efstool $out/bin/efstool
        install -Dm755 ${rtsarpatch}/bin/rtsarpatch $out/bin/rtsarpatch
        install -Dm755 ${roccetctl}/bin/roccetctl $out/bin/roccetctl
        install -Dm755 ${sqlite3}/bin/sqlite3 $out/bin/sqlite3
        install -Dm755 ${zstd}/bin/zstd $out/bin/zstd
      '';

      fusdl = pkgs.stdenv.mkDerivation {
        pname = "fusdl";
        inherit version;
        src = lib.fileset.toSource {
          root = ./tools;
          fileset = ./tools/fusdl.go;
        };
        nativeBuildInputs = [ pkgs.go ];
        buildPhase = ''
          export CGO_ENABLED=0
          export GOCACHE="$TMPDIR/go-cache"
          export GOPATH="$TMPDIR/go-path"
          go build -trimpath -ldflags="-s -w" -o fusdl ./fusdl.go
        '';
        installPhase = ''
          install -Dm755 fusdl $out/bin/fusdl
        '';
      };

      buildToolsVersion = "36.0.0";
      platformVersion = "36";
      androidComposition = pkgs.androidenv.composeAndroidPackages {
        buildToolsVersions = [ buildToolsVersion ];
        platformVersions = [ platformVersion ];
        toolsVersion = null;
        includeCmake = false;
      };
      androidSdk = "${androidComposition.androidsdk}/libexec/android-sdk";

      payloadPkgs = import ./nix/payloads.nix {
        inherit
          pkgs
          lib
          fusdl
          androidSdk
          platformVersion
          buildToolsVersion
          ;
      };

      moduleSrc = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./version.txt
          ./module
          ./device/tweaks.sh
        ];
      };

      module =
        pkgs.runCommand "s25-ultra-tweaks-v${version}"
          {
            nativeBuildInputs = [
              pkgs.bash
              pkgs.coreutils
              pkgs.findutils
              pkgs.gnused
              pkgs.gnugrep
              pkgs.zip
            ];
          }
          ''
            mkdir -p "$out"
            bash ${moduleSrc}/module/build.sh \
              --no-check \
              --tools-dir ${native-tools}/bin \
              --payloads ${payloadPkgs.payloads} \
              --out "$out"
            (cd "$out" && sha256sum "s25-ultra-tweaks-v${version}.zip" > SHA256SUMS)
          '';

      repoCheckSrc = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./.gitattributes
          ./.release-please-manifest.json
          ./version.txt
          ./module
          ./device
          ./tools
        ];
      };
    in
    {
      packages.${system} = payloadPkgs // {
        inherit
          hidemnt
          omcdec
          efstool
          rtsarpatch
          roccetctl
          sqlite3
          zstd
          native-tools
          fusdl
          module
          ;
        default = module;
      };

      checks.${system} = {
        inherit module;
        repo-check =
          pkgs.runCommand "s25-ultra-tweaks-check"
            {
              nativeBuildInputs = [
                pkgs.bash
                pkgs.python3
              ];
            }
            ''
              python3 -I ${repoCheckSrc}/tools/check.py
              touch "$out"
            '';
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.apktool
          pkgs.jdk21_headless
          pkgs.python3
          pkgs.zip
          pkgs.unzip
          pkgs.zstd
          pkgs.lz4
          pkgs.erofs-utils
          pkgs.e2fsprogs
          pkgs.android-tools
          pkgs.jadx
          pkgs.go
          fusdl
        ];
        ANDROID_HOME = androidSdk;
        ANDROID_SDK_ROOT = androidSdk;
        ANDROID_JAR = "${androidSdk}/platforms/android-${platformVersion}/android.jar";
        APKTOOL_JAR = "${pkgs.apktool}/libexec/apktool/apktool.jar";
        shellHook = ''
          export PATH="${androidSdk}/build-tools/${buildToolsVersion}:$PATH"
        '';
      };
    };
}
