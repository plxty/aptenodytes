{ config, lib, options, pkgs, ... }:
let
  cfg = config.security.sudo;
  principal = id: if builtins.isInt id then "#${toString id}" else id;
  command = cmd: if builtins.isString cmd then cmd else
    lib.optionalString (cmd.options != [ ]) "${lib.concatStringsSep ":" cmd.options}: " + cmd.command;
  render = rule:
    let
      subjects = map principal rule.users ++ map (id: "%${principal id}") rule.groups;
      commands = lib.concatMapStringsSep ", " command rule.commands;
      line = subject: "${subject} ${rule.host}=(${rule.runAs}) ${commands}";
    in lib.optionals (rule.commands != [ ]) (map line subjects);
  lines = lib.concatMap render cfg.extraRules;
in
{
  # Gentoo supplies sudoers, PAM and the executable. Keep the existing
  # dot-free fragment name so a migration cannot grant wheel access twice.
  config = lib.mkIf cfg.enable {
    # Reject explicit policy for the main file, implicit grants or wrappers.
    # Don't inspect package defaults: Gentoo provides the executable.
    assertions = map (name: {
      assertion = options.security.sudo.${name}.highestPrio >= (lib.mkOptionDefault null).priority;
      message = "security.sudo.${name} is unsupported on Gentoo; only extraRules are installed.";
    }) [ "configFile" "extraConfig" "defaultOptions" "wheelNeedsPassword" "execWheelOnly" ];

    environment.etc."sudoers.d/wheel" = lib.mkIf (lines != [ ]) {
      mode = "0440";
      source = pkgs.writeTextFile {
        name = "sudoers-wheel";
        text = if lib.all lib.types.singleLineStr.check lines then lib.concatLines lines
          else throw "security.sudo.extraRules entries must each be a single line";
        checkPhase = ''visudo -c -f "$target"'';
      };
    };
  };
}
