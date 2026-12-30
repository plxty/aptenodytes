# Shared host configuration and upstream systemd unit rendering.
{ config, lib, utils, ... }:
let
  inherit (lib) mkOption types;
  option = type: default: mkOption { inherit type default; };
  systemd = utils.systemdUtils;
  units = config.systemd.units;
  aliases = lib.concatMap (unit: lib.optionals unit.enable unit.aliases) (lib.attrValues units);

  # NixOS renders only WantedBy and builds the other links itself. Leave the
  # entire [Install] section to the final unit, including raw systemd.units.
  render = convert: _: def: lib.nameValuePair def.name (
    convert (def // { wantedBy = [ ]; }) // { inherit (def) wantedBy; }
  );
  installFields = unit: lib.filterAttrs (_: values: values != [ ]) {
    WantedBy = unit.wantedBy;
    RequiredBy = unit.requiredBy;
    UpheldBy = unit.upheldBy;
    Alias = unit.aliases;
  };
  # enable alone means unmasked. Static units have no boot links to install.
  installable = unit: unit.enable && installFields unit != { };
  withInstall = name: unit:
    let
      text = lib.optionalString (unit.text != null) unit.text + "\n[Install]\n"
        + lib.concatLines (lib.mapAttrsToList
          (key: values: "${key}=${lib.concatStringsSep " " values}") (installFields unit));
    in if !installable unit then unit else unit // {
      inherit text;
      unit = systemd.lib.makeUnit name { inherit text; enable = true; };
    };
in
{
  options = {
    networking.hostName = option types.str "";
    networking.domain = option (types.nullOr types.str) null;
    systemd = {
      enableStrictShellChecks = option types.bool false;
      globalEnvironment = option (types.attrsOf (types.nullOr types.str)) { };
      defaultPath = option (types.listOf types.package) [ ];
      additionalUpstreamSystemUnits = option (types.listOf systemd.lib.unitNameType) [ ];
      enabledUnits = mkOption {
        type = types.listOf systemd.lib.unitNameType;
        description = "Units to enable at switch time, including unmodified Gentoo services.";
        apply = names: lib.unique (lib.filter (name: units.${name}.enable or true) names);
      };
      disabledUnits = mkOption {
        type = types.listOf systemd.lib.unitNameType;
        default = [ ];
        description = "Units to disable at switch time without masking them.";
      };
      services = option systemd.types.services { };
      sockets = option systemd.types.sockets { };
      units = (option systemd.types.units { }) // { apply = lib.mapAttrs withInstall; };
    };
  };

  config = {
    assertions = [
      {
        assertion = let names = map (unit: unit.name)
          (builtins.attrValues config.systemd.services ++ builtins.attrValues config.systemd.sockets);
          in builtins.length names == builtins.length (lib.unique names);
        message = "Systemd services and sockets must have unique rendered unit names.";
      }
      {
        assertion = builtins.all (name:
          systemd.lib.unitNameType.check name && config.systemd.units.${name}.name == name
        ) (builtins.attrNames config.systemd.units);
        message = "Systemd unit names must be valid and match their attribute keys.";
      }
      {
        assertion = lib.length aliases == lib.length (lib.unique aliases)
          && lib.intersectLists aliases (lib.attrNames units) == [ ];
        message = "Systemd aliases must be unique and cannot shadow another unit.";
      }
      {
        assertion = lib.intersectLists config.systemd.disabledUnits config.systemd.enabledUnits == [ ];
        message = "Cannot both enable and disable the same systemd unit.";
      }
      {
        assertion = builtins.all (service: service.startAt == [ ])
          (builtins.attrValues config.systemd.services);
        message = "systemd.services.*.startAt is unsupported: this stage does not generate timers.";
      }
      {
        assertion = builtins.all (unit:
          unit.overrideStrategy == "asDropinIfExists"
          || builtins.elem unit.name config.systemd.additionalUpstreamSystemUnits
        ) (builtins.attrValues config.systemd.units);
        message = "Systemd asDropin requires an explicitly declared native vendor unit.";
      }
    ];
    systemd.enabledUnits = lib.attrNames (lib.filterAttrs (_: installable) units);
    systemd.units =
      lib.mapAttrs' (render systemd.lib.serviceToUnit) config.systemd.services
      // lib.mapAttrs' (render systemd.lib.socketToUnit) config.systemd.sockets;
  };
}
