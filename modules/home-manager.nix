{ nixpkgs, home-manager, interface }:
args@{ config, lib, pkgs, gentooTarget, _class, ... }:
let
  cfg = config.home-manager;
  common = interface (home-manager + "/nixos/common.nix") args;

  # Replace HM's package/session modules and OS account lookup. User
  # assertions belong to the home build, not the host's system activation.
  user = { name, lib, ... }: {
    imports = import ./home/module-list.nix {
      inherit nixpkgs interface;
      modulesPath = home-manager + "/modules";
    } ++ cfg.sharedModules;

    config = {
      _module.args.pkgs = lib.mkDefault pkgs;
      lib = lib.hm;
      submoduleSupport = {
        enable = true;
        externalPackageInstall = cfg.useUserPackages;
      };
      home.username = lib.mkDefault name;
    };
  };
in
lib.updateManyAttrsByPath [
  {
    # Retain the upstream option, attrsOf, module class, extended lib and OS arguments.
    path = [ "options" "home-manager" "users" "type" ];
    update = type: type.substSubModules [ user ];
  }
  {
    # Keep the target static even if a caller overrides extraSpecialArgs.
    # Prefix has neither an enclosing NixOS nor a nix-darwin system.
    path = [ "options" "home-manager" "extraSpecialArgs" "apply" ];
    update = _: extra: extra // { inherit gentooTarget; }
      // lib.optionalAttrs (_class == "nixos") { nixosConfig = config; };
  }
] common
