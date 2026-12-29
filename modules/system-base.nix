# Shared host configuration and upstream systemd unit rendering.
{ config, lib, utils, ... }:
let
  inherit (lib) mkOption types;
  option = type: default: mkOption { inherit type default; };
  systemd = utils.systemdUtils;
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
      services = option systemd.types.services { };
      sockets = option systemd.types.sockets { };
      units = option systemd.types.units { };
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
    systemd.units =
      lib.mapAttrs' (_: service:
        lib.nameValuePair service.name (systemd.lib.serviceToUnit service)
      ) config.systemd.services
      // lib.mapAttrs' (_: socket:
        lib.nameValuePair socket.name (systemd.lib.socketToUnit socket)
      ) config.systemd.sockets;
  };
}
