{ config, lib, nixpkgs, pkgs, ... }:
let
  inherit (lib) mkOption types;
  inherit (config.system) build;
  systemBuilder = ''
    mkdir "$out"
    printf '%s' ${lib.escapeShellArg pkgs.system} > "$out/system"
    for dir in etc usr; do
      if [ -d "${build.etc}/$dir" ]; then
        ln -s "${build.etc}/$dir" "$out/$dir"
      fi
    done
    # Activation can run outside a chroot, where absolute store links don't resolve.
    cp ${build.etc}/manifest.json "$out/manifest.json"
    ${config.system.systemBuilderCommands}
  '';
in
{
  imports = [ (nixpkgs + "/nixos/modules/system/build.nix") ];

  options.system = {
    name = mkOption {
      type = types.strMatching "[a-zA-Z0-9._+-]+";
      default = if config.networking.hostName == "" then "unnamed" else config.networking.hostName;
    };
    build.toplevel = mkOption {
      type = types.package;
      readOnly = true;
      description = "The complete Gentoo configuration for this host.";
    };
    systemBuilderCommands = mkOption {
      type = types.lines;
      internal = true;
      default = "";
    };
  };

  config.system.build.toplevel = lib.asserts.checkAssertWarn config.assertions config.warnings
    (pkgs.runCommand "gentoo-system-${config.system.name}" { } systemBuilder);
}
