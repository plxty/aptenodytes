{
  description = "Gentoo system configurations for aptenodytes";

  # Only module sources and pure libraries are consumed, never the package set.
  inputs.nixpkgs.url = "git+https://github.com/NixOS/nixpkgs?rev=b15d11fcd5309679358f1572db25f4228d442cda";

  outputs = { nixpkgs, ... }:
    let
      lib = import ./lib { inherit nixpkgs; };
      evil = lib.gentooSystem {
        system = "x86_64-linux";
        modules = [ ./profiles/iglu/evil ];
      };
    in
    {
      inherit lib;
      gentooConfigurations.evil = evil;
      checks.${evil.pkgs.system} = import ./tests { inherit evil; api = lib; };
    };
}
