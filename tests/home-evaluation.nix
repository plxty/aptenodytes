{ api, evil }:
let
  inherit (evil) lib pkgs;
  observe = { gentooTarget, ... }: {
    options.observed = lib.mkOption { type = lib.types.attrsOf lib.types.str; };
    config.observed = gentooTarget;
  };
  native = evil.extendModules { modules = [ observe ]; };
  prefix = system: api.gentooSystem {
    kind = "prefix";
    pkgs = api.mkPkgs { inherit system; };
    modules = [ observe ];
  };
  prefixOnly = system:
    let host = (prefix system).extendModules { modules = [ ]; };
    in host.config.observed == { kind = "prefix"; inherit system; }
      && host.pkgs.system == system
      && !(host.options ? boot)
      && !(host.options ? systemd)
      && !(host.options ? system.build.toplevel);

  empty = native.extendModules { modules = [ { home-manager.users = lib.mkForce { }; } ]; };
  sample = homeDirectory: { name, osConfig, gentooTarget, pkgs, ... }: {
    home = {
      inherit homeDirectory;
      stateVersion = "26.11";
      packages = throw "unused package option";
      file.sample.text = "${name}:${osConfig.observed.kind}:${gentooTarget.system}:${pkgs.system}";
    };
  };
  withUsers = native.extendModules {
    modules = [ {
      home-manager.users = {
        ada = sample "/home/ada";
        eve = sample "/home/eve";
      };
    } ];
  };
  users = withUsers.config.home-manager.users;
  edited = withUsers.extendModules {
    modules = [ { home-manager.users.ada.home.file.sample.text = lib.mkForce "changed"; } ];
  };
  # Only native Linux uses the NixOS evaluator. Prefix is not a NixOS or
  # nix-darwin host even when evaluated on behalf of one of those platforms.
  embedded = { _class, config, osClass, osConfig, nixosConfig, darwinConfig, ... }: {
    home.file.context.text = builtins.toJSON {
      inherit _class osClass;
      inherit (config.submoduleSupport) enable externalPackageInstall;
      inherit (osConfig.observed) kind;
      nativeHost = if nixosConfig == null then null else nixosConfig.observed.kind;
      hasDarwinHost = darwinConfig != null;
    };
  };
  context = user: builtins.fromJSON user.home.file.context.text;
  shared = withUsers.extendModules {
    modules = [ {
      home-manager = {
        sharedModules = [ embedded ];
        backupFileExtension = "bak";
        useUserPackages = true;
        startAsUserService = true;
      };
    } ];
  };
  prefixUser = system: homeDirectory:
    let
      host = (prefix system).extendModules {
        modules = [ {
          home-manager.users.dev.imports = [ (sample homeDirectory) embedded ];
        } ];
      };
      homes = api.homeConfigurations { inherit host; };
      inherit (homes."dev@host".config) home;
    in home.username == "dev" && home.homeDirectory == homeDirectory
      && home.stateVersion == "26.11" && home.file.sample.target == "sample"
      && home.file.sample.text == "dev:prefix:${system}:${system}"
      && context homes."dev@host".config == {
        _class = "homeManager"; osClass = null; kind = "prefix";
        enable = true; externalPackageInstall = false;
        nativeHost = null; hasDarwinHost = false;
      };
  helixPrefix = system: homeDirectory: (prefix system).extendModules {
    modules = [ {
      home-manager.users.dev = {
        home = { inherit homeDirectory; stateVersion = "26.11"; };
        programs.helix = { enable = true; settings.theme = "rasmus"; };
      };
    } ];
  };
  helixLinux = helixPrefix "x86_64-linux" "/home/dev";
  helixDarwin = helixPrefix "aarch64-darwin" "/Users/dev";
  helixInvalid = helixLinux.extendModules {
    modules = [ { home-manager.users.dev.programs.helix.settings.editor.rulers = null; } ];
  };
  helixHomes = api.homeConfigurations { inherit helixLinux helixDarwin helixInvalid; };
  rejects = field: value:
    let
      bad = withUsers.extendModules {
        modules = [ { home-manager.users.ada.home.${field} = lib.mkForce value; } ];
      };
    in !(builtins.tryEval bad.config.home-manager.users.ada.home.${field}).success;

  rejectsHome = definition:
    let
      host = withUsers.extendModules { modules = [ { home-manager.users.ada = definition; } ]; };
      homes = api.homeConfigurations { inherit host; };
    in !(builtins.tryEval homes."ada@host".homeFiles.drvPath).success
      && homes."eve@host".homeFiles.drvPath == (api.homeConfigurations { host = withUsers; })."eve@host".homeFiles.drvPath
      && host.config.system.build.toplevel.drvPath == native.config.system.build.toplevel.drvPath;
  rejectsTarget = target: rejectsHome { home.file.sample.target = target; };

  changed = withUsers.extendModules {
    modules = [ { home-manager.users.byte.programs.helix.settings.editor.rulers = [ 96 ]; } ];
  };
  byteDarwin = (prefix "aarch64-darwin").extendModules {
    modules = [ {
      home-manager.users.byte = {
        imports = [ ../profiles/superego/byte/home.nix ];
        home.homeDirectory = "/Users/byte";
        home.stateVersion = "26.11";
      };
    } ];
  };
  homes = api.homeConfigurations { inherit withUsers changed byteDarwin; };

  preservesTarget = host:
    let
      extended = host.extendModules {
        specialArgs.gentooTarget = { kind = "wrong"; system = "wrong"; };
      };
    in extended.config.observed == host.config.observed;
  ambiguous = api.homeConfigurations {
    host = (prefix pkgs.system).extendModules {
      modules = [ { home-manager.users."ada@local" = sample "/home/other"; } ];
    };
    "local@host" = withUsers;
  };

  results = {
    nativeRequiresLinux = !(builtins.tryEval (api.gentooSystem {
      pkgs = api.mkPkgs { system = "aarch64-darwin"; };
      modules = [ ];
    }).options).success;
    homeInterface = (prefix pkgs.system).config.home-manager.backupFileExtension == null
      && shared.config.home-manager.backupFileExtension == "bak"
      && shared.config.system.build.toplevel.drvPath == native.config.system.build.toplevel.drvPath;
    sharedUsers = lib.all (key: context shared.config.home-manager.users.${key} == {
      _class = "homeManager"; osClass = "nixos"; kind = "native";
      enable = true; externalPackageInstall = true;
      nativeHost = "native"; hasDarwinHost = false;
    }) [ "ada" "eve" ];
    staticNative = preservesTarget native;
    staticPrefix = preservesTarget (prefix "aarch64-darwin");
    distinctHomes = !(builtins.tryEval ambiguous."ada@local@host").success
      && ambiguous."eve@local@host".config.home.username == "eve";
    missingMessage = rejectsHome { assertions = [ { assertion = false; } ]; };
    independent = withUsers.config.system.build.toplevel.drvPath == changed.config.system.build.toplevel.drvPath
      && empty.config.system.build.toplevel.drvPath == evil.config.system.build.toplevel.drvPath
      && homes."eve@withUsers".homeFiles.drvPath == homes."eve@changed".homeFiles.drvPath
      && !(homes."byte@withUsers" ? activationPackage);
    rulersChangeHome = homes."byte@withUsers".homeFiles.drvPath != homes."byte@changed".homeFiles.drvPath;
    byteDarwinTargets =
      let
        inherit (homes."byte@byteDarwin".config) home;
        targets = map (file: file.target) (lib.filter (file: file.enable) (lib.attrValues home.file));
      in home.homeDirectory == "/Users/byte"
        && lib.sort builtins.lessThan targets == [
          ".config/helix/config.toml"
          ".config/helix/languages.toml"
          ".config/xonsh/rc.xsh"
        ]
        && builtins.isString homes."byte@byteDarwin".homeFiles.drvPath;
    duplicate = rejectsHome {
      home.file.second = { target = "/home/ada/sample"; text = "duplicate"; };
    };
    helixDefaults =
      let user = helixHomes."dev@helixLinux".config;
      in user.programs.helix.package == null && user.programs.helix.extraPackages == [ ];
    helixRejectsNull = !(builtins.tryEval (
      builtins.deepSeq helixHomes."dev@helixInvalid".config.programs.helix.settings true
    )).success;
    helixNoActivation = !(helixHomes."dev@helixLinux" ? activationPackage);
    helixDarwinEvaluates = builtins.isString helixHomes."dev@helixDarwin".homeFiles.drvPath;
    xdgOutsideHome = rejectsHome {
      xdg = {
        configHome = "/home/ada2/conf";
        configFile.sample.text = "outside home";
      };
    };
    xdgDuplicate = rejectsHome {
      xdg.configFile.sample.text = "XDG file";
      home.file.second = { target = ".config/sample"; text = "ordinary file"; };
    };
    xdgInterface = !users.ada.xdg.userDirs.enable
      && users.ada.xdg.configHome == "/home/ada/.config";
    escape = rejectsTarget "../escape";
    embeddedEscape = rejectsTarget ".config/../../escape";
    outsideHome = rejectsTarget "/home/ada2/sample";
    failedAssertion = rejectsHome {
      assertions = [ { assertion = false; message = "broken home"; } ];
    };
    noUsers = api.homeConfigurations { inherit empty; } == { }
      && empty.config.home-manager.users == { }
      && (prefix pkgs.system).config.home-manager.users == { };
    twoUsers = users.ada.home.homeDirectory == "/home/ada"
      && users.eve.home.homeDirectory == "/home/eve"
      && users.ada.home.file.sample.text == "ada:native:x86_64-linux:x86_64-linux"
      && users.eve.home.file.sample.text == "eve:native:x86_64-linux:x86_64-linux";
    isolated = edited.config.home-manager.users.ada.home.file.sample.text == "changed"
      && edited.config.home-manager.users.eve.home.file.sample.text == users.eve.home.file.sample.text;
    linuxUser = prefixUser "x86_64-linux" "/home/dev";
    darwinUser = prefixUser "aarch64-darwin" "/Users/dev";
    relativeDirectory = rejects "homeDirectory" "relative";
    invalidVersion = rejects "stateVersion" "invalid";
    nativeDefault = native.config.observed == { kind = "native"; system = pkgs.system; }
      && native.config.system.build.toplevel.drvPath == evil.config.system.build.toplevel.drvPath;
    linuxPrefix = prefixOnly "x86_64-linux";
    darwinPrefix = prefixOnly "aarch64-darwin";
    unknownKind = !(builtins.tryEval (api.gentooSystem { kind = "typo"; modules = [ ]; }).config).success;
  };
  failures = lib.attrNames (lib.filterAttrs (_: passed: !passed) results);
in
if failures != [ ] then throw "Failed home checks: ${lib.concatStringsSep ", " failures}"
else pkgs.writeText "aptenodytes-home-evaluation" (builtins.toJSON results)
