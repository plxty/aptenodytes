{ lib, nixpkgs, home-manager, kind }:
let
  nixos = path: nixpkgs + "/nixos/modules/${path}.nix";
  # Retain the complete interface and imports, but not the module's
  # installation logic. Gentoo adapters consume the options they need.
  interface = path:
    let
      module = import path;
    in lib.mirrorFunctionArgs module (args: (module args) // {
      _file = path;
      key = toString path;
      config = { };
    });
in
[
  (import ./home-manager.nix { inherit nixpkgs home-manager interface; })
] ++ map nixos [
  "misc/assertions"
  "misc/meta"
] ++ lib.optionals (kind == "native") ([
  # Keep the native wrapper's options without its systemd activation.
  # Its common.nix import shares the adapted module's key above.
  (interface (home-manager + "/nixos/default.nix"))
] ++ map nixos [
  "misc/extra-arguments"
  "system/build"
  "system/boot/loader/loader"
  "system/boot/networkd"
  "services/networking/pppd"
] ++ map (name: interface (nixos name)) [
  "config/iproute2"
  "config/sysctl"
  "config/users-groups"
  "programs/ssh" # services.openssh.knownHosts aliases programs.ssh.knownHosts
  "security/sudo"
  "services/networking/dnsmasq"
  "services/networking/mihomo"
  "services/networking/nftables"
  "services/networking/ssh/sshd"
  "services/system/dbus"
  "system/boot/initrd-network"
  "system/boot/kernel"
  "system/boot/loader/efi"
  "system/boot/loader/systemd-boot/systemd-boot"
  "system/boot/resolved"
  "system/boot/stage-1"
  "system/boot/systemd"
  "system/boot/systemd/initrd"
  "tasks/network-interfaces"
] ++ [
  ./system-base.nix
  ./config/portage.nix
  ./config/sysctl.nix
  ./security/sudo.nix
  ./services/networking/dnsmasq.nix
  ./services/networking/mihomo.nix
  ./services/networking/nftables.nix
  ./services/networking/pppd.nix
  ./services/networking/ssh/sshd.nix
  { _module.args.kernelConfigModule = nixos "system/boot/kernel_config"; }
  ./system/boot/kernel.nix
  ./system/boot/loader/systemd-boot/systemd-boot.nix
  ./system/boot/networkd.nix
  ./system/etc/etc.nix
  ./system/activation/top-level.nix
  ./system/activation/switchable-system.nix
])
