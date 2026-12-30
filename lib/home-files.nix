{ lib, pkgs, user }:
let
  # HM resolves targets against homeDirectory and checks for duplicates.
  # Validate before prefixing: an absolute path must not become relative.
  destination = target:
    if lib.any (part: lib.elem part [ "" "." ".." ]) (lib.splitString "/" target)
    then throw "Invalid home.file target: ${target}"
    else "home-files/${target}";
  enabled = lib.filterAttrs (_: file: file.enable) user.home.file;
  files = lib.mapAttrs' (_: file:
    lib.nameValuePair (destination file.target) "${user.lib.file.sourceStorePath file}"
  ) enabled;
  # checkAssertWarn collects failures by message, skipping missing attributes.
  assertions = map (a: { message = "Home assertion failed without a message"; } // a)
    user.assertions;
  tree = pkgs.configurationTree {
    name = "home-manager-files";
    manifest = {
      schema = 1;
      kind = "home";
      inherit (user.home) username homeDirectory stateVersion;
      inherit files;
      links = { };
    };
  };
in
lib.asserts.checkAssertWarn assertions user.warnings (
  tree.overrideAttrs (old: {
    # Unlike system links to native paths, home sources must be readable
    # regular files after their producing derivations have built.
    buildCommand = old.buildCommand + (if files == { } then ''
      mkdir -p "$out/home-files"
    '' else ''
      for source in ${lib.escapeShellArgs (lib.attrValues files)}; do
        if [[ ! -f "$source" || ! -r "$source" ]]; then
          echo "Expected a readable home file: $source" >&2
          exit 1
        fi
      done
    '');
  })
)
