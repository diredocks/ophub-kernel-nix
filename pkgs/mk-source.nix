# Builds ophub/unifreq/AmakerGame kernel sources using nixpkgs' linuxManualConfig,
# reusing the same vendored .config baseline as the prebuilt variant.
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
    if lib.versionOlder version "5.15"
    then pkgs.gcc12Stdenv
    else if lib.versionOlder version "6.1"
    then pkgs.gcc13Stdenv
    else if lib.versionOlder version "6.6"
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
    patches =
      if lib.versionOlder version "5.19"
      then
        lib.filter
        (p: !(lib.hasSuffix "randstruct-provide-seed-5.19.patch" (toString p)))
        (old.patches or [])
      else (old.patches or []);

    configurePhase = ''
      runHook preConfigure

      export buildRoot="$NIX_BUILD_TOP/build"
      mkdir -- "$buildRoot"

      echo "ophub-kernel configurePhase buildRoot=$buildRoot pwd=$PWD"

      if [ -f "$buildRoot/.config" ]; then
        echo "Could not write $buildRoot/.config : file exists"
        exit 1
      fi
      install -m 0644 ${configFile} "$buildRoot/.config"
      # Prevent double localVersion (matches ophub's armbian_compile_kernel.sh)
      sed -i 's|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION=""|' "$buildRoot/.config"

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
