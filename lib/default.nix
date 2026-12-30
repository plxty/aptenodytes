{ nixpkgs, home-manager }:
let
  lib = import (nixpkgs + "/lib");
  mkPkgs = args: import ../pkgs/top-level ({
    # The lock pins module sources, not the host tools used by native builders.
    toolchainId = "gentoo-native-v1";
  } // args // { inherit lib nixpkgs; });
in
{
  inherit mkPkgs;
  gentooSystem = import ./eval-config.nix { inherit lib nixpkgs home-manager mkPkgs; };

  homeConfigurations = hosts:
    let
      project = hostName: host: lib.mapAttrs' (key: user:
        lib.nameValuePair "${key}@${hostName}" {
          config = user;
          homeFiles = import ./home-files.nix { inherit lib user; inherit (host) pkgs; };
        }
      ) host.config.home-manager.users;
    in lib.zipAttrsWith (name: homes:
      if builtins.length homes == 1 then builtins.head homes
      else throw "Ambiguous home configuration: ${name}"
    ) (lib.mapAttrsToList project hosts);
}
