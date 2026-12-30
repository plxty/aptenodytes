{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.portage;
  namedAttrs = pattern: valueType: types.addCheck (types.attrsOf valueType)
    (attrs: lib.all (name: builtins.match pattern name != null) (lib.attrNames attrs));
  line = types.strMatching "[^\r\n]*";
  identifier = "[A-Za-z0-9_][A-Za-z0-9_.+-]*";
  settings = namedAttrs identifier (types.oneOf [ line types.int types.bool ]);
  repositoryFiles = directory: mkOption {
    type = namedAttrs "${identifier}[.]conf" (namedAttrs identifier settings);
    default = { };
    description = "INI files in /etc/portage/${directory}, keyed by filename, section and setting.";
  };
  atom = "[^[:space:]#/]+/[^[:space:]#/]+";
  packageSettings = file: mkOption {
    type = namedAttrs atom (types.listOf (types.strMatching "[^[:space:]#]+"));
    default = { };
    description = "Package atoms and their ordered tokens for /etc/portage/${file}.";
  };

  iniFiles = directory: lib.mapAttrs' (name: sections:
    lib.nameValuePair "portage/${directory}/${name}" {
      text = lib.generators.toINI {
        mkKeyValue = lib.generators.mkKeyValueDefault { } " = ";
      } sections;
    });
  fragment = directory: lines: lib.optionalAttrs (lines != [ ]) {
    "portage/${directory}/aptenodytes".text = lib.concatLines lines;
  };
  packages = directory: attrs: fragment directory (lib.mapAttrsToList
    (name: tokens: lib.concatStringsSep " " ([ name ] ++ tokens)) attrs);
in
{
  options.portage = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to install the declared /etc/portage files.";
    };
    repos = repositoryFiles "repos.conf";
    binrepos = repositoryFiles "binrepos.conf";
    makeConf = mkOption {
      type = namedAttrs "[A-Za-z_][A-Za-z0-9_]*" line;
      default = { };
      description = "Variable assignments in /etc/portage/make.conf/aptenodytes.";
    };
    package = {
      acceptKeywords = packageSettings "package.accept_keywords";
      use = packageSettings "package.use";
      mask = mkOption {
        type = types.listOf (types.strMatching atom);
        default = [ ];
        description = "Ordered package masks in /etc/portage/package.mask/aptenodytes.";
      };
    };
    profile.package.useForce = packageSettings "profile/package.use.force";
  };

  # Leave make.profile to eselect and never replace a whole Portage directory.
  config.environment.etc = lib.mkIf cfg.enable (
    iniFiles "repos.conf" cfg.repos
    // iniFiles "binrepos.conf" cfg.binrepos
    // fragment "make.conf" (lib.mapAttrsToList
      (key: value: "${key}=${lib.escapeShellArg value}") cfg.makeConf)
    // packages "package.accept_keywords" cfg.package.acceptKeywords
    // packages "package.use" cfg.package.use
    // fragment "package.mask" cfg.package.mask
    // packages "profile/package.use.force" cfg.profile.package.useForce
  );
}
