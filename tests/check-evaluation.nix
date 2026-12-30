{ api, pkgs, components }:
let
  inherit (pkgs) lib;
  test = path: import path {
    inherit lib pkgs components;
    system = modules:
      let inherit (api.gentooSystem { inherit pkgs modules; }) config options;
      in {
        inherit config options;
        manifest = config.system.configurationManifest;
        artifact = config.system.build.toplevel;
      };
    succeeds = value: (builtins.tryEval (builtins.deepSeq value true)).success;
  };
  results = test ./evaluation.nix // test ./admin-evaluation.nix
    // test ./boot-evaluation.nix // test ./networkd-evaluation.nix
    // test ./router-evaluation.nix // test ./mihomo-evaluation.nix // test ./portage-evaluation.nix;
  failures = lib.attrNames (lib.filterAttrs (_: passed: !passed) results);
in
if failures != [ ] then throw "Failed evaluation checks: ${lib.concatStringsSep ", " failures}"
else pkgs.writeText "aptenodytes-evaluation-checks" (builtins.toJSON results)
