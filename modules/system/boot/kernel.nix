{ config, lib, kernelConfigModule, ... }:
let
  inherit (config.boot) kernelParams kernelPatches;
  # Use the NixOS structured kernel option types, not its kernel derivation.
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

  fragment = index: patch:
    let
      name = patch.name or "";
      order = lib.fixedWidthNumber 4 index;
      settings = (lib.evalModules {
        modules = [ kernelConfigModule { settings = patch.structuredExtraConfig; } ];
      }).config.settings;
    in if builtins.match "[a-zA-Z0-9_+.-]+" name == null then
      throw "boot.kernelPatches requires a safe fragment name"
    else if (patch.patch or null) != null || patch ? extraConfig || !(patch ? structuredExtraConfig) then
      throw "boot.kernelPatches.${name}: use patch = null and structuredExtraConfig; Gentoo owns kernel sources"
    else lib.nameValuePair "kernel/config.d/${order}-${name}.config" {
      text = lib.concatStrings (lib.mapAttrsToList render settings);
    };
in
{
  config.environment.etc = lib.mkIf config.boot.kernel.enable (
    lib.optionalAttrs (kernelParams != [ ]) {
      "kernel/cmdline".text = "${lib.concatStringsSep " " kernelParams}\n";
    } // builtins.listToAttrs (lib.imap0 fragment kernelPatches)
  );
}
