{
  imports = [
    ./dnsmasq.nix
    ./networkd.nix
    ./nftables.nix
    ./portage.nix
    ./pppd.nix
    ./sysctl.nix
  ];

  networking = {
    hostName = "evil";
    domain = "xas.is";
  };

  _module.args.router = {
    lan = "br-lan";
    gateway = "10.172.42.1";
    dhcpRange = "10.172.42.2,10.172.42.254";
    wan = "ppp-wan";
    macs = [
      "58:47:ca:76:f8:26" "58:47:ca:76:f8:27"
      "58:47:ca:76:f8:28" "58:47:ca:76:f8:29"
    ];
    # Keep the proxy endpoints in sync with the separately managed mihomo service.
    proxy = {
      destination = "198.18.0.0/15";
      mark = "0xfeedc1a5";
      endpoint = "127.0.0.1:7892";
      dns = "127.0.0.1#1053";
    };
  };
}
