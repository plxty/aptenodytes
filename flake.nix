{
  description = "Native Gentoo configuration artifacts for aptenodytes ridgeni profiles";

  # Only module sources and pure libraries are consumed, never the package set.
  inputs.nixpkgs.url = "git+https://github.com/NixOS/nixpkgs?rev=33693d87d79fb2fa9c3c850e96f04b57f462af09";

  outputs = { nixpkgs, ... }:
    let
      api = import ./lib { inherit nixpkgs; };
      system = "x86_64-linux";
      pkgs = api.mkPkgs {
        inherit system;
        # Bump when changing the external host tools/libraries. The lock pins
        # module sources, not the Gentoo environment used by native builders.
        toolchainId = "gentoo-native-v1";
      };
      evil = import ./profiles/iglu/evil;
      packages = api.mkProfilePackages { inherit pkgs; name = "evil"; components = evil; };
      checkPackage = name: artifact: pkgs.runCommand "aptenodytes-${name}-check" { } ''
        /usr/bin/python3 -B ${./.}/tests/integration.py \
          --package ${name} --artifact ${artifact}
        mkdir -p "$out"
      '';
    in
    {
      lib = api;
      packages.${system} = packages // { default = packages.evil; };
      checks.${system} = builtins.mapAttrs checkPackage packages // {
        native-builders = import ./tests/builders.nix { inherit api pkgs; };
        evaluation = import ./tests/check-evaluation.nix { inherit api pkgs evil; };
      };
    };
}
