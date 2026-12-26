# ophub-kernel-nix

Nix flake providing all [ophub/kernel](https://github.com/ophub/kernel) series as both prebuilt (`-bin`, no `dev` output) and source-built kernels, exposed for `aarch64-linux` (native) and `x86_64-linux` (cross). Upstream pins and configs are managed by [nvfetcher](https://github.com/berberman/nvfetcher) from [`series.nix`](./series.nix).

## Supported Series

| Series | Versions | Devices |
| --- | --- | --- |
| `stable` | `5.4`, `5.10`, `5.15`, `6.1`, `6.6`, `6.12`*, `6.18` | Amlogic / Allwinner / Rockchip |
| `flippy` | `5.4`, `5.10`, `5.15`, `6.1`, `6.6`, `6.12`*, `6.18` | Amlogic / Allwinner / Rockchip |
| `rk35xx` | `5.10`, `6.1`, `6.12`* | Rockchip RK3528 / RK3566 / RK3568 |
| `rk3588` | `5.10`, `6.1`, `6.12`* | Rockchip RK3588 |
| `s905x4` | `6.18`*, `7.3` (prebuilt only) | Amlogic S905X4 |

`*` = default version for that series.

## Naming

`packages.<system>` (kernel derivations) and `legacyPackages.<system>` (`linuxPackagesFor` sets) share the same names:

- Prebuilt: `linux-<series>-<ver>-bin` (e.g. `linux-stable-6_12-bin`, also `default`)
- Source-built: `linux-<series>-<ver>` (e.g. `linux-stable-6_12`)

## Usage

### 1. NixOS Module (Recommended)

Add `ophub-kernel-nix` to your `flake.nix` inputs (omit `inputs.nixpkgs.follows` to preserve binary cache hits):

```nix
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    ophub-kernel.url = "github:diredocks/ophub-kernel-nix";
  };
}
```

Import `inputs.ophub-kernel.nixosModules.default` and enable `boot.ophubKernel`:

```nix
{inputs, ...}: {
  imports = [inputs.ophub-kernel.nixosModules.default];

  boot.ophubKernel = {
    enable = true;
    series = "stable";    # stable | flippy | rk35xx | rk3588 | s905x4
    version = "6.12";     # optional; defaults to the series' defaultVersion
    variant = "prebuilt"; # prebuilt | source
  };
}
```

When `variant = "prebuilt"`, the module sets `boot.supportedFilesystems.zfs = lib.mkDefault false` and `boot.initrd.allowMissingModules = lib.mkDefault true`.

### 2. Direct `legacyPackages`

```nix
# Prebuilt
boot.kernelPackages = inputs.ophub-kernel.legacyPackages.${pkgs.stdenv.hostPlatform.system}.linux-stable-6_12-bin;

# Source-built
boot.kernelPackages = inputs.ophub-kernel.legacyPackages.${pkgs.stdenv.hostPlatform.system}.linux-stable-6_12;
```

### 3. Overlay

```nix
nixpkgs.overlays = [inputs.ophub-kernel.overlays.default];
# Exposes:
#   pkgs.ophubKernels.packages.linux-stable-6_12-bin
#   pkgs.ophubKernels.linuxPackages.linux-stable-6_12-bin
```

### 4. Custom Builders via `lib`

```nix
let
  myKernel = inputs.ophub-kernel.lib.mkSourceKernel pkgs {
    pname = "linux-ophub-custom";
    src = pkgs.fetchFromGitHub {
      owner = "ophub";
      repo = "linux-6.12.y";
      rev = "...";
      hash = "sha256-...";
    };
    version = "6.12.123";
    configFile = ./my.config;
    extraPatches = [ ];
  };
in
  pkgs.linuxPackagesFor myKernel
```

`inputs.ophub-kernel.lib.mkPrebuiltKernel pkgs { pname = ...; src = pkgs.fetchurl { ... }; version = ...; modDirVersion = ...; configFile = ...; }` and `inputs.ophub-kernel.lib.series` are also exported.

## Updating Pins

```sh
nix run .#update -- --keep-going
nix run .#update -- -f 'ophub-kernel-configs|prebuilt-stable-6_12|source-ophub-6_12' --keep-old
nix build .#nvfetcher-toml && cat result
```

`ophub/kernel` drops old patch releases over time, so cache built outputs (e.g. Cachix) if you need older pins to stay reproducible.
