{ config, lib, kernelConfigModule, ... }:
let
  inherit (config.boot) kernelParams kernelPatches;
  patches = map (patch:
    let name = patch.name or "";
    in if !builtins.isString name || builtins.match "[a-zA-Z0-9_+.-]+" name == null then
      throw "boot.kernelPatches requires a safe fragment name"
    else if builtins.attrNames patch != [ "name" "patch" "structuredExtraConfig" ] || patch.patch != null then
      throw "boot.kernelPatches.${name}: only name, patch = null and structuredExtraConfig are supported; Gentoo owns kernel sources"
    else patch
  ) kernelPatches;

  # As in nixpkgs' generic kernel builder, merge all patches in one evaluation.
  # Gentoo supplies the base config; its merge_config.sh cannot resolve Nix priorities.
  settings = (lib.evalModules {
    modules = [ kernelConfigModule ] ++ map (patch: {
      _file = "boot.kernelPatches.${patch.name}";
      settings = patch.structuredExtraConfig;
    }) patches;
  }).config.settings;
  fragmentName = if builtins.length patches == 1 then (builtins.head patches).name else "merged";

  render = key: item:
    let
      value = item.freeform;
      literal = if builtins.match "(-?[0-9]+|0x[0-9a-fA-F]+)" value != null
        then value else builtins.toJSON value;
    in if builtins.match "[A-Za-z0-9_]+" key == null || lib.hasPrefix "CONFIG_" key
      then throw "Invalid structured kernel option: ${key}"
    else if value != null then "CONFIG_${key}=${literal}\n"
    else if item.tristate == null then ""
    else if item.tristate == "n" then "# CONFIG_${key} is not set\n"
    else "CONFIG_${key}=${item.tristate}\n";
in
{
  config.environment.etc = lib.mkIf config.boot.kernel.enable (
    lib.optionalAttrs (kernelParams != [ ]) {
      "kernel/cmdline".text = "${lib.concatStringsSep " " kernelParams}\n";
    } // lib.optionalAttrs (patches != [ ]) {
      "kernel/config.d/0000-${fragmentName}.config".text = lib.concatStrings (lib.mapAttrsToList render settings);
    }
  );
}
