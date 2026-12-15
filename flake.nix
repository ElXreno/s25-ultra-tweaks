{
  description = "Samsung Galaxy S25 Ultra tweaks";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          android_sdk.accept_license = true;
        };
      };

      crossStatic = pkgs.pkgsCross.aarch64-multiplatform-musl.pkgsStatic;
      version = nixpkgs.lib.trim (builtins.readFile ./version.txt);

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
        install -Dm755 ${sqlite3}/bin/sqlite3 $out/bin/sqlite3
        install -Dm755 ${zstd}/bin/zstd $out/bin/zstd
      '';

      buildToolsVersion = "36.0.0";
      platformVersion = "36";
      androidComposition = pkgs.androidenv.composeAndroidPackages {
        buildToolsVersions = [ buildToolsVersion ];
        platformVersions = [ platformVersion ];
        toolsVersion = null;
        includeCmake = false;
      };
      androidSdk = "${androidComposition.androidsdk}/libexec/android-sdk";
    in
    {
      packages.${system} = {
        inherit
          hidemnt
          omcdec
          efstool
          rtsarpatch
          sqlite3
          zstd
          native-tools
          ;
        default = native-tools;
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.apktool
          pkgs.jdk21_headless
          pkgs.python3
          pkgs.zip
          pkgs.unzip
          pkgs.zstd
          pkgs.android-tools
          pkgs.jadx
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
