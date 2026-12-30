{ lib, succeeds, system, ... }:
let
  empty = system [ ];
  rejected = portage: !(succeeds (system [{ inherit portage; }]).artifact.drvPath);
  fragments = system [
    {
      portage = {
        makeConf.FEATURES = "getbinpkg binpkg-request-signature";
        package.acceptKeywords."=dev-libs/libevent-2.2.2" = [ "**" ];
        package.use."sys-apps/busybox" = [ "static" ];
        package.mask = [ ">=dev-python/jsonschema-4.18.0" ];
        profile.package.useForce."llvm-runtimes/libcxx" = [ "-clang" ];
      };
    }
    { portage.package.use."sys-apps/busybox" = lib.mkAfter [ "-pam" ]; }
  ];
  text = file: fragments.config.environment.etc."portage/${file}/aptenodytes".text;
in
{
  portageEnabledByDefault = empty.config.portage.enable;
  portageDisabled = (system [ ../profiles/iglu/evil/portage.nix {
    portage.enable = false;
  } ]).manifest.files == { };
  portageDisabledIsLazy = succeeds (system [{
    portage.enable = false;
    portage.repos = throw "disabled repositories should not be evaluated";
  }]).artifact.drvPath;
  portageEmpty = empty.manifest.files == { };
  portageFragments = text "make.conf" == "FEATURES='getbinpkg binpkg-request-signature'\n"
    && text "package.accept_keywords" == "=dev-libs/libevent-2.2.2 **\n"
    && text "package.use" == "sys-apps/busybox static -pam\n"
    && text "package.mask" == ">=dev-python/jsonschema-4.18.0\n"
    && text "profile/package.use.force" == "llvm-runtimes/libcxx -clang\n";
  portageNoTraversal = rejected { repos."../bad.conf".test.location = "/tmp"; };
  portageNoSectionInjection = rejected { repos."test.conf"."bad]\n[other".priority = 1; };
  portageNoLineInjection = rejected { binrepos."test.conf".test.sync-uri = "one\ntwo"; };
  portageNoInvalidVariables = rejected { makeConf."bad name" = "foo"; };
  portageNoInvalidAtoms = rejected { package.use."bad name" = [ "test" ]; };
  portageNoInvalidTokens = rejected { package.acceptKeywords."dev-libs/libevent" = [ "~*\n*" ]; };
}
