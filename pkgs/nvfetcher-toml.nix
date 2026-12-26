# Generates nvfetcher.toml directly from ../series.nix so there is zero
# hand-maintained TOML duplication.
{
  lib,
  formats,
  series ? import ../series.nix,
}: let
  verToAttr = lib.replaceStrings ["."] ["_"];

  configEntry = {
    ophub-kernel-configs = {
      src = {
        git = "https://github.com/ophub/kernel";
        branch = "main";
      };
      fetch.github = "ophub/kernel";
      extract = ["kernel-config/release/*/config-*"];
    };
  };

  mkPrebuiltEntry = seriesName: releaseTag: ver: _: let
    escapedVer = lib.replaceStrings ["."] ["\\."] ver;
  in {
    "prebuilt-${seriesName}-${verToAttr ver}" = {
      src = {
        webpage = "https://github.com/ophub/kernel/releases/expanded_assets/${releaseTag}";
        regex = "/download/${releaseTag}/(${escapedVer}\\.\\d+)\\.tar\\.gz";
      };
      fetch.url = "https://github.com/ophub/kernel/releases/download/${releaseTag}/$ver.tar.gz";
      extract = ["sha256sums"];
    };
  };

  mkSourceEntry = _: entry:
    lib.optionalAttrs (entry ? source) {
      ${entry.source.key} = {
        src = {
          git = "https://github.com/${entry.source.owner}/${entry.source.repo}";
          branch = "main";
        };
        fetch.github = "${entry.source.owner}/${entry.source.repo}";
        extract = ["Makefile"];
      };
    };

  prebuiltEntries =
    lib.concatMapAttrs (
      seriesName: data:
        lib.concatMapAttrs (mkPrebuiltEntry seriesName data.releaseTag) data.versions
    )
    series;

  # Shared Rockchip repos deduplicate automatically via `entry.source.key`.
  sourceEntries =
    lib.concatMapAttrs (_: data: lib.concatMapAttrs mkSourceEntry data.versions) series;
in
  (formats.toml {}).generate "nvfetcher.toml" (configEntry // prebuiltEntries // sourceEntries)
