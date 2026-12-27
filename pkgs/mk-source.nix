{
  lib,
  pkgs,
}: {
  pname,
  src,
  version,
  configFile,
  localVersion ? "-ophub",
  extraPatches ? [],
  extraMakeFlags ? [],
  stdenv ? (
    if lib.versionOlder version "6.6"
    then pkgs.gcc14Stdenv
    else pkgs.stdenv
  ),
  description ? "ophub Linux kernel built from source (${version})",
  homepage ? "https://github.com/ophub/kernel",
  passthru ? {},
}: let
  modDirVersion = "${version}${localVersion}";

  baseKernel = pkgs.linuxManualConfig {
    inherit pname src version modDirVersion stdenv;
    configfile = configFile;
    allowImportFromDerivation = false;
    kernelPatches = extraPatches;
    extraMakeFlags = ["LOCALVERSION=${localVersion}"] ++ extraMakeFlags;
    extraMeta = {
      inherit description homepage;
      platforms = ["aarch64-linux"];
    };
  };
in
  baseKernel.overrideAttrs (old: {
    configurePhase = ''
      runHook preConfigure

      export buildRoot="$NIX_BUILD_TOP/build"
      mkdir -- "$buildRoot"

      if [ -f "$buildRoot/.config" ]; then
        echo "Could not write $buildRoot/.config : file exists"
        exit 1
      fi
      install -m 0644 ${configFile} "$buildRoot/.config"
      # Prevent double localVersion (matches ophub's armbian_compile_kernel.sh)
      sed -i 's|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION=""|' "$buildRoot/.config"
      # buildFlags builds uncompressed `Image`, so `make install` must not look for `Image.gz`
      sed -i 's|^CONFIG_COMPRESSED_INSTALL=y|# CONFIG_COMPRESSED_INSTALL is not set|' "$buildRoot/.config"

      make "''${makeFlags[@]}" olddefconfig
      runHook postConfigure

      make "''${makeFlags[@]}" include/config/kernel.release
      actualModDirVersion="$(cat "$buildRoot/include/config/kernel.release")"
      if [ "$actualModDirVersion" != "${modDirVersion}" ]; then
        echo "Error: modDirVersion ${modDirVersion} specified in the Nix expression is wrong, it should be: $actualModDirVersion"
        exit 1
      fi
    '';

    passthru = (old.passthru or {}) // passthru;
  })
