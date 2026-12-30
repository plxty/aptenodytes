{ config, lib, options, ... }:
let
  cfg = config.services.openssh;
  opt = options.services.openssh;
  explicit = option: option.highestPrio < (lib.mkOptionDefault null).priority;

  # Check actual sshd_config directives, including freeform ones and renamed
  # options. Inspect priorities, not values: upstream defaults can need pkgs.
  settingOptions = opt.settings.valueMeta.configuration.options;
  directives = lib.filter (name:
    !(settingOptions ? ${name}) || explicit settingOptions.${name}
  ) (builtins.attrNames cfg.settings);
in
{
  # services.sshd.enable is the upstream alias for services.openssh.enable.
  # Gentoo's unit supplies host-key generation, ExecStart and [Install].
  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = !explicit opt.settings || directives == [ ];
      message = "Gentoo manages sshd_config; unsupported services.openssh.settings: ${lib.concatStringsSep ", " directives}.";
    }] ++ map (name: {
      assertion = !explicit opt.${name};
      message = "services.openssh.${name} is unsupported; Gentoo manages sshd and its configuration.";
    }) [
      "extraConfig" "enableRecommendedAlgorithms" "ports" "listenAddresses" "startWhenNeeded" "openFirewall"
      "allowSFTP" "sftpFlags" "sftpServerExecutable" "hostKeys" "generateHostKeys"
      "authorizedKeysFiles" "authorizedKeysInHomedir" "authorizedKeysCommand" "authorizedKeysCommandUser"
    ];

    systemd.additionalUpstreamSystemUnits = [ "sshd.service" ];
    systemd.enabledUnits = [ "sshd.service" ];
  };
}
