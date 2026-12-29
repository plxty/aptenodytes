{ nixpkgs }:
[
  (nixpkgs + "/nixos/modules/misc/assertions.nix")
  (nixpkgs + "/nixos/modules/misc/extra-arguments.nix")
  (nixpkgs + "/nixos/modules/misc/meta.nix")
  ./system-base.nix
  ./config/portage.nix
  ./system/etc/etc.nix
  ./system/activation/top-level.nix
  ./system/activation/switchable-system.nix
  ./networkd.nix
  ./pppd.nix
  ./router.nix
]
