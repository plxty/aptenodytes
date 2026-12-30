{ config, lib, ... }:
let
  cfg = config.services.dnsmasq;
  inherit (config.networking) domain;
in
{
  config = lib.mkIf cfg.enable {
    environment.etc = {
      "dnsmasq.conf".source = lib.mkDefault cfg.configFile;
      # Use a static local resolver instead of NixOS's openresolv subscribers.
      # Upstream DNS servers and any resolv-file belong in the host's settings.
      "resolv.conf" = lib.mkIf cfg.resolveLocalQueries {
        text = lib.mkDefault (''
          # Local dnsmasq resolver
          nameserver 127.0.0.1
          options edns0 trust-ad
        '' + lib.optionalString (domain != null) "search ${domain}\n");
      };
    };
    systemd.additionalUpstreamSystemUnits = [ "dnsmasq.service" ];
    systemd.services.dnsmasq = {
      enableDefaultPath = false;
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ config.environment.etc."dnsmasq.conf".source ];
    };
  };
}
