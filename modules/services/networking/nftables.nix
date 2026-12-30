{ config, lib, pkgs, ... }:
let
  cfg = config.networking.nftables;
  file = "nftables.rules.d/00-route.rules";
  tables = lib.filterAttrs (_: table: table.enable) cfg.tables;
  # Match upstream's order: named tables, inline rules, then the optional file.
  rules = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (_: table: ''
      table ${table.family} ${table.name} {
        ${table.content}
      }
    '') tables
    ++ lib.optional (cfg.ruleset != "") cfg.ruleset
    ++ lib.optional (cfg.rulesetFile != null) (
      if cfg.flattenRulesetFile then builtins.readFile cfg.rulesetFile
      else ''
        include "${cfg.rulesetFile}"
      ''
    )
  );
  # Gentoo's helper prepends "flush ruleset" and loads the includes in the
  # same transaction. Never replace its mutable /var/lib/nftables/rules-save.
  rulesSave = pkgs.writeText "rules-save" ''
    include "/etc/nftables.rules.d/*.rules"
  '';
in
{
  config = lib.mkIf cfg.enable {
    # Upstream's post-23.11 default. A tables-only config must explicitly opt
    # into flushing unrelated tables before using the native loader.
    networking.nftables.flushRuleset = lib.mkDefault (cfg.rulesetFile != null || cfg.ruleset != "");
    assertions = [
      {
        assertion = lib.trim rules != "";
        message = "networking.nftables.enable requires a nonempty ruleset, rulesetFile or enabled tables.";
      }
      {
        assertion = cfg.flushRuleset;
        message = "Gentoo's nftables-load always flushes the ruleset; networking.nftables.flushRuleset must be true.";
      }
      {
        assertion = cfg.extraDeletions == "";
        message = "Gentoo's nftables-load has no stop action for networking.nftables.extraDeletions.";
      }
      {
        assertion = !cfg.checkRuleset;
        message = "The native builder has no NixOS LKL ruleset checker; set networking.nftables.checkRuleset = false.";
      }
    ];
    environment.etc.${file} = { text = rules; mode = "0400"; };
    systemd.additionalUpstreamSystemUnits = [ "nftables-load.service" ];
    systemd.services.nftables-load = {
      enableDefaultPath = false;
      wantedBy = [ "basic.target" ];
      restartTriggers = [ config.environment.etc.${file}.source ];
      serviceConfig.ExecStart = [ "" "/usr/libexec/nftables/nftables.sh load ${rulesSave}" ];
    };
  };
}
