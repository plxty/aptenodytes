{ interface }:
{ config, lib, modulesPath, ... }:
let
  cfg = config.xdg;
  xdg = interface (modulesPath + "/misc/xdg/default.nix");
  defaultConfigHome = "${config.home.homeDirectory}/.config";
in
{
  # Keep HM's file type and all XDG declarations. The imported modules
  # also need interface-only wrappers: they can install packages, set
  # session variables, and generate files outside this adapter's scope.
  imports = [
    (lib.mirrorFunctionArgs xdg (args:
      let upstream = xdg args;
      in upstream // { imports = map interface upstream.imports; }
    ))
  ];

  # Match HM's default, including its environment fallback for legacy homes.
  xdg.configHome = lib.mkOptionDefault (
    let legacyConfigHome = builtins.getEnv "XDG_CONFIG_HOME";
    in if !cfg.enable && lib.versionOlder config.home.stateVersion "20.09" && legacyConfigHome != ""
      then legacyConfigHome
      else defaultConfigHome
  );

  # Build only explicit configuration files, not HM's other XDG file
  # trees or its unconditional cache and state .keep files.
  home.file = lib.mapAttrs' (name: file: lib.nameValuePair "${cfg.configHome}/${name}" file) cfg.configFile;
}
