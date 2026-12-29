# Each attribute is a configuration module, built alone or as part of evil.
let
  hostName = "evil";
  domain = "xas.is";
  lan = "br-lan";
  gateway = "10.172.42.1";
  wan = "ppp-wan";
  # Keep the proxy endpoints in sync with the separately managed mihomo service.
  proxy = {
    destination = "198.18.0.0/15";
    mark = "0xfeedc1a5";
    endpoint = "127.0.0.1:7892";
    dns = "127.0.0.1#1053";
  };
in
{
  pppd.services.pppd = {
    enable = true;
    peers.${wan}.pppoeInterface = "eth3";
  };

  networkd = import ./networkd.nix {
    inherit lan gateway wan proxy;
    macs = [
      "58:47:ca:76:f8:26" "58:47:ca:76:f8:27"
      "58:47:ca:76:f8:28" "58:47:ca:76:f8:29"
    ];
  };

  sysctl.boot.kernel.sysctl = {
    "net.ipv4.conf.all.forwarding" = true;
    "net.ipv6.conf.all.forwarding" = true;
  };

  dnsmasq = import ./dnsmasq.nix {
    inherit hostName domain lan gateway wan;
    servers = [ proxy.dns "223.5.5.5" "119.29.29.29" ];
    dhcpRange = "10.172.42.2,10.172.42.254";
  };

  nftables = import ./nftables.nix { inherit lan wan proxy; };
}
