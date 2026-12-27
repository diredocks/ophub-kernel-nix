{
  lib,
  stdenvNoCC,
}:
lib.makeOverridable (
  {
    pname,
    src,
    version,
    modDirVersion,
    configFile,
    description ? "Prebuilt ophub Linux kernel (${version})",
    passthru ? {},
    ...
  }: let
    parseConfig = path: let
      parseLine = line: let
        set = lib.match "CONFIG_([^=]+)=(.*)" line;
      in
        if set == null
        then null
        else {
          name = lib.elemAt set 0;
          value = lib.removeSuffix "\"" (lib.removePrefix "\"" (lib.elemAt set 1));
        };
      opts = lib.listToAttrs (
        lib.filter (o: o != null) (map parseLine (lib.splitString "\n" (builtins.readFile path)))
      );
      get = o: opts.${lib.removePrefix "CONFIG_" o} or null;
    in {
      getValue = get;
      isSet = o: get o != null;
      isYes = o: get o == "y";
      isNo = o: get o == "n";
      isModule = o: get o == "m";
      isEnabled = o: get o == "y" || get o == "m";
      isDisabled = o: get o == null || get o == "n";
    };
  in
    stdenvNoCC.mkDerivation {
      inherit pname version src;
      sourceRoot = ".";

      dontConfigure = true;
      dontBuild = true;
      dontFixup = true;

      installPhase = ''
        runHook preInstall

        if [ -d "${version}" ] && [ -f "${version}/boot-${modDirVersion}.tar.gz" ]; then
          cd "${version}"
        fi
        test -f "boot-${modDirVersion}.tar.gz"

        mkdir -p "$out/dtbs" "$out/lib/modules" boot

        # vmlinuz-* is already the uncompressed arm64 Image that booti wants.
        tar -xf "boot-${modDirVersion}.tar.gz" -C boot
        install -Dm644 "boot/vmlinuz-${modDirVersion}"    "$out/Image"
        install -Dm644 "boot/config-${modDirVersion}"     "$out/config"
        install -Dm644 "boot/System.map-${modDirVersion}" "$out/System.map"

        tar -xf "modules-${modDirVersion}.tar.gz" -C "$out/lib/modules" --no-same-owner --no-same-permissions
        rm -f "$out/lib/modules/${modDirVersion}/build" "$out/lib/modules/${modDirVersion}/source"
        # nixpkgs' module aggregator expects this file to exist
        touch "$out/lib/modules/${modDirVersion}/modules.cer"

        for dtb_tar in dtb-*-"${modDirVersion}".tar.gz; do
          [ -e "$dtb_tar" ] || continue
          family="''${dtb_tar#dtb-}"
          family="''${family%-"${modDirVersion}".tar.gz}"
          mkdir -p "$out/dtbs/$family"
          tar -xf "$dtb_tar" -C "$out/dtbs/$family" --no-same-owner --no-same-permissions
        done

        test -n "$(find "$out/dtbs" -name '*.dtb' -print -quit)"
        test -f "$out/lib/modules/${modDirVersion}/modules.dep"

        runHook postInstall
      '';

      passthru =
        {
          inherit modDirVersion;
          configfile = configFile;
          target = "Image";
          baseVersion = version;
          kernelOlder = lib.versionOlder version;
          kernelAtLeast = lib.versionAtLeast version;
          buildDTBs = true;
          # NixOS skips its `requiredKernelConfig` assertions for kernels that have
          # `features` (it assumes nixpkgs kernels).
          features = {};
          config = parseConfig configFile;
          isZen = false;
          isHardened = false;
          isLibre = false;
        }
        // passthru;

      meta = {
        inherit description;
        homepage = "https://github.com/ophub/kernel";
        license = lib.licenses.gpl2Only;
        platforms = ["aarch64-linux"];
      };
    }
)
