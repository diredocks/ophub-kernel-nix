# Single source of truth for all official ophub kernel series.
# `nvfetcher.toml` is generated directly from this file by `pkgs/nvfetcher-toml.nix`.
let
  verToAttr = builtins.replaceStrings ["."] ["_"];
  mainlineVersions = ["5.4" "5.10" "5.15" "6.1" "6.6" "6.12" "6.18"];

  mkMainline = owner: localVersion:
    builtins.listToAttrs (map (ver: {
        name = ver;
        value = {
          config = "kernel-config/release/stable/config-${ver}";
          source = {
            key = "source-${owner}-${verToAttr ver}";
            inherit owner;
            repo = "linux-${ver}.y";
          };
          inherit localVersion;
        };
      })
      mainlineVersions);

  rockchipSources = {
    "5.10" = {
      key = "source-ophub-5_10-rk35xx";
      owner = "ophub";
      repo = "linux-5.10.y-rk35xx";
    };
    "6.1" = {
      key = "source-ophub-6_1-rockchip";
      owner = "ophub";
      repo = "linux-6.1.y-rockchip";
    };
    "6.12" = {
      key = "source-ophub-6_12-rockchip";
      owner = "ophub";
      repo = "linux-6.12.y-rockchip";
    };
  };

  mkRockchip = series:
    builtins.mapAttrs (ver: source: {
      config = "kernel-config/release/${series}/config-${ver}";
      inherit source;
      localVersion = "-${series}-ophub";
    })
    rockchipSources;
in {
  stable = {
    releaseTag = "kernel_stable";
    defaultVersion = "6.12";
    description = "Mainline stable kernels with extra hardware support enabled by ophub (Amlogic/Allwinner/Rockchip)";
    versions = mkMainline "ophub" "-ophub";
  };

  flippy = {
    releaseTag = "kernel_flippy";
    defaultVersion = "6.12";
    description = "Mainline stable kernels maintained by flippy/unifreq (Amlogic/Allwinner/Rockchip)";
    versions = mkMainline "unifreq" "-flippy";
  };

  rk35xx = {
    releaseTag = "kernel_rk35xx";
    defaultVersion = "6.12";
    description = "Dedicated BSP kernels for Rockchip rk3528/rk3566/rk3568";
    versions = mkRockchip "rk35xx";
  };

  rk3588 = {
    releaseTag = "kernel_rk3588";
    defaultVersion = "6.12";
    description = "Dedicated BSP kernels for Rockchip rk3588";
    versions = mkRockchip "rk3588";
  };

  s905x4 = {
    releaseTag = "kernel_s905x4";
    defaultVersion = "6.18";
    description = "Dedicated kernels for Amlogic s905x4";
    versions = {
      "6.18" = {
        config = "kernel-config/release/s905x4/config-6.18";
        source = {
          key = "source-amakergame-6_18";
          owner = "AmakerGame";
          repo = "linux-6.18.y";
        };
        localVersion = "-meson64";
      };
      "7.3" = {
        config = "kernel-config/release/s905x4/config-6.18";
        localVersion = "-meson64";
      };
    };
  };
}
