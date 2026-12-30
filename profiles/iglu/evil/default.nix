{
  imports = [
    ./boot.nix
    ./dnsmasq.nix
    ./mihomo.nix
    ./networkd.nix
    ./nftables.nix
    ./portage.nix
    ./pppd.nix
    ./sshd.nix
    ./sudo.nix
    ./sysctl.nix
  ];

  home-manager.users.byte = {
    imports = [ ../../superego/byte/home.nix ];
    home.homeDirectory = "/home/byte";
    home.stateVersion = "26.11";
  };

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
    proxy = {
      destination = "198.18.0.0/15";
      mark = "0xfeedc1a5";
      tproxyPort = 7892;
      dnsPort = 1053;
    };
  };
}
