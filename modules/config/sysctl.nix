{ config, lib, ... }:
let
  settings = lib.filterAttrs (_: value: value != null) config.boot.kernel.sysctl;
  # systemd-sysctl sorts across directories: local policy must follow
  # 50-default.conf and 60-gentoo.conf, not just live under /etc.
  file = "sysctl.d/90-router.conf";
in
{
  config = lib.mkIf (settings != { }) {
    environment.etc.${file}.text = lib.concatLines (lib.mapAttrsToList (key: value:
      "${key} = ${if value == false then "0" else toString value}"
    ) settings);
    systemd.additionalUpstreamSystemUnits = [ "systemd-sysctl.service" ];
    systemd.services.systemd-sysctl = {
      enableDefaultPath = false;
      restartTriggers = [ config.environment.etc.${file}.source ];
    };
  };
}
