{ api, pkgs, evil }:
let
  fixture = api.gentooSystem {
    inherit pkgs;
    kind = "prefix";
    modules = [ {
      home-manager.extraSpecialArgs = {
        greeting = "hello";
        gentooTarget.kind = "not-the-host";
      };
      home-manager.sharedModules = [
        ({ greeting, gentooTarget, ... }: {
          home.file.greeting = {
            target = "/home/dev/.config/message";
            text = "${greeting} ${gentooTarget.kind}\n";
          };
        })
      ];
      home-manager.users.dev.home = {
        username = "developer";
        homeDirectory = "/home/dev";
        stateVersion = "26.11";
        file = {
          copy.source = ./home-evaluation.nix;
          disabled = {
            enable = false;
            source = throw "forced disabled source";
          };
        };
      };
    } ];
  };
  disabled = fixture.extendModules {
    modules = [ {
      home-manager.users.dev.home.file = {
        greeting.enable = false;
        copy.enable = false;
      };
    } ];
  };
  byteWith = overrides: evil.extendModules {
    modules = [ { home-manager.users.byte = overrides; } ];
  };
  helixOnly = byteWith { programs.xonsh.enable = false; };
  xonshOnly = byteWith { programs.helix.enable = false; };
  neither = byteWith {
    programs.helix.enable = false;
    programs.xonsh.enable = false;
  };
  relocated = api.gentooSystem {
    inherit pkgs;
    kind = "prefix";
    modules = [ {
      home-manager.users.byte = {
        imports = [ ../profiles/superego/byte/home.nix ];
        home.homeDirectory = "/home/byte";
        home.stateVersion = "26.11";
        xdg.configHome = "/home/byte/conf";
      };
    } ];
  };
  rulers = byteWith { programs.helix.settings.editor.rulers = [ 96 ]; };
  helixRenderer = api.gentooSystem {
    inherit pkgs;
    kind = "prefix";
    modules = [ {
      home-manager.users.dev = {
        home.homeDirectory = "/home/dev";
        home.stateVersion = "26.11";
        xdg.configHome = "/home/dev/conf";
        programs.helix = {
          enable = true;
          settings.theme = "rasmus";
          extraConfig = "[editor]\nrulers = [96]";
        };
      };
    } ];
  };
  broken = disabled.extendModules {
    modules = [ {
      home-manager.users.dev.home.file.dangling.source = "${pkgs.writeTextDir "ok" "text"}/missing";
    } ];
  };
  xonsh = api.gentooSystem {
    inherit pkgs;
    kind = "prefix";
    modules = [ {
      home-manager.users.dev = {
        home.homeDirectory = "/home/dev";
        home.stateVersion = "26.11";
        xdg = {
          enable = true;
          configHome = "/home/dev/conf";
          # The upstream options are present, but their implementation is not.
          userDirs = {
            enable = true;
            package = throw "forced XDG user directories package";
          };
        };
        programs.xonsh = { enable = true; initExtra = "one"; };
      };
    } {
      home-manager.users.dev.programs.xonsh.initExtra = pkgs.lib.mkAfter "two";
    } ];
  };
  xonshFileDisabled = xonsh.extendModules {
    modules = [ {
      home-manager.users.dev.xdg.configFile."xonsh/rc.xsh" = {
        enable = false;
        source = throw "forced disabled XDG source";
      };
    } ];
  };
  homes = api.homeConfigurations {
    inherit fixture disabled evil helixOnly xonshOnly neither relocated rulers
      helixRenderer broken xonsh xonshFileDisabled;
  };
  # Run the actual build with its dependencies, requiring the specific failure.
  rejectsMissing = homes."dev@broken".homeFiles.overrideAttrs (old: {
    name = "aptenodytes-reject-missing-home-source";
    buildCommand = ''
      if out="$PWD/tree" ${pkgs.runtimeShell} -e -c ${pkgs.lib.escapeShellArg old.buildCommand} 2>error; then
        echo "accepted a dangling home file" >&2
        exit 1
      fi
      grep -F '/missing' error > "$out"
    '';
  });
in
pkgs.runCommand "aptenodytes-home-files-check" { } ''
  test -s ${rejectsMissing}
  /usr/bin/python3 -B - <<'PY'
  import json
  import tomllib
  from pathlib import Path

  def check(tree, username, directory, expected):
      root = Path(tree)
      assert {p.name for p in root.iterdir()} == {"manifest.json", "home-files"}
      manifest = json.loads((root / "manifest.json").read_bytes())
      assert manifest["schema"] == 1 and manifest["kind"] == "home"
      assert manifest["username"] == username and manifest["homeDirectory"] == directory
      assert manifest["stateVersion"] == "26.11" and manifest["links"] == {}
      assert set(manifest["files"]) == set(expected), (
          tree, sorted(manifest["files"]), sorted(expected)
      )
      assert {
          p.relative_to(root).as_posix()
          for p in (root / "home-files").rglob("*")
          if p.is_symlink() or not p.is_dir() or not any(p.iterdir())
      } == set(expected)
      for name, content in expected.items():
          actual = (root / name).read_bytes()
          if name.endswith(".toml"):
              actual = tomllib.loads(actual.decode("utf-8"))
          assert actual == content, (tree, name)
      if not expected:
          assert not list((root / "home-files").iterdir())

  check("${homes."dev@fixture".homeFiles}", "developer", "/home/dev", {
      "home-files/.config/message": b"hello prefix\n",
      "home-files/copy": Path("${./home-evaluation.nix}").read_bytes(),
  })
  check("${homes."dev@disabled".homeFiles}", "developer", "/home/dev", {})
  check("${homes."dev@xonsh".homeFiles}", "dev", "/home/dev", {
      "home-files/conf/xonsh/rc.xsh": b"one\ntwo",
  })
  check("${homes."dev@xonshFileDisabled".homeFiles}", "dev", "/home/dev", {})
  rendered_helix = Path("${homes."dev@helixRenderer".homeFiles}") / "home-files/conf/helix"
  assert {p.name for p in rendered_helix.iterdir()} == {"config.toml"}
  config = (rendered_helix / "config.toml").read_text(encoding="utf-8")
  assert tomllib.loads(config) == {"theme": "rasmus", "editor": {"rulers": [96]}}

  def check_byte(tree, expected, config_dir=".config"):
      check(tree, "byte", "/home/byte", {
          f"home-files/{config_dir}/{name}": content for name, content in expected.items()
      })

  helix = {
      "helix/config.toml": tomllib.loads(Path("${../profiles/superego/byte/helix/config.toml}").read_text(encoding="utf-8")),
      "helix/languages.toml": tomllib.loads(Path("${../profiles/superego/byte/helix/languages.toml}").read_text(encoding="utf-8")),
  }
  xonsh = {
      "xonsh/rc.xsh": Path("${../profiles/superego/byte/xonsh/rc.xsh}").read_bytes(),
  }
  check_byte("${homes."byte@evil".homeFiles}", helix | xonsh)
  check_byte("${homes."byte@helixOnly".homeFiles}", helix)
  check_byte("${homes."byte@xonshOnly".homeFiles}", xonsh)
  check_byte("${homes."byte@neither".homeFiles}", {})
  check_byte("${homes."byte@relocated".homeFiles}", helix | xonsh, "conf")
  helix["helix/config.toml"]["editor"]["rulers"] = [96]
  check_byte("${homes."byte@rulers".homeFiles}", helix | xonsh)
  PY
  mkdir "$out"
''
