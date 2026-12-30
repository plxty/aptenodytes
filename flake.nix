{
  description = "Gentoo system configurations for aptenodytes";

  # Only module sources and pure libraries are consumed, never the package set.
  inputs.nixpkgs.url = "git+https://github.com/NixOS/nixpkgs?rev=b15d11fcd5309679358f1572db25f4228d442cda";

  inputs.home-manager = {
    url = "git+https://github.com/nix-community/home-manager?rev=8f0de8fd48aba2406b21f8b00e989374415726c8";
    flake = false;
  };

  outputs = { nixpkgs, home-manager, ... }:
    let
      lib = import ./lib { inherit nixpkgs home-manager; };
      evil = lib.gentooSystem {
        system = "x86_64-linux";
        modules = [ ./profiles/iglu/evil ];
      };
      gentooConfigurations = { inherit evil; };
    in
    {
      inherit lib gentooConfigurations;
      homeConfigurations = lib.homeConfigurations gentooConfigurations;
      checks.${evil.pkgs.system} = import ./tests { inherit evil; api = lib; };
    };
}
