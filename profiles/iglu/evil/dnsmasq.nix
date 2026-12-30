{ config, lib, router, ... }:
let
  cfg = config.services.dnsmasq;
  inherit (config.networking) hostName domain;
  inherit (router) lan gateway wan dhcpRange proxy;
in
{
  systemd.disabledUnits = lib.mkIf (cfg.enable && cfg.resolveLocalQueries) [ "systemd-resolved.service" ];

  services.dnsmasq = {
    enable = true;
    settings = {
      inherit domain;
      address = [ "/${hostName}.${domain}/${gateway}" "/${hostName}/${gateway}" ];
      bind-dynamic = true;
      cache-size = 10000;
      dhcp-authoritative = true;
      enable-ra = true;
      local = "/${domain}/";
      expand-hosts = true;
      strict-order = true;
      dhcp-option = [
        "interface:${lan},1,255.255.255.0"
        "interface:${lan},3,${gateway}"
        "interface:${lan},6,${gateway}"
      ];
      dhcp-range = [
        "interface:${lan},${dhcpRange},72h"
        "interface:${lan},::,constructor:${wan},slaac,ra-stateless,ra-names,72h"
      ];
      interface = [ lan "lo" ];
      resolv-file = "/etc/ppp/resolv.conf";
      server = [ "127.0.0.1#${toString proxy.dnsPort}" "223.5.5.5" "119.29.29.29" ];
    };
  };
}
