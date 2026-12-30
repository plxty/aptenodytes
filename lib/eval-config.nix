{ lib, nixpkgs, home-manager, mkPkgs }:
{
  system ? "x86_64-linux",
  pkgs ? mkPkgs { inherit system; },
  kind ? "native",
  modules,
  specialArgs ? { },
}:
let
  baseModules = import ../modules/module-list.nix { inherit lib nixpkgs home-manager kind; };
  extraModules = [ { _module.args.pkgs = pkgs; } ];
  args = { inherit nixpkgs; gentooModulesPath = toString ../modules; } // specialArgs // {
    gentooTarget = { inherit kind; inherit (pkgs) system; };
  };

  # Keep the same convenience attributes on Prefix and native hosts.
  # The selected module list fixes the target, including across extensions.
  withExtraAttrs = result: result // {
    inherit lib;
    inherit (result._module.args) pkgs;
    extendModules = ext: withExtraAttrs (result.extendModules (ext // {
      specialArgs = removeAttrs (ext.specialArgs or { }) [ "gentooTarget" ];
    }));
  };
in
if kind == "native" && !lib.hasSuffix "-linux" pkgs.system then
  throw "Native Gentoo requires a Linux target, got ${pkgs.system}; use kind = \"prefix\" for Darwin"
else if kind == "native" then
  # Leave modulesPath (including relative disabledModules) to NixOS.
  withExtraAttrs (import (nixpkgs + "/nixos/lib/eval-config.nix") {
    inherit lib modules baseModules extraModules;
    system = null;
    specialArgs = args;
  })
else if kind == "prefix" then
  withExtraAttrs (lib.evalModules {
    modules = baseModules ++ extraModules ++ modules;
    specialArgs = args;
  })
else throw "Unknown Gentoo installation kind: ${kind}"
