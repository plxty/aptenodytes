{ lib, router, ... }:
let
  inherit (router) lan gateway wan proxy macs;
  link = index: mac: lib.nameValuePair "${toString (30 + index)}-eth${toString index}" {
    matchConfig.MACAddress = mac;
    linkConfig = {
      MACAddressPolicy = "persistent";
      Name = "eth${toString index}";
    };
  };
  network = name: online: {
    matchConfig.Name = name;
    linkConfig = lib.optionalAttrs (online != null) { RequiredForOnline = online; };
    networkConfig = { LinkLocalAddressing = "no"; DHCP = "no"; };
  };
  bridgePort = index: lib.nameValuePair "${toString (52 + index)}-eth${toString index}"
    (lib.recursiveUpdate (network "eth${toString index}" "enslaved") {
      networkConfig.Bridge = lan;
    });
in
{
  # Wait for all required links. DHCPv6 on the WAN is configured explicitly.
  networking.useDHCP = false;
  systemd.network = {
    enable = true;
    links = builtins.listToAttrs (lib.imap0 link macs);
    netdevs."00-${lan}".netdevConfig = { Kind = "bridge"; Name = lan; };
    networks = {
      "50-lo" = (network "lo" "carrier") // {
        # Preserve the two distinct local routes and the marked-traffic rule.
        routes = [
          { Type = "local"; Destination = proxy.destination; }
          { Type = "local"; Destination = "0.0.0.0/0"; Table = 100; }
        ];
        routingPolicyRules = [{ FirewallMark = proxy.mark; Priority = 100; Table = 100; }];
      };
      "51-${lan}" = lib.recursiveUpdate (network lan "carrier") {
        networkConfig = {
          Address = "${gateway}/24";
          LinkLocalAddressing = "ipv6";
          DHCPPrefixDelegation = true;
          IPv6AcceptRA = false;
          IPv6SendRA = true;
        };
        dhcpPrefixDelegationConfig.Token = "::1";
        ipv6SendRAConfig = { Managed = true; OtherInformation = true; };
      };
      "55-${wan}" = lib.recursiveUpdate (network wan null) {
        networkConfig = {
          LinkLocalAddressing = "ipv6";
          DHCP = "ipv6";
          DefaultRouteOnDevice = true;
          KeepConfiguration = "static";
        };
        dhcpV6Config = {
          PrefixDelegationHint = "::/64";
          UseDNS = false;
          UseHostname = false;
          WithoutRA = "solicit";
        };
      };
    } // builtins.listToAttrs (map bridgePort [ 0 1 2 ]);
  };
}
