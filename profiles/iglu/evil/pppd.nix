{ router, ... }:
{
  environment.etc."systemd/system-preset/01-pppd.preset".text = ''
    enable pppd@${router.wan}.service
  '';

  services.pppd = {
    enable = true;
    peers.${router.wan}.pppoeInterface = "eth3";
  };
}
