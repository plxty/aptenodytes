{ api, evil }:
let
  inherit (evil) lib pkgs;
  inherit (evil.config.system.build) etc toplevel;
  withoutSwitch = evil.extendModules {
    modules = [ { system.switch.enable = false; } ];
  };

  # Test components independently as well as in the complete host.
  names = [ "boot" "dnsmasq" "mihomo" "networkd" "nftables" "pppd" "sshd" "sudo" "sysctl" ];
  components = lib.genAttrs names (name: {
    imports = [ ../profiles/iglu/evil ];
    disabledModules = map (other: ../profiles/iglu/evil + "/${other}.nix")
      (lib.remove name (names ++ [ "portage" ]));
  });
  compare = name: target: tree: pkgs.runCommand "aptenodytes-${name}-check" { } ''
    /usr/bin/python3 -B ${./.}/integration.py \
      --target ${lib.escapeShellArg target} --artifact ${tree}
    mkdir -p "$out"
  '';
  checkComponent = name: component:
    let configuration = api.gentooSystem { inherit pkgs; modules = [ component ]; };
    in lib.nameValuePair "evil-${name}" (compare "evil-${name}" name configuration.config.system.build.etc);
in
lib.mapAttrs' checkComponent components // {
  evil = compare "evil" "*" etc;
  evil-portage = pkgs.runCommand "aptenodytes-evil-portage-check" { } ''
    source ${../profiles/triplet/linux/uefi/x86-64-v3/make.defaults}
    /usr/bin/python3 -B ${./portage-config.py} \
      ${etc}/etc/portage ${../profiles/triplet/portage} "$GENTOO_BINHOST"
    mkdir "$out"
  '';
  evil-toplevel = pkgs.runCommand "aptenodytes-evil-toplevel-check" { } ''
    test "$(cat ${toplevel}/system)" = ${pkgs.system}
    test "$(readlink ${toplevel}/etc)" = ${etc}/etc
    test "$(readlink ${toplevel}/usr)" = ${etc}/usr
    test "$(readlink ${toplevel}/efi)" = ${etc}/efi
    cmp ${toplevel}/manifest.json ${etc}/manifest.json
    test ! -e ${withoutSwitch.config.system.build.toplevel}/bin/switch-to-configuration
    mkdir target
    ${toplevel}/bin/switch-to-configuration dry-activate --root "$PWD/target" > "$out"
    grep -q '0400 /etc/nftables.rules.d/00-route.rules' "$out"
    test -z "$(ls -A target)"
    /usr/bin/python3 -B -m unittest discover -s ${./..}/tests -p test_switch.py
  '';
  home-evaluation = import ./home-evaluation.nix { inherit api evil; };
  home-files = import ./home-files.nix { inherit api pkgs evil; };
  native-builders = import ./builders.nix { inherit api pkgs; };
  evaluation = import ./check-evaluation.nix { inherit api pkgs components; };
}
