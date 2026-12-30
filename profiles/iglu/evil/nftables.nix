{ config, lib, router, ... }:
let
  inherit (router) lan wan proxy;
  nat = family: ''
    table ${family} nat {
        chain pre {
            type nat hook prerouting priority dstnat;
        }
        chain post {
            type nat hook postrouting priority srcnat;
            iifname { "${lan}" } oifname "${wan}" masquerade
        }
        chain out {
            type nat hook output priority mangle;
        }
    }
  '';
in
{
  systemd.disabledUnits = lib.mkIf config.networking.nftables.enable [ "nftables-store.service" ];

  networking.nftables = {
    enable = true;
    # Gentoo loads the rules atomically; its native builder has no NixOS LKL checker.
    checkRuleset = false;
    ruleset = ''
      table inet mss-clamping {
          chain forward {
              type filter hook forward priority filter; policy accept;
              tcp flags syn tcp option maxseg size set rt mtu
          }
      }

      table inet proxy {
          set proxy-set {
              typeof ip daddr
              flags interval
              auto-merge
              elements = { ${proxy.destination} }
          }
          chain prerouting {
              type filter hook prerouting priority mangle;
              ip daddr @proxy-set meta l4proto { tcp, udp } mark set ${proxy.mark} \
                  tproxy ip to 127.0.0.1:${toString proxy.tproxyPort} counter
          }
      }

      table inet firewall {
          chain rpfilter {
              type filter hook prerouting priority mangle + 10; policy drop;
              meta nfproto ipv4 udp sport . udp dport { 67 . 68, 68 . 67 } accept
              fib saddr . mark . iif oif exists accept
              meta mark ${proxy.mark} accept
          }
          chain input {
              type filter hook input priority filter; policy drop;
              iifname { "lo" } accept
              iifname { "${lan}" } accept
              ct state vmap {
                  invalid : drop,
                  established : accept,
                  related : accept,
                  new : jump input-allow,
                  untracked : jump input-allow,
              }
              tcp flags syn / fin,syn,rst,ack log level info prefix "[nftables] refused: "
          }
          chain input-allow {
              meta mark ${proxy.mark} accept
              icmp type echo-request accept
              icmpv6 type != { nd-redirect, 139 } accept
              ip6 daddr fe80::/64 udp dport 546 accept
          }
      }

      ${nat "ip"}
      ${nat "ip6"}
    '';
  };
}
