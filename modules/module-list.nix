{ lib, nixpkgs }:
let
  nixos = path: nixpkgs + "/nixos/modules/${path}.nix";
  # Retain declarations and imports, not NixOS-specific effects (kernel
  # builds, bootloader installation, kernel defaults, firewall, resolver).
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
  "system/boot/loader/loader"
  "system/boot/networkd"
  "services/networking/pppd"
  "services/networking/mihomo"
] ++ map interface [
  "config/sysctl"
  "programs/ssh" # services.openssh.knownHosts aliases programs.ssh.knownHosts
  "security/sudo"
  "services/networking/ssh/sshd"
  "system/boot/kernel"
  "system/boot/loader/efi"
  "system/boot/loader/systemd-boot/systemd-boot"
  "services/networking/dnsmasq"
  "services/networking/nftables"
] ++ [
  ./system-base.nix
  ./config/portage.nix
  ./security/sudo.nix
  ./services/networking/mihomo.nix
  ./services/networking/ssh/sshd.nix
  { _module.args.kernelConfigModule = nixos "system/boot/kernel_config"; }
  ./system/boot/kernel.nix
  ./system/boot/loader/systemd-boot.nix
  ./system/etc/etc.nix
  ./system/activation/top-level.nix
  ./system/activation/switchable-system.nix
  ./networkd.nix
  ./pppd.nix
  ./router.nix
]
