{ lib, pkgs, components, succeeds, system }:
let
  disabled = system [ components.mihomo { services.mihomo.enable = lib.mkForce false; } ];
  native = system [ { services.mihomo.enable = true; } ];
  private = system [ {
    services.mihomo = { enable = true; configFile = "/run/secrets/mihomo.yaml"; };
  } ];
  public = system [ components.mihomo ];
  replacement = pkgs.writeText "alternative.yaml" "mode: direct\n";
  overridden = system [ components.mihomo {
    environment.etc."mihomo/config.yaml".source = replacement;
    systemd.services.mihomo = {
      reloadTriggers = [ "/etc/extra" ];
      after = [ "test.service" ];
      description = "Local proxy";
      serviceConfig.NoNewPrivileges = true;
    };
  } ];
in
{
  mihomoDisabled = disabled.manifest.files == { } && disabled.manifest.systemd.enable == [ ]
    && disabled.manifest.vendorUnits == [ ] && disabled.manifest.services == { };
  mihomoUpstreamOptions = native.config.services.mihomo.package.isNative
    && native.config.services.mihomo.webui == null
    && native.manifest.services."mihomo.service".wantedBy == [ "multi-user.target" ];
  mihomoNativeCommandIsLazy = succeeds (system [ components.mihomo {
    services.mihomo.extraOpts = throw "Gentoo should not evaluate the NixOS command";
  } ]).artifact.drvPath;
  mihomoVendorUnit = native.manifest.vendorUnits == [ "mihomo.service" ]
    && native.manifest.systemd.enable == [ "mihomo.service" ]
    && native.manifest.files ? "etc/systemd/system/mihomo.service.d/overrides.conf"
    && !(lib.hasInfix "ExecStart=" native.config.systemd.units."mihomo.service".text);
  mihomoUsesVendorConfigByDefault = native.config.services.mihomo.configFile == "/etc/mihomo/config.yaml"
    && !(native.manifest.files ? "etc/mihomo/config.yaml")
    && native.manifest.services."mihomo.service".reloadTriggers == [ ];
  mihomoPrivateConfigStaysExternal = private.manifest.files."etc/mihomo/config.yaml" == "/run/secrets/mihomo.yaml"
    && succeeds private.artifact.drvPath;
  mihomoLiteralConfigRejected = lib.all (configFile:
    let result = system [{ services.mihomo = { enable = true; inherit configFile; }; }];
    in !(succeeds result.artifact.drvPath) && !(succeeds result.config.system.build.etc.drvPath)
  ) [ ./fixtures/provider "${./fixtures/provider}" "/nix/store/provider" ];
  mihomoLiteralOverrideRejected = !(succeeds (system [{
    services.mihomo.enable = true;
    environment.etc."mihomo/config.yaml".source = ./fixtures/provider;
    systemd.services.mihomo.reloadTriggers = lib.mkForce [ ];
  }]).artifact.drvPath);
  mihomoGeneratedPolicyTracked = let file = public.manifest.files."etc/mihomo/config.yaml";
    in builtins.hasContext file && public.manifest.services."mihomo.service".reloadTriggers == [ file ];
  mihomoDropinPreservesOverrides = lib.all (line:
    lib.hasInfix line overridden.config.systemd.units."mihomo.service".text
  ) [ "After=test.service" "Description=Local proxy" "NoNewPrivileges=true" ];
  mihomoOverridesTracked = overridden.manifest.files."etc/mihomo/config.yaml" == toString replacement
    && lib.all (path: builtins.elem path overridden.manifest.services."mihomo.service".reloadTriggers)
      [ (toString replacement) "/etc/extra" ];
}
