{ config, lib, pkgs, ... }:
let
  inherit (config.boot) loader;
  cfg = loader.systemd-boot;
in
{
  # Gentoo's installkernel[uki,ukify] owns the UKIs and their filenames.
  # systemd-boot discovers them directly in /efi/EFI/Linux.
  config = lib.mkIf cfg.enable {
    boot.loader.efi.efiSysMountPoint = lib.mkDefault "/efi";
    assertions = [{
      assertion = loader.efi.efiSysMountPoint == "/efi" && cfg.xbootldrMountPoint == null;
      message = "Gentoo systemd-boot expects a single ESP mounted at /efi.";
    }];
    system.build.loaderConfig = pkgs.writeText "loader.conf" ''
      default [a-f0-9]+
      timeout ${if loader.timeout == null then "menu-force" else toString loader.timeout}
      console-mode ${cfg.consoleMode}
    '';
  };
}
