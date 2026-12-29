{ api, evil }:
let
  inherit (evil) lib pkgs;
  inherit (evil.config.system.build) etc toplevel;
  withoutSwitch = evil.extendModules {
    modules = [ { system.switch.enable = false; } ];
  };

  # Keep the isolated generator comparisons as checks, not deployable systems.
  names = [ "dnsmasq" "networkd" "nftables" "pppd" "sysctl" ];
  components = lib.genAttrs names (name: {
    imports = [ ../profiles/iglu/evil ];
    disabledModules = map (other: ../profiles/iglu/evil + "/${other}.nix") (lib.remove name names);
  });
  compare = name: target: tree: pkgs.runCommand "aptenodytes-${name}-check" { } ''
    /usr/bin/python3 -B ${./..}/tests/integration.py \
      --target ${lib.escapeShellArg target} --artifact ${tree}
    mkdir -p "$out"
  '';
  checkComponent = name: component:
    let
      configuration = api.gentooSystem { inherit pkgs; modules = [ component ]; };
      target = if name == "pppd" then "pppoe" else name;
    in
    lib.nameValuePair "evil-${name}" (compare "evil-${name}" target configuration.config.system.build.etc);
in
lib.mapAttrs' checkComponent components // {
  evil = compare "evil" "*" etc;
  evil-toplevel = pkgs.runCommand "aptenodytes-evil-toplevel-check" { } ''
    test "$(cat ${toplevel}/system)" = ${pkgs.system}
    test "$(readlink ${toplevel}/etc)" = ${etc}/etc
    test "$(readlink ${toplevel}/usr)" = ${etc}/usr
    cmp ${toplevel}/manifest.json ${etc}/manifest.json
    test ! -e ${withoutSwitch.config.system.build.toplevel}/bin/switch-to-configuration
    mkdir target
    ${toplevel}/bin/switch-to-configuration dry-activate --root "$PWD/target" > "$out"
    grep -q '0400 /etc/nftables.rules.d/00-route.rules' "$out"
    test -z "$(ls -A target)"
    /usr/bin/python3 -B -m unittest discover -s ${./..}/tests -p test_switch.py
  '';
  native-builders = import ./builders.nix { inherit api pkgs; };
  evaluation = import ./check-evaluation.nix { inherit api pkgs components; };
}
