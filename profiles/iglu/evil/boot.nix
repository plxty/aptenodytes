{ lib, ... }:
{
  boot = {
    # Resolve the mounted target, not the build host, during activation.
    kernelParams = [ "root=PARTUUID=@ROOT_PARTUUID@" "rootflags=subvol=@gentoo" "rw" ];
    kernelPatches = [
      {
        name = "localmod";
        patch = null;
        structuredExtraConfig = with lib.kernel; {
          EFI_ZBOOT = yes;
          SCSI_FC_ATTRS = yes;
          HYPERV_STORAGE = yes;
          SCSI_LPFC_DEBUG_FS = yes;
          HYPERV_KEYBOARD = yes;
          HYPERV_VMBUS = yes;
        };
      }
    ];
    loader = {
      systemd-boot.enable = true;
      timeout = 2;
    };
  };
}
