{ lib, pkgs, components, succeeds, system }:
let
  disabled = system [{
    boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = null;
    services.dnsmasq.settings.domain = "example.org";
    networking.nftables.rulesetFile = throw "disabled nftables evaluated rulesetFile";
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
  noDnsmasq = system [ components.dnsmasq { services.dnsmasq.enable = lib.mkForce false; } ];
  noResolver = system [ components.dnsmasq { services.dnsmasq.resolveLocalQueries = false; } ];
  leavesResolverAlone = result: !(result.manifest.files ? "etc/resolv.conf")
    && !(builtins.elem "systemd-resolved.service" result.manifest.systemd.disable);

  nft = settings: system [{
    networking.nftables = { enable = true; checkRuleset = false; } // settings;
  }];
  rules = result: result.config.environment.etc."nftables.rules.d/00-route.rules".text;
  tables = {
    filter = { name = "renamed"; family = "inet"; content = "chain input {}"; };
    ignored.enable = false;
  };
  tablesOnly = nft { inherit tables; flushRuleset = true; };
  inline = "table ip inline {}";
  mixed = nft { inherit tables; ruleset = inline; rulesetFile = "/etc/local.nft"; };
  rulesetFile = ./fixtures/evil/00-route.rules;
  included = nft { inherit rulesetFile; };
  flattened = nft { inherit rulesetFile; flattenRulesetFile = true; };
in
{
  disabledRouterFilesAbsent = disabled.manifest.files == { }
    && disabled.manifest.vendorUnits == [ ] && disabled.manifest.services == { };
  sysctlNoImplicitDefaults = custom.config.environment.etc."sysctl.d/90-router.conf".text == ''
    test.bool = 0
    test.int = 42
    test.string = 1 2 3
  '' && !(custom.manifest.files ? "etc/sysctl.d/00-router.conf");
  dnsmasqSourceOverride = overridden.manifest.files."etc/dnsmasq.conf" == toString replacement
    && lib.all (path: builtins.elem path overridden.manifest.services."dnsmasq.service".restartTriggers)
      [ (toString replacement) "/etc/hosts" ];
  dnsmasqDisabledLeavesResolverAlone = leavesResolverAlone noDnsmasq
    && !(noDnsmasq.manifest.files ? "etc/dnsmasq.conf") && noDnsmasq.manifest.services == { };
  dnsmasqWithoutLocalQueries = leavesResolverAlone noResolver
    && noResolver.manifest.files ? "etc/dnsmasq.conf"
    && builtins.elem "dnsmasq.service" noResolver.manifest.systemd.enable;
  dnsmasqLocalQueriesByDefault = lib.hasInfix "nameserver 127.0.0.1\n"
    overridden.config.environment.etc."resolv.conf".text
    && builtins.elem "systemd-resolved.service" overridden.manifest.systemd.disable;
  dnsmasqInvalidServersRejected = !(succeeds (system [{
    services.dnsmasq = { enable = true; settings.server = 123; };
  }]).artifact.drvPath);
  nftablesEmptyRulesetRejected = !(succeeds (nft { ruleset = " \n"; }).artifact.drvPath);
  nftablesEnabledTables = succeeds tablesOnly.artifact.drvPath && rules tablesOnly == ''
    table inet renamed {
      chain input {}
    }
  '';
  nftablesInputOrder = succeeds mixed.artifact.drvPath && rules mixed == ''
    table inet renamed {
      chain input {}
    }

    table ip inline {}
    include "/etc/local.nft"
  '';
  nftablesIncludedFile = succeeds included.artifact.drvPath && builtins.hasContext (rules included)
    && rules included == "include \"${rulesetFile}\"\n";
  nftablesFlattenedFile = succeeds flattened.artifact.drvPath
    && rules flattened == builtins.readFile rulesetFile;
  nftablesNativeFlushRequired = !(succeeds (nft { ruleset = inline; flushRuleset = false; }).artifact.drvPath)
    && !(succeeds (nft { inherit tables; }).artifact.drvPath);
  nftablesStopDeletionsRejected = !(succeeds (nft {
    ruleset = inline; extraDeletions = "delete table ip inline";
  }).artifact.drvPath);
  nftablesBuildCheckRequiresOptOut = !(succeeds (system [{
    networking.nftables = { enable = true; ruleset = inline; };
  }]).artifact.drvPath);
  nftablesLoaderCanBeMasked = (system [ components.nftables {
    systemd.services.nftables-load.enable = false;
  } ]).manifest.files."etc/systemd/system/nftables-load.service" == "/dev/null";
}
