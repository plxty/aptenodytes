{ lib, components, succeeds, system, ... }:
let
  sudo = system [ components.sudo { security.sudo.enable = lib.mkForce false; } ];
  sshd = system [ components.sshd { services.openssh.enable = lib.mkForce false; } ];
  custom = system [{
    security.sudo = {
      enable = true;
      extraRules = [{
        users = [ "backup" 123 ];
        groups = [ 456 ];
        host = "server";
        runAs = "root";
        commands = [
          { command = "/usr/bin/true"; options = [ "NOEXEC" "PASSWD" ]; }
          "/usr/bin/false"
        ];
      }];
    };
  }];
in
{
  sudoDisabled = sudo.manifest.files == { };
  sudoNoImplicitGrants = (system [{ security.sudo.enable = true; }]).manifest.files == { };
  sudoStructuredRules = custom.config.environment.etc."sudoers.d/wheel".source.text == ''
    backup server=(root) NOEXEC:PASSWD: /usr/bin/true, /usr/bin/false
    #123 server=(root) NOEXEC:PASSWD: /usr/bin/true, /usr/bin/false
    %#456 server=(root) NOEXEC:PASSWD: /usr/bin/true, /usr/bin/false
  '';
  sudoMultilineRejected = !(succeeds (system [{
    security.sudo.enable = true;
    security.sudo.extraRules = [{ users = [ "test\nother" ]; commands = [ "ALL" ]; }];
  }]).artifact.drvPath);
  sshdDisabled = sshd.manifest.vendorUnits == [ ] && sshd.manifest.systemd.enable == [ ];
  sshdUpstreamAlias = (system [ components.sshd ]).config.services.openssh.enable
    && (system [{ services.openssh.enable = true; }]).manifest.systemd.enable == [ "sshd.service" ];
  sshdMaskWins = (system [ components.sshd {
    systemd.services.sshd.enable = false;
  } ]).manifest.systemd.enable == [ ];
  sshdVendorSettingsLazy = succeeds (system [ components.sshd {
    services.openssh.package = throw "Gentoo supplies sshd";
  } ]).artifact.drvPath;
}
