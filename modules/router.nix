# Take only the upstream option declarations. Their config sections install
# packages, manage accounts/resolvconf, or introduce NixOS-wide kernel defaults.
{ config, lib, pkgs, nixpkgs, ... }:
let
  optionsOf = path: (import (nixpkgs + "/nixos/modules/${path}") {
    inherit config lib pkgs;
  }).options;
  sysctl = lib.filterAttrs (_: value: value != null) config.boot.kernel.sysctl;
  dnsmasq = config.services.dnsmasq;
  nftables = config.networking.nftables;

  # Track the final source, including explicit environment.etc overrides.
  vendorConfig = { unit, file, contents, service ? { } }: {
    environment.etc.${file} = contents;
    systemd.additionalUpstreamSystemUnits = [ "${unit}.service" ];
    systemd.services.${unit} = {
      enableDefaultPath = false;
      restartTriggers = [ config.environment.etc.${file}.source ];
    } // service;
  };
  # Gentoo's load helper handles flushing. Give it the ridgeni include rather
  # than depending on (or overwriting) mutable /var/lib/nftables/rules-save.
  rulesSave = pkgs.writeText "rules-save" ''
    include "/etc/nftables.rules.d/*.rules"
  '';
in
{
  options = {
    boot.kernel.sysctl = (optionsOf "config/sysctl.nix").boot.kernel.sysctl;
    services.dnsmasq = {
      inherit ((optionsOf "services/networking/dnsmasq.nix").services.dnsmasq)
        enable settings configFile;
    };
    networking.nftables = {
      inherit ((optionsOf "services/networking/nftables.nix").networking.nftables)
        enable ruleset;
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (sysctl != { }) (vendorConfig {
      unit = "systemd-sysctl";
      file = "sysctl.d/00-router.conf";
      contents.text = lib.concatLines (lib.mapAttrsToList (key: value:
        "${key} = ${if value == false then "0" else toString value}"
      ) sysctl);
    }))
    (lib.mkIf dnsmasq.enable (vendorConfig {
      unit = "dnsmasq";
      file = "dnsmasq.conf";
      contents.source = lib.mkDefault dnsmasq.configFile;
      service.wantedBy = [ "multi-user.target" ];
    }))
    (lib.mkIf nftables.enable (vendorConfig {
      unit = "nftables-load";
      file = "nftables.rules.d/00-route.rules";
      contents = { text = nftables.ruleset; mode = "0400"; };
      service = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = [ "" "/usr/libexec/nftables/nftables.sh load ${rulesSave}" ];
      };
    }))
    {
      assertions = [{
        assertion = !nftables.enable || lib.trim nftables.ruleset != "";
        message = "networking.nftables.enable requires a nonempty ruleset.";
      }];
    }
  ];
}
