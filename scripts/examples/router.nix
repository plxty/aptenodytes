# Combined router artifact; neither imported module activates the configuration.
{ ... }:
{
  imports = [ ./pppd.nix ./networkd.nix ];
}
