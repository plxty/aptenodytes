{ lib, components, succeeds, system, ... }:
let
  host = components.boot;
  disabled = system [ host {
    boot.kernel.enable = lib.mkForce false;
    boot.loader.systemd-boot.enable = lib.mkForce false;
  } ];
  custom = system [ {
    boot.kernelParams = [ "quiet" ''label="test system"'' ];
    boot.kernelPatches = [
      {
        name = "drivers";
        patch = null;
        structuredExtraConfig = with lib.kernel; {
          FOO = module;
          BAR = no;
          BAZ = unset;
          CMDLINE = freeform "quiet splash";
          NR_CPUS = freeform "64";
        };
      }
      { name = "local"; patch = null; structuredExtraConfig.FOO = lib.kernel.yes; }
    ];
  } ];
  invalid = patch: !(succeeds (system [ { boot.kernelPatches = [ patch ]; } ]).artifact.drvPath);
in
{
  bootDisabledHasNoEffects = disabled.manifest.files == { } && disabled.manifest.boot == { };
  bootKernelDoesNotRequireLoader = custom.manifest.boot == { };
  bootCommandLineOrder = custom.config.environment.etc."kernel/cmdline".text
    == "quiet label=\"test system\"\n";
  bootOrderedKernelFragments = custom.config.environment.etc."kernel/config.d/0000-drivers.config".text == ''
    # CONFIG_BAR is not set
    CONFIG_CMDLINE="quiet splash"
    CONFIG_FOO=m
    CONFIG_NR_CPUS=64
  '' && custom.config.environment.etc."kernel/config.d/0001-local.config".text == "CONFIG_FOO=y\n";
  bootInvalidParameterRejected = !(succeeds (system [{
    boot.kernelParams = [ "one two" ];
  }]).artifact.drvPath);
  bootUnsafeFragmentRejected = invalid { name = "../bad"; patch = null; structuredExtraConfig = { }; };
  bootSourcePatchRejected = invalid { name = "patch"; patch = ./fixtures/provider; };
  bootInvalidTristateRejected = invalid {
    name = "driver"; patch = null; structuredExtraConfig.FOO.tristate = "maybe";
  };
  bootUnusedNixOSPathsAreLazy = succeeds (system [ host {
    boot.kernelPackages = throw "Gentoo builds its own kernel";
    boot.loader.systemd-boot.installDeviceTree = throw "no NixOS boot builder";
  } ]).artifact.drvPath;
  bootSeparateBootPartitionRejected = !(succeeds (system [ host {
    boot.loader.systemd-boot.xbootldrMountPoint = "/boot";
  } ]).artifact.drvPath);
}
