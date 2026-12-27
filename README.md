# ophub-kernel-nix

Prebuilt (`-bin`) and source-built [ophub/kernel](https://github.com/ophub/kernel) Linux kernels for `aarch64-linux` (native) and `x86_64-linux` (cross), pinned with [nvfetcher](https://github.com/berberman/nvfetcher) from [`series.nix`](./series.nix). Kernel configs are extracted into `_configs/` by [`scripts/extract-configs.sh`](./scripts/extract-configs.sh).

## Supported Series

| Series | Versions | Devices |
| --- | --- | --- |
| `stable` | `6.1`, `6.6`, `6.12`*, `6.18` | Amlogic / Allwinner / Rockchip |
| `flippy` | `6.1`, `6.6`, `6.12`*, `6.18` | Amlogic / Allwinner / Rockchip |
| `rk35xx` | `6.1`, `6.12`* | Rockchip RK3528 / RK3566 / RK3568 |
| `rk3588` | `6.1`, `6.12`* | Rockchip RK3588 |
| `s905x4` | `6.18`*, `7.3` (prebuilt only) | Amlogic S905X4 |

`*` = default version.

## Naming

`packages.<system>` and `legacyPackages.<system>` (`linuxPackagesFor`) use the same names:

- Prebuilt (no `dev` output): `linux-<series>-<ver>-bin` (default: `linux-stable-6_12-bin`)
- Source: `linux-<series>-<ver>`

## Usage

### NixOS Module

```nix
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    ophub-kernel.url = "github:diredocks/ophub-kernel-nix";
  };
}
```

```nix
{inputs, ...}: {
  imports = [inputs.ophub-kernel.nixosModules.default];

  boot.ophubKernel = {
    enable = true;
    series = "stable";
    version = "6.12";     # optional
    variant = "prebuilt"; # prebuilt | source
  };
}
```

For `prebuilt`, the module defaults `boot.supportedFilesystems.zfs = false` and `boot.initrd.allowMissingModules = true`.

### `legacyPackages`

```nix
boot.kernelPackages = inputs.ophub-kernel.legacyPackages.${pkgs.stdenv.hostPlatform.system}.linux-stable-6_12-bin;
```

### Overlay

```nix
nixpkgs.overlays = [inputs.ophub-kernel.overlays.default];
# pkgs.ophubKernels.{packages,linuxPackages}.<name>
```

### Custom Builders (`lib`)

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

Also exports `lib.mkPrebuiltKernel` and `lib.series`.

## Updating Pins

```sh
nix run .#update -- --keep-going
./scripts/extract-configs.sh
```

`ophub/kernel` drops old patch releases over time, so cache built outputs (e.g. Cachix) if you need older pins to stay reproducible.

## TODO

- [ ] Package [`ophub/firmware`](https://github.com/ophub/firmware) for NixOS `hardware.firmware` (WiFi / BT / VPU blobs)
- [ ] Package extra board DTBs / overlays from [`ophub/amlogic-s9xxx-armbian`](https://github.com/ophub/amlogic-s9xxx-armbian) (`platform-files` / `different-files`)
- [ ] Package U-Boot / bootloader binaries from [`ophub/u-boot`](https://github.com/ophub/u-boot)
