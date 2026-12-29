{ config, lib, pkgs, router, ... }:
let
  inherit (router.proxy) tproxyPort dnsPort destination;
in
{
  services.mihomo = {
    enable = true;
    # Only the public policy belongs in the store. The provider is provisioned
    # separately at /etc/mihomo/proxy-default.yaml.
    configFile = pkgs.writeText "mihomo-config.yaml" (builtins.replaceStrings
      [ "@tproxyPort@" "@dnsPort@" "@fakeIpRange@" "@domain@" ]
      [ (toString tproxyPort) (toString dnsPort) destination config.networking.domain ]
      (builtins.readFile ./mihomo.yaml.in));
  };

  environment.etc = lib.mkIf config.services.mihomo.enable {
    "mihomo/GeoSite.dat".source = "/usr/share/geosite/loyalsoldier.dat";
    "mihomo/GeoIP.dat".source = "/usr/share/geoip/loyalsoldier.dat";
  };
}
