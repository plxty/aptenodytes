# Reuse upstream networkd configuration and route rendering, not NixOS boot,
# resolver, account or package management. Gentoo supplies the native services.
{ config, lib, pkgs, nixpkgs, ... }:
let
  inherit (lib) mkOption types;
  option = type: default: mkOption { inherit type default; };
  cfg = config.systemd.network;
  reloadable = name: lib.hasSuffix ".network" name;
  overriddenSources = predicate: lib.mapAttrsToList (name: _:
    config.environment.etc."systemd/network/${name}".source
  ) (lib.filterAttrs (name: unit:
    predicate name && toString config.environment.etc."systemd/network/${name}".source
      != "${unit.unit}/${name}"
  ) cfg.units);
in
{
  imports = [ (nixpkgs + "/nixos/modules/system/boot/networkd.nix") ];

  # These interfaces are referenced/defined by the upstream module even in
  # disabled mkIf branches. They do not import the corresponding NixOS modules.
  options = {
    systemd.package = option types.package pkgs.systemd;
    services.resolved.enable = option (types.enum [ false ]) false;
    users.users = option (types.attrsOf (types.submodule {
      options.group = mkOption { type = types.str; };
    })) { };
    networking = {
      useDHCP = option types.bool false;
      iproute2 = {
        enable = option types.bool false;
        rttablesExtraConfig = option types.lines "";
      };
    };
    boot.initrd = {
      enable = option (types.enum [ false ]) false;
      systemd = {
        enable = option (types.enum [ false ]) false;
        package = option types.package pkgs.systemd;
        additionalUpstreamUnits = option (types.listOf types.str) [ ];
        contents = option types.attrs { };
        dbus.enable = option types.bool false;
        users = option types.attrs { };
        groups = option types.attrs { };
        services = option types.attrs { };
        sockets = option types.attrs { };
        storePaths = option (types.listOf types.str) [ ];
      };
      kernelModules = option (types.listOf types.str) [ ];
      network = {
        enable = option (types.enum [ false ]) false;
        flushBeforeStage2 = option types.bool false;
      };
    };
  };

  config = {
    # Override upstream's resolver default, but let explicit incompatible user
    # settings fail the option type instead of silently ignoring them.
    services.resolved.enable = lib.mkOverride 900 false;
    systemd.network.config.addRouteTablesToIPRoute2 = lib.mkDefault false;

    # Upstream tracks its generated sources. Explicit source overrides also
    # need to trigger changes; append them without dropping user-added triggers.
    systemd.services.systemd-networkd = lib.mkIf cfg.enable {
      reloadTriggers = lib.mkAfter (overriddenSources reloadable);
      restartTriggers = lib.mkAfter (overriddenSources (name: !reloadable name));
    };

    assertions = [
      {
        assertion = !cfg.enable ||
          (builtins.isAttrs config.systemd.package && (config.systemd.package.isNative or false));
        message = "systemd.package must reference native systemd.";
      }
      {
        assertion = !config.networking.iproute2.enable
          && config.networking.iproute2.rttablesExtraConfig == "";
        message = "Native iproute2 table files are not generated; leave addRouteTablesToIPRoute2 disabled.";
      }
      {
        assertion = !config.services.resolved.enable;
        message = "Resolver generation is unsupported; services.resolved.enable must remain false.";
      }
      {
        assertion = !config.boot.initrd.enable
          && !config.boot.initrd.systemd.enable
          && !config.boot.initrd.network.enable
          && !config.boot.initrd.systemd.network.enable
          && config.boot.initrd.systemd.network.links == { }
          && config.boot.initrd.systemd.network.netdevs == { }
          && config.boot.initrd.systemd.network.networks == { };
        message = "Initrd networkd generation is unsupported; configure only systemd.network.";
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
