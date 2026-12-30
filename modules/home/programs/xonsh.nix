{ config, lib, ... }:
let
  cfg = config.programs.xonsh;
in
{
  options.programs.xonsh = {
    enable = lib.mkEnableOption "user Xonsh configuration";

    initExtra = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Text for the user's Xonsh startup file.";
    };
  };

  # Unlike the NixOS module, do not install or register a system shell.
  config = lib.mkIf cfg.enable {
    xdg.configFile."xonsh/rc.xsh".text = cfg.initExtra;
  };
}
