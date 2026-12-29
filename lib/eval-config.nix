{ lib, nixpkgs, mkPkgs }:
{
  system ? "x86_64-linux",
  pkgs ? mkPkgs { inherit system; },
  modules,
  specialArgs ? { },
}:
# Use the NixOS evaluator (including extendModules), but not its package set,
# boot stack or activation scripts. Gentoo supplies the native executables.
import (nixpkgs + "/nixos/lib/eval-config.nix") {
  inherit lib modules;
  system = null;
  baseModules = import ../modules/module-list.nix { inherit lib nixpkgs; };
  extraModules = [ { _module.args.pkgs = pkgs; } ];
  specialArgs = { inherit nixpkgs; modulesPath = toString ../modules; } // specialArgs;
}
