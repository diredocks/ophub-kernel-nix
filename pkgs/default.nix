# Builds a flat attrset of all ophub kernels from ../series.nix and ../_sources/generated.nix.
{
  pkgs,
  lib ? pkgs.lib,
}: let
  verToAttr = lib.replaceStrings ["."] ["_"];
  mkPrebuilt = pkgs.callPackage ./mk-prebuilt.nix {};
  mkSource = pkgs.callPackage ./mk-source.nix {};

  seriesPins = import ../series.nix;
  sources = pkgs.callPackage ../_sources/generated.nix {};
  configFiles = (sources.ophub-kernel-configs or {}).extract or {};

  parseModDirVersion = path: let
    lines = lib.splitString "\n" (builtins.readFile path);
    matches = lib.filter (m: m != null) (map (l: lib.match ".*boot-([^[:space:]]+)\\.tar\\.gz[[:space:]]*" l) lines);
  in
    if matches == []
    then throw "ophub-kernel-nix: failed to parse boot-*.tar.gz from ${toString path}"
    else lib.elemAt (lib.head matches) 0;

  parseMakefileVersion = path: let
    lines = lib.splitString "\n" (builtins.readFile path);
    getField = field: let
      matches = lib.filter (m: m != null) (map (l: lib.match "^${field}[[:space:]]*=[[:space:]]*([^[:space:]]*).*" l) lines);
    in
      if matches == []
      then ""
      else lib.elemAt (builtins.head matches) 0;
    major = getField "VERSION";
    patchlevel = getField "PATCHLEVEL";
    sublevel = getField "SUBLEVEL";
    extra = getField "EXTRAVERSION";
  in
    assert major != "" && patchlevel != "" && sublevel != ""; "${major}.${patchlevel}.${sublevel}${extra}";

  buildPrebuilt = series: releaseTag: verAttr: configFile: prebuiltSrc: let
    modDirVersion = parseModDirVersion prebuiltSrc.extract.sha256sums;
  in
    mkPrebuilt {
      pname = "linux-ophub-${series}-${verAttr}-bin";
      inherit (prebuiltSrc) src version;
      inherit modDirVersion configFile;
      description = "Prebuilt ophub Linux kernel (${series} ${prebuiltSrc.version})";
      passthru.ophub = {
        inherit series releaseTag modDirVersion;
        inherit (prebuiltSrc) version;
        variant = "prebuilt";
      };
    };

  buildSource = series: verAttr: configFile: entry: srcEntry: let
    version = parseMakefileVersion srcEntry.extract.Makefile;
    localVersion = entry.localVersion or "-ophub";
  in
    mkSource {
      pname = "linux-ophub-${series}-${verAttr}";
      inherit (srcEntry) src;
      inherit version configFile localVersion;
      description = "ophub Linux kernel built from source (${series}, ${entry.source.owner}/${entry.source.repo})";
      homepage = "https://github.com/${entry.source.owner}/${entry.source.repo}";
      passthru.ophub = {
        inherit series version;
        inherit (entry.source) owner repo;
        rev = srcEntry.version;
        modDirVersion = "${version}${localVersion}";
        variant = "source";
      };
    };

  buildVersion = series: releaseTag: ver: entry: let
    verAttr = verToAttr ver;
    hasConfig = configFiles ? ${entry.config};
    configFile = configFiles.${entry.config};

    prebuiltSrc = sources."prebuilt-${series}-${verAttr}" or {};
    hasPrebuilt = hasConfig && prebuiltSrc ? src && (prebuiltSrc.extract or {}) ? sha256sums;

    srcEntry = sources.${entry.source.key} or {};
    hasSource = hasConfig && entry ? source && srcEntry ? src && (srcEntry.extract or {}) ? Makefile;
  in
    lib.optionalAttrs hasPrebuilt {
      "linux-${series}-${verAttr}-bin" = buildPrebuilt series releaseTag verAttr configFile prebuiltSrc;
    }
    // lib.optionalAttrs hasSource {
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
