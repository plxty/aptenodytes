{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  etcFile = types.submodule ({ name, config, options, ... }: {
    options = {
      text = mkOption { type = types.nullOr types.lines; default = null; };
      mode = mkOption { type = types.strMatching "0[0-7]{3}"; default = "0644"; };
      source = mkOption {
        type = types.path;
        description = "Generated configuration file or an explicit source.";
      };
    };
    config.source = lib.mkIf (config.text != null) (
      let fileName = lib.strings.sanitizeDerivationName (baseNameOf name);
      in lib.mkDerivedConfig options.text (pkgs.writeText fileName)
    );
  });
in
{
  options = {
    environment.etc = mkOption { type = types.attrsOf etcFile; default = { }; };
    system.configurationManifest = mkOption {
      type = types.attrs;
      internal = true;
      readOnly = true;
    };
  };

  config = {
    system.configurationManifest = import ../../../lib/system-manifest.nix { inherit lib config; };
    system.build.etc = pkgs.configurationTree {
      name = "gentoo-${config.system.name}-etc";
      manifest = config.system.configurationManifest;
    };
  };
}
