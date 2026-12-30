{ config, lib, ... }:
{
  # services.sshd.enable is the upstream alias for services.openssh.enable.
  # Gentoo's unit supplies host-key generation, ExecStart and [Install].
  config = lib.mkIf config.services.openssh.enable {
    systemd.additionalUpstreamSystemUnits = [ "sshd.service" ];
    systemd.enabledUnits = [ "sshd.service" ];
  };
}
