{ router, ... }:
{
  services.pppd = {
    enable = true;
    peers.${router.wan}.pppoeInterface = "eth3";
  };
}
