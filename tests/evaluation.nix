{ lib, pkgs, components, succeeds, system }:
let
  ppp = components.pppd;
  pppd = system [ ppp ];
  scheduled = system [ ppp {
    systemd.services.pppd-ppp-wan.startAt = "daily";
    systemd.timers.demo.timerConfig.OnCalendar = "weekly";
    systemd.packages = throw "Gentoo does not install units from Nix packages";
  } ];
  manual = system [{
    services.pppd = {
      enable = true;
      peers.dialup = { config = "noauth\n"; autostart = false; };
      peers.disabled.enable = false;
    };
  }];
  overridden = system [ ppp {
    environment.etc."ppp/peers/ppp-wan".source =
      lib.mkForce (pkgs.writeText "replacement-peer" "noauth\n");
  } ];
  install = system [{
    systemd.units."example.service" = {
      text = "[Service]\nExecStart=/usr/bin/true\n";
      aliases = [ "other.service" ];
      requiredBy = [ "basic.target" ];
      upheldBy = [ "multi-user.target" ];
    };
  }];
  environment = system [{
    systemd.globalEnvironment.PREFIX = pkgs.systemd;
    systemd.services.example.serviceConfig.ExecStart = "/usr/bin/true";
  }];
  sourceFile = system [{
    environment.etc.provider.source = ./fixtures/provider;
    systemd.services.example = {
      serviceConfig.ExecStart = "/usr/bin/true";
      restartTriggers = [ ./fixtures/provider ];
      reloadTriggers = [ ./fixtures/provider ];
    };
  }];
in
{
  nativePackagesAreReferences = toString pkgs.ppp == "/usr"
    && pkgs.ppp.isNative && !(pkgs.ppp ? drvPath)
    && lib.getExe pkgs.iproute2 == "/usr/bin/ip";
  noNixPackageFallback = !(pkgs ? hello) && !(pkgs ? stdenv) && pkgs.libredirect.isNative;
  disabledByDefault = (system [ ]).manifest.files == { };
  relativeDisabledModulesUseNixOS = !((system [{
    disabledModules = [ "config/sysctl.nix" ];
  }]).options.boot.kernel ? sysctl);
  localAdaptersHaveSeparatePath = !((system [ ({ gentooModulesPath, ... }: {
    disabledModules = [ (gentooModulesPath + "/config/portage.nix") ];
  }) ]).options ? portage);
  nativeGlobalEnvironment = lib.hasInfix "Environment=\"PREFIX=/usr\""
    environment.config.systemd.units."example.service".text;
  invalidVendorUnitRejected = !(succeeds (system [{
    systemd.additionalUpstreamSystemUnits = [ "bad/name.service" ];
  }]).artifact.drvPath);
  timersAreInterfaceOnly = scheduled.config.systemd.timers.demo.timerConfig.OnCalendar == "weekly"
    && scheduled.artifact.drvPath == pppd.artifact.drvPath;
  forcedTextOverridesSource = (system [
    { environment.etc.demo.text = lib.mkForce "forced"; }
    { environment.etc.demo.source = "/usr/share/demo"; }
  ]).config.environment.etc.demo.source.text == "forced";
  conflictingTextAndSourceRejected = !(succeeds (system [
    { environment.etc.demo.text = "conflict"; }
    { environment.etc.demo.source = "/usr/share/demo"; }
  ]).artifact.drvPath);
  pppInstanceNamePreserved = pppd.manifest.files ? "etc/systemd/system/pppd@ppp-wan.service";
  pppAutostart = pppd.manifest.systemd.enable == [ "pppd@ppp-wan.service" ];
  unitInstallMetadata = install.manifest.systemd.enable == [ "example.service" ]
    && lib.all (line: lib.hasInfix line install.config.systemd.units."example.service".text)
      [ "[Install]" "Alias=other.service" "RequiredBy=basic.target" "UpheldBy=multi-user.target" ];
  conflictingEnablementRejected = !(succeeds (system [ ppp {
    systemd.disabledUnits = [ "pppd@ppp-wan.service" ];
  } ]).artifact.drvPath);
  noNixRuntimeInjection = pppd.config.systemd.services.pppd-ppp-wan.environment.LD_PRELOAD == null
    && pppd.config.systemd.services.pppd-ppp-wan.environment.NIX_REDIRECTS == null;
  manualPeerHasNoPreStart = !(manual.config.systemd.services.pppd-dialup.serviceConfig ? ExecStartPre);
  manualPeerNotEnabled = manual.manifest.systemd.enable == [ ];
  disabledPeerIsAbsent = !(manual.manifest.files ? "etc/ppp/peers/disabled");
  explicitPeerSourcePreserved = overridden.manifest.files."etc/ppp/peers/ppp-wan"
    == toString overridden.config.environment.etc."ppp/peers/ppp-wan".source;
  missingCredentialsRemainExternal = succeeds (system [ ppp {
    services.pppd.peers.ppp-wan.credentialsFile = "/not-installed/ppp-credentials";
  } ]).artifact.drvPath;
  literalSourcesRetainContext = builtins.hasContext sourceFile.manifest.files."etc/provider"
    && sourceFile.manifest.files."etc/provider" == "${./fixtures/provider}";
  literalTriggersRetainContext = builtins.all builtins.hasContext
    (sourceFile.manifest.services."example.service".restartTriggers
      ++ sourceFile.manifest.services."example.service".reloadTriggers);
  invalidCredentialsRejected = builtins.all (path: !(succeeds (system [ ppp {
    services.pppd.peers.ppp-wan.credentialsFile = path;
  } ]).artifact.drvPath)) [
    "/keys/a\"b" "/keys/a'b" "/keys/a\\b" "/keys/a#b" "/keys/a b"
    "/nix/store/credentials" "${./fixtures/provider}"
    (builtins.appendContext "/run/keys/ppp" (builtins.getContext "${./fixtures/provider}"))
  ];
  nonNativePackageRejected = !(succeeds (system [ ppp {
    services.pppd.package = pkgs.writeTextDir "sbin/pppd" "not a native package";
  } ]).artifact.drvPath);
  invalidPeerNameRejected = !(succeeds (system [ ppp {
    services.pppd.peers.ppp-wan.name = "../escape";
  } ]).artifact.drvPath);
  duplicatePeerNamesRejected = !(succeeds (system [ ppp {
    services.pppd.peers.second.name = "ppp-wan";
  } ]).artifact.drvPath);
  falseAssertionRejected = !(succeeds (system [{
    assertions = [{ assertion = false; message = "expected failure"; }];
  }]).artifact.drvPath);
  fileCollisionRejected = !(succeeds (system [ ppp {
    environment.etc."systemd/system/pppd@ppp-wan.service".text = "collision";
  } ]).artifact.drvPath);
  aliasCollisionRejected = !(succeeds (system [ ppp {
    systemd.services.pppd-ppp-wan.aliases = [ "shared.service" ];
    systemd.services.other = {
      aliases = [ "shared.service" ];
      serviceConfig.ExecStart = "/usr/bin/true";
    };
  } ]).artifact.drvPath);
  maskedUnitIsDevNull = (system [ ppp {
    systemd.services.pppd-ppp-wan.enable = false;
  } ]).manifest.files."etc/systemd/system/pppd@ppp-wan.service" == "/dev/null";
  duplicateUnitNamesRejected = !(succeeds (system [ ppp {
    systemd.services.other = {
      name = lib.mkForce "pppd@ppp-wan.service";
      serviceConfig.ExecStart = "/usr/bin/true";
    };
  } ]).artifact.drvPath);
  renamedUnitRejected = !(succeeds (system [{
    systemd.units."example.service" = { name = "different.service"; text = ""; };
  }]).artifact.drvPath);
  invalidUnitNameRejected = !(succeeds (system [{
    systemd.units."bad/name.service".text = "";
  }]).artifact.drvPath);
  dropinsRejected = !(succeeds (system [ ppp {
    systemd.services.pppd-ppp-wan.overrideStrategy = "asDropin";
  } ]).artifact.drvPath);
  unsupportedModulesFail = !(succeeds (system [{
    services.nginx.enable = true;
  }]).artifact.drvPath);
}
