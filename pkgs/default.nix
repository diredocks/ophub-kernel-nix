{
  pkgs,
  lib ? pkgs.lib,
}: let
  verToAttr = lib.replaceStrings ["."] ["_"];
  mkPrebuilt = pkgs.callPackage ./mk-prebuilt.nix {};
  mkSource = pkgs.callPackage ./mk-source.nix {};

  seriesPins = import ../series.nix;
  sources =
    if builtins.pathExists ../_sources/generated.nix
    then pkgs.callPackage ../_sources/generated.nix {}
    else {};

  extractConfig = name: src:
    pkgs.buildPackages.runCommand "${name}-config" {} ''
      boot_tar=$(tar -tzf "${src}" | awk '/(^|\/)boot-[^\/]+\.tar\.gz$/ { print }')
      test "$(printf '%s\n' "$boot_tar" | awk 'NF { c++ } END { print c + 0 }')" -eq 1
      tar -xOf "${src}" "$boot_tar" > boot.tar.gz
      cfg=$(tar -tzf boot.tar.gz | awk '/(^|\/)config-[^\/]+$/ { print }')
      test "$(printf '%s\n' "$cfg" | awk 'NF { c++ } END { print c + 0 }')" -eq 1
      tar -xzOf boot.tar.gz "$cfg" > "$out"
      test -s "$out"
    '';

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
    prebuiltKey = "prebuilt-${series}-${verAttr}";
    prebuiltSrc = sources.${prebuiltKey} or {};
    hasPrebuilt = prebuiltSrc ? src && (prebuiltSrc.extract or {}) ? sha256sums;
    configFile = extractConfig prebuiltKey prebuiltSrc.src;

    srcEntry =
      if entry ? source
      then sources.${entry.source.key} or {}
      else {};
    hasSource = hasPrebuilt && entry ? source && srcEntry ? src && (srcEntry.extract or {}) ? Makefile;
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

  defaultAttr = "linux-stable-${verToAttr seriesPins.stable.defaultVersion}-bin";

  packages =
    kernels
    // lib.optionalAttrs (kernels ? ${defaultAttr}) {
      default = kernels.${defaultAttr};
    };

  linuxPackages = lib.mapAttrs (_: pkgs.linuxPackagesFor) packages;
in {
  inherit packages linuxPackages;
}
