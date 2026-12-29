{ api, pkgs, evil }:
let
  inherit (pkgs) lib;
  test = path: import path {
    inherit lib pkgs evil;
    system = modules: api.mkSystem { inherit pkgs modules; };
    succeeds = value: (builtins.tryEval (builtins.deepSeq value true)).success;
  };
  results = test ./evaluation.nix // test ./networkd-evaluation.nix // test ./router-evaluation.nix;
  failures = lib.attrNames (lib.filterAttrs (_: passed: !passed) results);
in
if failures != [ ] then throw "Failed evaluation checks: ${lib.concatStringsSep ", " failures}"
else pkgs.writeText "aptenodytes-evaluation-checks" (builtins.toJSON results)
