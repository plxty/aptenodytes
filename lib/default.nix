{ nixpkgs }:
let
  lib = import (nixpkgs + "/lib");
  mkPkgs = args: import ../pkgs/top-level ({
    # The lock pins module sources, not the host tools used by native builders.
    toolchainId = "gentoo-native-v1";
  } // args // { inherit lib nixpkgs; });
in
{
  inherit mkPkgs;
  gentooSystem = import ./eval-config.nix { inherit lib nixpkgs mkPkgs; };
}
