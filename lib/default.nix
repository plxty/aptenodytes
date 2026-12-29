{ nixpkgs }:
let
  lib = import (nixpkgs + "/lib");
  mkSystem = { pkgs, modules ? [ ], name ? "aptenodytes-system-config" }:
    import ./eval-config.nix { inherit lib nixpkgs pkgs modules name; };
in
{
  inherit mkSystem;
  mkPkgs = args: import ../pkgs/top-level (args // { inherit lib nixpkgs; });

  # Evaluate the full profile together so module merges and destination checks
  # apply across components. The individual packages are independent builds.
  mkProfilePackages = { name, pkgs, components }:
    let
      build = package: modules: (mkSystem {
        inherit pkgs modules;
        name = "aptenodytes-${package}";
      }).artifact;
    in
    { ${name} = build name (builtins.attrValues components); }
    // lib.mapAttrs' (component: module:
      let package = "${name}-${component}";
      in lib.nameValuePair package (build package [ module ])
    ) components;
}
