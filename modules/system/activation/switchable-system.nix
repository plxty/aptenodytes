{ config, lib, pkgs, ... }:
{
  options.system.switch.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Include bin/switch-to-configuration in the system configuration.";
  };

  config.system.systemBuilderCommands = lib.mkIf config.system.switch.enable ''
    mkdir -p "$out/bin"
    {
      printf '#!%s -I\n' ${lib.escapeShellArg pkgs.runtimePython}
      cat ${./switch-to-configuration.py}
    } > "$out/bin/switch-to-configuration"
    chmod +x "$out/bin/switch-to-configuration"
  '';
}
