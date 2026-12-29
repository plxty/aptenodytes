{ api, pkgs }:
let
  lib = pkgs.lib;
  succeeds = value: (builtins.tryEval (builtins.deepSeq value true)).success;
  system = modules: api.mkSystem { inherit pkgs modules; };
  example = system [ ../examples/networkd.nix ];
  router = system [ ../examples/router.nix ];
  enabled = { systemd.network.enable = true; };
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
  customTrigger = pkgs.writeText "custom-trigger" "changed";
  overridden = system [ ../examples/networkd.nix {
    environment.etc."systemd/network/50-lo.network".source = lib.mkForce replacement;
    systemd.services.systemd-networkd.reloadTriggers = [ customTrigger ];
  } ];
  namedTable = system [ enabled {
    systemd.network.config.routeTables.uplink = 100;
    systemd.network.networks."50-test" = {
      matchConfig.Name = "test0";
      routes = [{ Destination = "0.0.0.0/0"; Table = "uplink"; }];
    };
  } ];
  networkFiles = lib.filterAttrs (name: _: lib.hasPrefix "usr/lib/systemd/network/" name)
    example.manifest.files;
in
{
  networkdNativeSystemd = pkgs.systemd.isNative && toString pkgs.systemd == "/usr"
    && !(pkgs.systemd ? drvPath);
  networkdHasElevenFiles = builtins.length (builtins.attrNames networkFiles) == 11;
  networkdRouteOrderPreserved = map (route: route.Destination)
    example.config.systemd.network.networks."50-lo".routes == [ "198.18.0.0/15" "0.0.0.0/0" ];
  networkdRulePreserved = example.config.systemd.network.networks."50-lo".routingPolicyRules
    == [{ FirewallMark = "0xfeedc1a5"; Priority = 100; Table = 100; }];
  networkdUsesNativeDropins = example.manifest.files ? "etc/systemd/system/systemd-networkd.service.d/overrides.conf"
    && !(example.manifest.files ? "etc/systemd/system/systemd-networkd.service");
  networkdNativeSockets = example.manifest.files ? "etc/systemd/system/systemd-networkd.socket.d/overrides.conf"
    && example.manifest.files ? "etc/systemd/system/systemd-networkd-varlink-metrics.socket.d/overrides.conf";
  networkdVendorAlias = example.manifest.links."etc/systemd/system/dbus-org.freedesktop.network1.service"
    == "/usr/lib/systemd/system/systemd-networkd.service";
  networkdVendorEnablement = example.manifest.links."etc/systemd/system/multi-user.target.wants/systemd-networkd.service"
    == "/usr/lib/systemd/system/systemd-networkd.service";
  networkdVendorMask = masked.manifest.files."etc/systemd/system/systemd-networkd-wait-online.service" == "/dev/null"
    && !(masked.manifest.files ? "etc/systemd/system/systemd-networkd-wait-online.service.d/overrides.conf");
  networkdLinkWithoutDaemon = linkOnly.manifest.files ? "usr/lib/systemd/network/30-test.link"
    && linkOnly.manifest.vendorUnits == [ ] && linkOnly.manifest.services == { };
  networkdNoEtcDuplicates = !(example.manifest.files ? "etc/systemd/network/50-lo.network");
  networkdExtraEtcPreserved = extraFile.manifest.files ? "etc/systemd/network/99-extra.network"
    && !(extraFile.manifest.files ? "usr/lib/systemd/network/99-extra.network");
  networkdSourceOverridePreserved = overridden.manifest.files."usr/lib/systemd/network/50-lo.network"
    == toString replacement;
  networkdSourceOverrideReloads = builtins.elem (toString replacement)
    overridden.manifest.services."systemd-networkd.service".reloadTriggers
    && builtins.elem (toString customTrigger) overridden.manifest.services."systemd-networkd.service".reloadTriggers;
  networkdNamedTablesStayNative = lib.hasInfix "Table=uplink"
    namedTable.config.systemd.network.units."50-test.network".text
    && !namedTable.config.networking.iproute2.enable;
  networkdVendorDropinAllowed = succeeds (system [ enabled {
    systemd.services.systemd-networkd.overrideStrategy = "asDropin";
  } ]).artifact.drvPath;
  networkdInitrdRejected = !(succeeds (system [{
    boot.initrd.enable = true;
  }]).artifact.drvPath);
  networkdInitrdNetworkRejected = !(succeeds (system [{
    boot.initrd.systemd.network.enable = true;
  }]).artifact.drvPath);
  networkdResolverRejected = !(succeeds (system [ enabled {
    services.resolved.enable = true;
  } ]).artifact.drvPath);
  networkdIPRoute2GenerationRejected = !(succeeds (system [ enabled {
    systemd.network.config = { addRouteTablesToIPRoute2 = true; routeTables.uplink = 100; };
  } ]).artifact.drvPath);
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
