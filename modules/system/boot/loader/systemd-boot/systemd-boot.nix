{ config, lib, pkgs, ... }:
let
  inherit (config.boot) loader;
  cfg = loader.systemd-boot;
  timeout = if loader.timeout == null then "menu-force" else toString loader.timeout;
in
{
  # Gentoo's installkernel[uki,ukify] owns the UKIs and their filenames.
  # Omit 'default' so systemd-boot selects the UKIs it discovers in /efi/EFI/Linux.
  config = lib.mkIf cfg.enable {
    boot.loader.efi.efiSysMountPoint = lib.mkDefault "/efi";
    assertions = [{
      assertion = loader.efi.efiSysMountPoint == "/efi" && cfg.xbootldrMountPoint == null;
      message = "Gentoo systemd-boot expects a single ESP mounted at /efi.";
    }];
    system.build.loaderConfig = pkgs.writeText "loader.conf" (lib.concatLines (
      [ "timeout ${timeout}" ]
      ++ lib.optional (!cfg.editor) "editor 0"
      ++ [ "console-mode ${toString cfg.consoleMode}" ]
    ));
  };
}
