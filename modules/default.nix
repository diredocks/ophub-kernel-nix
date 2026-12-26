{self}: {
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.boot.ophubKernel;
  system = pkgs.stdenv.hostPlatform.system;

  seriesData = self.lib.series.${cfg.series};
  selectedVersion =
    if cfg.version != null
    then cfg.version
    else seriesData.defaultVersion;
  verAttr = lib.replaceStrings ["."] ["_"] selectedVersion;
  attrName = "linux-${cfg.series}-${verAttr}${lib.optionalString (cfg.variant == "prebuilt") "-bin"}";
  available = self.legacyPackages.${system};
in {
  options.boot.ophubKernel = {
    enable = lib.mkEnableOption "ophub Linux kernel";

    series = lib.mkOption {
      type = lib.types.enum (builtins.attrNames self.lib.series);
      default = "stable";
      description = "ophub kernel release series to use.";
    };

    version = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "6.12";
      description = "Kernel minor series (e.g. \"6.12\"). Defaults to the series' defaultVersion.";
    };

    variant = lib.mkOption {
      type = lib.types.enum ["prebuilt" "source"];
      default = "prebuilt";
      description = "Use the prebuilt ophub/kernel tarball or build from upstream source.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isAarch64;
        message = "boot.ophubKernel only supports aarch64-linux hosts (got ${system}).";
      }
      {
        assertion = !pkgs.stdenv.hostPlatform.isAarch64 || available ? ${attrName};
        message = "boot.ophubKernel: ${attrName} is not available in ophub-kernel-nix _sources.";
      }
    ];

    boot.kernelPackages = lib.mkIf (pkgs.stdenv.hostPlatform.isAarch64 && available ? ${attrName}) available.${attrName};

    # Prebuilt ophub kernels have no `dev` output (no out-of-tree modules like ZFS)
    # and ship many drivers built-in rather than as NixOS's default initrd modules.
    boot.supportedFilesystems.zfs = lib.mkIf (cfg.variant == "prebuilt") (lib.mkDefault false);
    boot.initrd.allowMissingModules = lib.mkIf (cfg.variant == "prebuilt") (lib.mkDefault true);
  };
}
