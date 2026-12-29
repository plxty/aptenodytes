# Describe the owned filesystem tree. Construction is separate from activation.
{ lib, config }:
let
  mergeOwned = lib.zipAttrsWith (name: values:
    let first = builtins.head values;
    in if builtins.all (value: value == first) values then first
    else throw "configuration destination collision: ${name}"
  );

  # Unlike toString on a path, interpolation copies a literal source into
  # the store and preserves its dependency context for the artifact's closure.
  reference = value: if builtins.isPath value then "${value}" else toString value;
  units = builtins.attrValues config.systemd.units;
  vendorUnits = lib.unique config.systemd.additionalUpstreamSystemUnits;
  isVendor = name: builtins.elem name vendorUnits;

  # Match the ridgeni layout: generated network files live under /usr/lib,
  # leaving /etc available for administrator overrides. Preserve explicit
  # sources and unrelated environment.etc entries rather than re-rendering them.
  networkDestinations = lib.mapAttrs' (name: _:
    lib.nameValuePair "systemd/network/${name}" "usr/lib/systemd/network/${name}"
  ) config.systemd.network.units;
  destination = name: networkDestinations.${name} or "etc/${name}";
  etcFiles = lib.mapAttrsToList (name: file: {
    ${destination name} = reference file.source;
  }) config.environment.etc;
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
  files = mergeOwned (etcFiles ++ unitFiles);
  # Store objects are read-only. These modes apply to installed copies only.
  modes = lib.mapAttrs' (name: file: lib.nameValuePair (destination name) file.mode)
    (lib.filterAttrs (_: file: file.mode != "0644") config.environment.etc);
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
