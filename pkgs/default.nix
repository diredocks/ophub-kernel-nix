# Builds a flat attrset of all ophub kernels from ../series.nix and ../_sources/sources.json.
{
  pkgs,
  lib ? pkgs.lib,
}: let
  verToAttr = lib.replaceStrings ["."] ["_"];
  mkPrebuilt = pkgs.callPackage ./mk-prebuilt.nix {};
  mkSource = pkgs.callPackage ./mk-source.nix {};

  seriesPins = import ../series.nix;
  sources =
    if builtins.pathExists ../_sources/sources.json
    then builtins.fromJSON (builtins.readFile ../_sources/sources.json)
    else {};
  configFiles = (sources.configs or {}).files or {};
  prebuiltSources = sources.prebuilt or {};
  sourceEntries = sources.source or {};

  buildPrebuilt = series: releaseTag: verAttr: configFile: prebuiltEntry:
    mkPrebuilt {
      pname = "linux-ophub-${series}-${verAttr}-bin";
      src = pkgs.fetchurl {
        inherit (prebuiltEntry) url hash;
      };
      inherit (prebuiltEntry) version modDirVersion;
      inherit configFile;
      description = "Prebuilt ophub Linux kernel (${series} ${prebuiltEntry.version})";
      passthru.ophub = {
        inherit series releaseTag;
        inherit (prebuiltEntry) version modDirVersion;
        variant = "prebuilt";
      };
    };

  buildSource = series: verAttr: configFile: entry: srcEntry: let
    localVersion = entry.localVersion or "-ophub";
  in
    mkSource {
      pname = "linux-ophub-${series}-${verAttr}";
      src = pkgs.fetchurl {
        inherit (srcEntry) url hash;
      };
      inherit (srcEntry) version;
      inherit configFile localVersion;
      description = "ophub Linux kernel built from source (${series}, ${entry.source.owner}/${entry.source.repo})";
      homepage = "https://github.com/${entry.source.owner}/${entry.source.repo}";
      passthru.ophub = {
        inherit series;
        inherit (srcEntry) version rev;
        inherit (entry.source) owner repo;
        modDirVersion = "${srcEntry.version}${localVersion}";
        variant = "source";
      };
    };

  buildVersion = series: releaseTag: ver: entry: let
    verAttr = verToAttr ver;
    hasConfig = configFiles ? ${entry.config};
    configFile = ../_sources + "/${configFiles.${entry.config}}";

    prebuiltEntry = prebuiltSources."prebuilt-${series}-${verAttr}" or null;
    srcEntry =
      if entry ? source
      then sourceEntries.${entry.source.key} or null
      else null;
  in
    lib.optionalAttrs (hasConfig && prebuiltEntry != null) {
      "linux-${series}-${verAttr}-bin" = buildPrebuilt series releaseTag verAttr configFile prebuiltEntry;
    }
    // lib.optionalAttrs (hasConfig && srcEntry != null) {
      "linux-${series}-${verAttr}" = buildSource series verAttr configFile entry srcEntry;
    };

  kernels =
    lib.concatMapAttrs (
      series: data:
        lib.concatMapAttrs (buildVersion series data.releaseTag) data.versions
    )
    seriesPins;

  packages =
    kernels
    // lib.optionalAttrs (kernels ? linux-stable-6_12-bin) {
      default = kernels.linux-stable-6_12-bin;
    };

  linuxPackages = lib.mapAttrs (_: pkgs.linuxPackagesFor) packages;
in {
  inherit packages linuxPackages;
}
