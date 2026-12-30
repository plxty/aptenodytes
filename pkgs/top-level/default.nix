{
  lib,
  nixpkgs,
  system,
  toolchainId,
  shell ? "/usr/bin/bash",
  python ? "/usr/bin/python3",
}:
let
  # Deliberately do not import nixpkgs' package set. Unknown packages stay
  # unknown instead of falling back to a second package manager.
  pkgs = builders // nativePackages // {
    inherit lib system nativePackage;
    runtimePython = python;
    buildPackages = pkgs;
    # The upstream dnsmasq renderer only needs the pure format and writeText.
    formats.keyValue = (import (nixpkgs + "/pkgs/pkgs-lib/formats/key-value") {
      inherit lib pkgs;
    }).format;
    formats.toml = { }: {
      type = lib.types.toml;
      generate = name: value: builders.runCommand name {
        json = builtins.toJSON value;
        passAsFile = [ "json" ];
      } ''
        ${lib.escapeShellArg python} -I -B - "$jsonPath" "$out" <<'PY'
        import json
        import sys
        from pathlib import Path

        import tomlkit

        value = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
        Path(sys.argv[2]).write_text(tomlkit.dumps(value), encoding="utf-8")
        PY
      '';
    };
    configurationTree = import ../build-support/configuration-tree {
      inherit lib python;
      inherit (builders) runCommand;
    };
  };
  nativePackage = import ../build-support/native-package;
  nativePackages = import ./native-packages.nix { inherit nativePackage; };
  builders = import ../build-support/trivial-builders {
    inherit lib system toolchainId shell;
  };
in
pkgs
