{ config, lib, ... }:
let
  cfg = config.services.mihomo;
  file = "mihomo/config.yaml";
  nativeConfig = "/etc/${file}";
  # Only a derivation explicitly generating public policy may be store-backed.
  # Check the final /etc override too, before interpolating any path literal.
  validPolicy = source: lib.isDerivation source || (
    lib.types.externalPath.check source && !builtins.hasContext source
    && !lib.path.hasPrefix (/. + builtins.storeDir) (/. + source)
  );
  message = "Mihomo requires an external path string or a generated public configuration.";
  # Guard the source itself, even when building system.build.etc in isolation.
  configFile = if validPolicy cfg.configFile then cfg.configFile else throw message;
  policy = config.environment.etc.${file} or null;
in
{
  config = lib.mkIf cfg.enable {
    services.mihomo.configFile = lib.mkDefault nativeConfig;
    environment.etc.${file} = lib.mkIf (toString configFile != nativeConfig) {
      source = lib.mkDefault configFile;
    };
    assertions = [{
      assertion = policy == null || validPolicy policy.source;
      inherit message;
    }];

    # Gentoo's unit provides the command, capabilities and HUP reload.
    # Only add enablement and track the final source in the drop-in.
    systemd.additionalUpstreamSystemUnits = [ "mihomo.service" ];
    systemd.services.mihomo = {
      enableDefaultPath = lib.mkDefault false;
      wantedBy = [ "multi-user.target" ];
      reloadTriggers = lib.optional (policy != null) policy.source;
    };
  };
}
