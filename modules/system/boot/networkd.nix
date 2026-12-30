# Reuse upstream networkd configuration and route rendering, not NixOS boot,
# resolver, account or package management. Gentoo supplies the native services.
{ config, lib, ... }:
let
  cfg = config.systemd.network;

  # Follow upstream's choice of reload vs restart without duplicating its
  # filename rules. Keep the original trigger and any user-supplied triggers.
  withOverrides = triggers: triggers ++ lib.concatMap (name:
    let
      generated = "${cfg.units.${name}.unit}/${name}";
      source = config.environment.etc."systemd/network/${name}".source;
    in lib.optional (toString source != generated && builtins.elem generated triggers) source
  ) (lib.attrNames cfg.units);
in
{
  config = {
    systemd.services.systemd-networkd = lib.mkIf cfg.enable ({ ... }: {
      options.reloadTriggers = lib.mkOption { apply = withOverrides; };
      options.restartTriggers = lib.mkOption { apply = withOverrides; };
    });

    assertions = [
      {
        assertion = !cfg.enable ||
          (builtins.isAttrs config.systemd.package && (config.systemd.package.isNative or false));
        message = "systemd.package must reference native systemd.";
      }
      {
        assertion = builtins.all (name:
          builtins.match "[a-zA-Z0-9_.:@-]+[.](link|netdev|network)" name != null
        ) (builtins.attrNames cfg.units);
        message = "Networkd unit names must be safe .link, .netdev or .network filenames.";
      }
    ];
  };
}
