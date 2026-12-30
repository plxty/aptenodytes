{ lib, ... }:
let
  defaults = path: lib.mapAttrsRecursive (_: lib.mkDefault) (builtins.fromTOML (builtins.readFile path));
in
{
  programs.helix = {
    enable = lib.mkDefault true;
    settings = defaults ./helix/config.toml;
    languages = defaults ./helix/languages.toml;
  };
}
