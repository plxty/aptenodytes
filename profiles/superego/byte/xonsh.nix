{ lib, ... }:
{
  programs.xonsh = {
    enable = lib.mkDefault true;
    initExtra = builtins.readFile ./xonsh/rc.xsh;
  };
}
