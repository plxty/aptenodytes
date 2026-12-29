# Describe the owned filesystem tree. Construction is separate from activation.
{ lib, config }:
let
  mergeOwned = sets: lib.foldl' (result: entries:
    lib.foldl' (current: name:
      if current ? ${name} && current.${name} != entries.${name} then
        throw "configuration destination collision: ${name}"
      else
        current // { ${name} = entries.${name}; }
    ) result (builtins.attrNames entries)
  ) { } sets;

  # Unlike toString on a path, interpolation copies a literal source into
  # the store and preserves its dependency context for the artifact's closure.
  reference = value: if builtins.isPath value then "${value}" else toString value;
  units = builtins.attrValues config.systemd.units;
  vendorUnits = lib.unique config.systemd.additionalUpstreamSystemUnits;
  isVendor = name: builtins.elem name vendorUnits;

  # Match the ridgeni layout: generated network files live under /usr/lib,
  # leaving /etc available for administrator overrides. Preserve explicit
  # sources and unrelated environment.etc entries rather than re-rendering them.
  networkNames = builtins.attrNames config.systemd.network.units;
  networkEtcNames = map (name: "systemd/network/${name}") networkNames;
  networkFiles = map (name: {
    "usr/lib/systemd/network/${name}" =
      reference config.environment.etc."systemd/network/${name}".source;
  }) networkNames;
  etcFiles = lib.mapAttrsToList (name: file: {
    "etc/${name}" = reference file.source;
  }) (lib.filterAttrs (name: _: !(builtins.elem name networkEtcNames)) config.environment.etc);
  unitFiles = map (unit: {
    ${"etc/systemd/system/${unit.name}" + lib.optionalString (unit.enable && isVendor unit.name) ".d/overrides.conf"} =
      if unit.enable then "${unit.unit}/${unit.name}" else "/dev/null";
  }) units;

  unitLinks = unit:
    let
      target = if isVendor unit.name then "/usr/lib/systemd/system/${unit.name}" else unit.name;
      dependencies = suffix: parents: map (parent: {
        "etc/systemd/system/${parent}.${suffix}/${unit.name}" =
          if lib.hasPrefix "/" target then target else "../${target}";
      }) parents;
    in
    dependencies "wants" unit.wantedBy
    ++ dependencies "requires" unit.requiredBy
    ++ dependencies "upholds" unit.upheldBy
    ++ map (alias: { "etc/systemd/system/${alias}" = target; }) unit.aliases;
in
{
  schema = 1;
  kind = "system";
  inherit vendorUnits;
  files = mergeOwned (networkFiles ++ etcFiles ++ unitFiles);
  links = mergeOwned (lib.concatMap unitLinks units);
  services = mergeOwned (lib.mapAttrsToList (_: service: {
    ${service.name} = {
      inherit (service)
        enable wantedBy restartIfChanged reloadIfChanged stopIfChanged notSocketActivated;
      restartTriggers = map reference (lib.flatten service.restartTriggers);
      reloadTriggers = map reference (lib.flatten service.reloadTriggers);
    };
  }) config.systemd.services);
}
