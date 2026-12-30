{ nixpkgs, modulesPath, interface }:
[
  (nixpkgs + "/nixos/modules/misc/assertions.nix")
  (nixpkgs + "/nixos/modules/misc/meta.nix")
  (modulesPath + "/misc/lib.nix")
  (modulesPath + "/misc/version.nix")
  (modulesPath + "/misc/submodule-support.nix")
  # Keep the home options and imports, not session setup or package installation.
  (interface (modulesPath + "/home-environment.nix"))
  (modulesPath + "/files.nix")
  (import ./xdg.nix { inherit interface; })
  (modulesPath + "/programs/helix.nix")
  # Portage owns Helix; use HM's XDG renderer without installing a package.
  ({ lib, ... }: { programs.helix.package = lib.mkDefault null; })
  ./programs/xonsh.nix
]
