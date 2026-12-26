{
  description = "Prebuilt and source-built ophub Linux kernels for ARM64 SBCs";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
  };

  outputs = inputs @ {
    self,
    flake-parts,
    ...
  }: let
    series = import ./series.nix;
  in
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = ["x86_64-linux" "aarch64-linux"];

      perSystem = {
        system,
        pkgs,
        lib,
        ...
      }: let
        kernelPkgs =
          if system == "aarch64-linux"
          then pkgs
          else pkgs.pkgsCross.aarch64-multiplatform;

        built = import ./pkgs {pkgs = kernelPkgs;};

        nvfetcherToml = pkgs.callPackage ./pkgs/nvfetcher-toml.nix {inherit series;};

        updateApp = pkgs.symlinkJoin {
          name = "ophub-kernel-update";
          paths = [pkgs.nvfetcher];
          nativeBuildInputs = [pkgs.makeWrapper];
          postBuild = ''
            wrapProgram "$out/bin/nvfetcher" \
              --set-default NIX_PATH "nixpkgs=${pkgs.path}" \
              --add-flags "-c ${nvfetcherToml}"
          '';
        };
      in {
        packages = built.packages // {nvfetcher-toml = nvfetcherToml;};
        legacyPackages = lib.optionalAttrs (system == "aarch64-linux") built.linuxPackages;

        formatter = pkgs.alejandra;

        apps.update = {
          type = "app";
          program = "${updateApp}/bin/nvfetcher";
          meta.description = "Update ophub kernel sources via nvfetcher (config generated from series.nix)";
        };
      };

      flake = {
        overlays.default = final: prev: {
          ophubKernels = import ./pkgs {
            pkgs = final;
            inherit (prev) lib;
          };
        };

        nixosModules = {
          default = import ./modules {inherit self;};
          ophub-kernel = self.nixosModules.default;
        };

        lib = {
          inherit series;
          mkPrebuiltKernel = pkgs: pkgs.callPackage ./pkgs/mk-prebuilt.nix {};
          mkSourceKernel = pkgs: pkgs.callPackage ./pkgs/mk-source.nix {};
        };
      };
    };
}
