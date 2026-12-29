{ lib, nixpkgs }:
let
  nixos = path: nixpkgs + "/nixos/modules/${path}.nix";
  # Keep the full interface and imports of modules whose implementation owns
  # NixOS kernel defaults, firewall or resolver state. Those definitions are
  # not dormant just because Gentoo supplies a different service.
  interface = name:
    let
      path = nixos name;
      module = import path;
    in lib.mirrorFunctionArgs module (args: (module args) // {
      _file = path;
      key = toString path;
      config = { };
    });
in
map nixos [
  "misc/assertions"
  "misc/extra-arguments"
  "misc/meta"
  "system/build"
  "system/boot/networkd"
  "services/networking/pppd"
  "services/networking/mihomo"
] ++ map interface [
  "config/sysctl"
  "services/networking/dnsmasq"
  "services/networking/nftables"
] ++ [
  ./system-base.nix
  ./config/portage.nix
  ./services/networking/mihomo.nix
  ./system/etc/etc.nix
  ./system/activation/top-level.nix
  ./system/activation/switchable-system.nix
  ./networkd.nix
  ./pppd.nix
  ./router.nix
]
