{ config, lib, ... }:
let
  cfg = config.services.mihomo;
  file = "mihomo/config.yaml";
  nativeConfig = "/etc/${file}";
in
{
  # The upstream module can provide polkit rules for systemd-resolved. Gentoo
  # manages polkit and this configuration does not use resolved.
  options.security.polkit = lib.mkSinkUndeclaredOptions { };

  config = lib.mkIf cfg.enable {
    services.mihomo.configFile = lib.mkDefault nativeConfig;
    environment.etc.${file} = lib.mkIf (toString cfg.configFile != nativeConfig) {
      source = lib.mkDefault cfg.configFile;
    };

    # Keep upstream enablement, but inherit Gentoo's command, provider directory,
    # capabilities and HUP reload instead of NixOS's DynamicUser and credentials.
    systemd.additionalUpstreamSystemUnits = [ "mihomo.service" ];
    systemd.services.mihomo = {
      enableDefaultPath = false;
      description = lib.mkForce "";
      documentation = lib.mkForce [ ];
      requires = lib.mkForce [ ];
      after = lib.mkForce [ ];
      serviceConfig = lib.mkForce { };
      reloadTriggers = lib.optional (builtins.hasAttr file config.environment.etc)
        config.environment.etc.${file}.source;
    };
  };
}
