{ lib, components, succeeds, system, ... }:
let
  host = components.boot;
  disabled = system [ host {
    boot.kernel.enable = lib.mkForce false;
    boot.loader.systemd-boot.enable = lib.mkForce false;
  } ];
  patch = name: structuredExtraConfig: { inherit name structuredExtraConfig; patch = null; };
  custom = system [ {
    boot.kernelParams = [ "quiet" ''label="test system"'' ];
    boot.kernelPatches = with lib.kernel; [
      (patch "drivers" {
        FOO = lib.mkForce yes;
        BAR = no;
        BAZ = yes;
        CMDLINE = freeform "quiet splash";
        NR_CPUS = freeform "64";
        USB = lib.mkDefault no;
      })
      (patch "local" {
        FOO = module;
        BAZ = lib.mkForce unset;
        USB = module;
      })
    ];
  } ];
  invalid = patches: !(succeeds (system [{ boot.kernelPatches = patches; }]).artifact.drvPath);
  defaults = system [{ boot.loader.systemd-boot.enable = true; }];
  loader = system [{
    boot.kernel.enable = false;
    boot.loader = {
      timeout = null;
      efi.canTouchEfiVariables = true;
      systemd-boot = { enable = true; editor = false; consoleMode = "max"; };
    };
  }];
in
{
  bootDisabledHasNoEffects = disabled.manifest.files == { } && disabled.manifest.boot == { };
  bootKernelDoesNotRequireLoader = custom.manifest.boot == { };
  bootCommandLineOrder = custom.config.environment.etc."kernel/cmdline".text
    == "quiet label=\"test system\"\n";
  bootMergedKernelPriorities = builtins.attrNames custom.manifest.files == [
    "etc/kernel/cmdline" "etc/kernel/config.d/0000-merged.config"
  ] && custom.config.environment.etc."kernel/config.d/0000-merged.config".text == ''
    # CONFIG_BAR is not set
    CONFIG_CMDLINE="quiet splash"
    CONFIG_FOO=y
    CONFIG_NR_CPUS=64
    CONFIG_USB=m
  '';
  bootKernelConflictRejected = invalid [
    (patch "drivers" { FOO = lib.kernel.module; })
    (patch "local" { FOO = lib.kernel.yes; })
  ];
  bootInvalidParameterRejected = !(succeeds (system [{
    boot.kernelParams = [ "one two" ];
  }]).artifact.drvPath);
  bootUnsafeFragmentRejected = invalid [ (patch "../bad" { }) ];
  bootSourcePatchRejected = invalid [ ((patch "source" { }) // { patch = ./fixtures/provider; }) ];
  bootMissingPatchRejected = invalid [ { name = "missing"; structuredExtraConfig = { }; } ];
  bootLegacyConfigRejected = invalid [ ((patch "legacy" { }) // { extraConfig = "FOO y"; }) ];
  bootInvalidTristateRejected = invalid [ (patch "driver" { FOO.tristate = "maybe"; }) ];
  bootLoaderDefaults = defaults.config.system.build.loaderConfig.text == ''
    timeout 5
    console-mode keep
  '' && defaults.manifest.boot.systemdBoot == {
    efiSysMountPoint = "/efi";
    canTouchEfiVariables = false;
  };
  bootNumericConsoleMode = builtins.all (consoleMode: (system [{
    boot.loader.systemd-boot = { enable = true; inherit consoleMode; };
  }]).config.system.build.loaderConfig.text == "timeout 5\nconsole-mode 2\n") [ "2" 2 ];
  bootLoaderWithoutEditor = loader.config.system.build.loaderConfig.text == ''
    timeout menu-force
    editor 0
    console-mode max
  '' && loader.manifest.boot.systemdBoot.canTouchEfiVariables
    && builtins.attrNames loader.manifest.files == [ "efi/loader/loader.conf" ];
  bootOtherEspRejected = !(succeeds (system [ host {
    boot.loader.efi.efiSysMountPoint = "/boot";
  } ]).artifact.drvPath);
  bootUnusedNixOSPathsAreLazy = succeeds (system [ host {
    boot.kernelPackages = throw "Gentoo builds its own kernel";
    boot.loader.systemd-boot.installDeviceTree = throw "no NixOS boot builder";
  } ]).artifact.drvPath;
  bootSeparateBootPartitionRejected = !(succeeds (system [ host {
    boot.loader.systemd-boot.xbootldrMountPoint = "/boot";
  } ]).artifact.drvPath);
}
