{ lib, pkgs, components, succeeds, system }:
let
  disabled = system [{
    boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = null;
    services.dnsmasq.settings.domain = "example.org";
    networking.nftables.ruleset = "table inet test {}";
  }];
  custom = system [{
    boot.kernel.sysctl = {
      "test.bool" = false;
      "test.int" = 42;
      "test.null" = null;
      "test.string" = "1 2 3";
    };
  }];
  replacement = pkgs.writeText "replacement-dnsmasq" "port=0\n";
  overridden = system [ components.dnsmasq {
    environment.etc."dnsmasq.conf".source = replacement;
    systemd.services.dnsmasq.restartTriggers = [ "/etc/hosts" ];
  } ];
in
{
  disabledRouterFilesAbsent = disabled.manifest.files == { }
    && disabled.manifest.vendorUnits == [ ] && disabled.manifest.services == { };
  sysctlNoImplicitDefaults = custom.config.environment.etc."sysctl.d/00-router.conf".text == ''
    test.bool = 0
    test.int = 42
    test.string = 1 2 3
  '';
  dnsmasqSourceOverride = overridden.manifest.files."etc/dnsmasq.conf" == toString replacement
    && lib.all (path: builtins.elem path overridden.manifest.services."dnsmasq.service".restartTriggers)
      [ (toString replacement) "/etc/hosts" ];
  dnsmasqInvalidServersRejected = !(succeeds (system [{
    services.dnsmasq = { enable = true; settings.server = 123; };
  }]).artifact.drvPath);
  nftablesEmptyRulesetRejected = !(succeeds (system [{
    networking.nftables = { enable = true; ruleset = " \n"; };
  }]).artifact.drvPath);
  nftablesLoaderCanBeMasked = (system [ components.nftables {
    systemd.services.nftables-load.enable = false;
  } ]).manifest.files."etc/systemd/system/nftables-load.service" == "/dev/null";
}
