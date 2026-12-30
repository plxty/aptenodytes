{ lib, pkgs, components, succeeds, system }:
let
  networkd = system [ components.networkd ];
  router = system [ ../profiles/iglu/evil ];
  enabled = { systemd.network.enable = true; };
  # These upstream interfaces have no Gentoo installer.
  unused = {
    users.users.demo = {
      isNormalUser = true;
      openssh.authorizedPrincipals = [ "operator" ];
    };
    boot.initrd = {
      enable = true;
      kernelModules = [ "af_packet" ];
      network.enable = true;
      systemd.services.demo.wantedBy = [ "initrd.target" ];
    };
    networking.nameservers = [ "192.0.2.1" ];
    services.resolved.enable = true;
    networking.iproute2 = { enable = true; rttablesExtraConfig = "100 test"; };
  };
  defaultWait = system [ enabled ];
  waitCommand = result: result.config.systemd.services.systemd-networkd-wait-online.serviceConfig.ExecStart;
  masked = system [ enabled { systemd.network.wait-online.enable = false; } ];
  linkOnly = system [{
    systemd.network.links."30-test" = {
      matchConfig.MACAddress = "00:11:22:33:44:55";
      linkConfig.Name = "test0";
    };
  }];
  extraFile = system [ enabled {
    environment.etc."systemd/network/99-extra.network".text = "[Match]\nName=extra\n";
  } ];
  replacement = pkgs.writeText "replacement-network" "[Match]\nName=replacement\n";
  bridgeSource = pkgs.writeText "replacement-bridge" "[NetDev]\nName=br-lan\nKind=bridge\n";
  linkSource = pkgs.writeText "replacement-link" "[Link]\nName=lan0\n";
  customTrigger = pkgs.writeText "custom-trigger" "changed";
  overridden = system [ components.networkd {
    environment.etc."systemd/network/50-lo.network".source = lib.mkForce replacement;
    environment.etc."systemd/network/00-br-lan.netdev".source = lib.mkForce bridgeSource;
    environment.etc."systemd/network/30-eth0.link".source = lib.mkForce linkSource;
    systemd.services.systemd-networkd.reloadTriggers = [ customTrigger ];
  } ];
  inherit (overridden.manifest.services."systemd-networkd.service") reloadTriggers restartTriggers;
  namedTable = system [ enabled {
    systemd.network.config.routeTables.uplink = 100;
    systemd.network.networks."50-test" = {
      matchConfig.Name = "test0";
      routes = [{ Destination = "0.0.0.0/0"; Table = "uplink"; }];
    };
  } ];
  networkFiles = lib.filterAttrs (name: _: lib.hasPrefix "usr/lib/systemd/network/" name)
    networkd.manifest.files;
in
{
  networkdNativeSystemd = pkgs.systemd.isNative && toString pkgs.systemd == "/usr"
    && !(pkgs.systemd ? drvPath);
  networkdWaitFollowsDHCPDefault = defaultWait.config.networking.useDHCP
    && waitCommand defaultWait == [ "" ''/usr/lib/systemd/systemd-networkd-wait-online "--timeout=120" "--any"'' ];
  networkdWaitPolicyIsHostLocal = !networkd.config.networking.useDHCP
    && waitCommand networkd == [ "" ''/usr/lib/systemd/systemd-networkd-wait-online "--timeout=120"'' ]
    && waitCommand (system [ enabled { networking.useDHCP = lib.mkDefault false; } ]) == waitCommand networkd;
  networkdHasElevenFiles = builtins.length (builtins.attrNames networkFiles) == 11;
  networkdRouteOrderPreserved = map (route: route.Destination)
    networkd.config.systemd.network.networks."50-lo".routes == [ "198.18.0.0/15" "0.0.0.0/0" ];
  networkdRulePreserved = networkd.config.systemd.network.networks."50-lo".routingPolicyRules
    == [{ FirewallMark = "0xfeedc1a5"; Priority = 100; Table = 100; }];
  networkdUsesNativeDropins = networkd.manifest.files ? "etc/systemd/system/systemd-networkd.service.d/overrides.conf"
    && !(networkd.manifest.files ? "etc/systemd/system/systemd-networkd.service");
  networkdNativeSockets = networkd.manifest.files ? "etc/systemd/system/systemd-networkd.socket.d/overrides.conf"
    && networkd.manifest.files ? "etc/systemd/system/systemd-networkd-varlink-metrics.socket.d/overrides.conf";
  networkdVendorEnablement = networkd.manifest.systemd.enable == [
    "systemd-networkd-varlink-metrics.socket"
    "systemd-networkd-wait-online.service"
    "systemd-networkd.service"
    "systemd-networkd.socket"
  ];
  networkdVendorMask = masked.manifest.files."etc/systemd/system/systemd-networkd-wait-online.service" == "/dev/null"
    && !(masked.manifest.files ? "etc/systemd/system/systemd-networkd-wait-online.service.d/overrides.conf")
    && !(builtins.elem "systemd-networkd-wait-online.service" masked.manifest.systemd.enable);
  networkdLinkWithoutDaemon = linkOnly.manifest.files ? "usr/lib/systemd/network/30-test.link"
    && linkOnly.manifest.vendorUnits == [ ] && linkOnly.manifest.services == { };
  networkdNoEtcDuplicates = !(networkd.manifest.files ? "etc/systemd/network/50-lo.network");
  networkdExtraEtcPreserved = extraFile.manifest.files ? "etc/systemd/network/99-extra.network"
    && !(extraFile.manifest.files ? "usr/lib/systemd/network/99-extra.network");
  networkdSourceOverridePreserved = overridden.manifest.files."usr/lib/systemd/network/50-lo.network"
    == toString replacement;
  networkdSourceOverrideReloads = builtins.elem (toString replacement) reloadTriggers
    && builtins.elem (toString customTrigger) reloadTriggers;
  networkdBridgeOverrideReloads = builtins.elem (toString bridgeSource) reloadTriggers
    && !(builtins.elem (toString bridgeSource) restartTriggers);
  networkdLinkOverrideRestarts = builtins.elem (toString linkSource) restartTriggers
    && !(builtins.elem (toString linkSource) reloadTriggers);
  networkdNamedTablesStayNative = lib.hasInfix "Table=uplink"
    namedTable.config.systemd.network.units."50-test.network".text
    && !(namedTable.manifest.files ? "etc/iproute2/rt_tables.d/nixos.conf");
  networkdVendorDropinAllowed = succeeds (system [ enabled {
    systemd.services.systemd-networkd.overrideStrategy = "asDropin";
  } ]).artifact.drvPath;
  networkdUnusedOptionsStayNative = builtins.all (base:
    let result = system [ base unused ];
    in result.config.users.users.demo.openssh.authorizedPrincipals == [ "operator" ]
      && result.config.services.resolved.settings.Resolve.DNS == [ "192.0.2.1" ]
      && result.artifact.drvPath == (system [ base ]).artifact.drvPath
  ) [ { } enabled ];
  networkdUnsafeFilenameRejected = !(succeeds (system [ enabled {
    systemd.network.networks."../escape".matchConfig.Name = "test0";
  } ]).artifact.drvPath);
  networkdNonNativePackageRejected = !(succeeds (system [ enabled {
    systemd.package = pkgs.writeTextDir "lib/systemd/not-native" "";
  } ]).artifact.drvPath);
  networkdCombinedWithPPP = router.manifest.files ? "etc/ppp/peers/ppp-wan"
    && router.manifest.files ? "usr/lib/systemd/network/55-ppp-wan.network"
    && router.manifest.files ? "etc/systemd/system/pppd@ppp-wan.service";
}
