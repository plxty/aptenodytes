{ lib, components, succeeds, system, ... }:
let
  defaults = system [ ];
  sudo = system [ components.sudo {
    security.sudo.enable = lib.mkForce false;
    security.sudo.execWheelOnly = true;
  } ];
  sshd = system [ components.sshd {
    services.openssh.enable = lib.mkForce false;
    services.openssh.settings.PasswordAuthentication = false;
  } ];
  custom = system [{
    security.sudo = {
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
  sudoDisabled = sudo.manifest.files == { } && succeeds sudo.artifact.drvPath;
  sudoNoImplicitGrants = defaults.config.security.sudo.enable && defaults.manifest.files == { };
  sudoVendorPackageLazy = succeeds (system [ components.sudo {
    security.sudo.package = throw "Gentoo supplies sudo";
  } ]).artifact.drvPath;
  sudoUnsupportedPolicyRejected = lib.all (policy: !(succeeds (system [{
    security.sudo = policy;
  }]).artifact.drvPath)) [
    { execWheelOnly = true; }
    { wheelNeedsPassword = true; }
    { defaultOptions = [ "NOEXEC" ]; }
    { extraConfig = "Defaults use_pty"; }
    { configFile = "Defaults use_pty"; }
  ];
  sudoStructuredRules = custom.config.environment.etc."sudoers.d/wheel".source.text == ''
    backup server=(root) NOEXEC:PASSWD: /usr/bin/true, /usr/bin/false
    #123 server=(root) NOEXEC:PASSWD: /usr/bin/true, /usr/bin/false
    %#456 server=(root) NOEXEC:PASSWD: /usr/bin/true, /usr/bin/false
  '';
  sudoMultilineRejected = !(succeeds (system [{
    security.sudo.enable = true;
    security.sudo.extraRules = [{ users = [ "test\nother" ]; commands = [ "ALL" ]; }];
  }]).artifact.drvPath);
  sshdDisabled = sshd.manifest.vendorUnits == [ ] && sshd.manifest.systemd.enable == [ ]
    && succeeds sshd.artifact.drvPath;
  sshdUnsupportedPolicyRejected = lib.all (policy: !(succeeds (system [ components.sshd {
    services.openssh = policy;
  } ]).artifact.drvPath)) [
    { settings.PasswordAuthentication = false; }
    { settings.PermitRootLogin = "no"; }
    { settings.PermitRootLogin = "prohibit-password"; } # Explicit, even though it matches the option default.
    { settings.KbdInteractiveAuthentication = lib.mkDefault false; }
    { settings.AuthenticationMethods = "publickey"; }
    { passwordAuthentication = false; }
    { authorizedKeysInHomedir = false; }
    { generateHostKeys = false; }
    { startWhenNeeded = true; }
    { sftpServerExecutable = "internal-sftp"; }
    { openFirewall = true; }
    { extraConfig = "PermitRootLogin no"; }
  ];
  sshdUpstreamAlias = (system [ components.sshd ]).config.services.openssh.enable
    && (system [{ services.openssh.enable = true; }]).manifest.systemd.enable == [ "sshd.service" ];
  sshdMaskWins = (system [ components.sshd {
    systemd.services.sshd.enable = false;
  } ]).manifest.systemd.enable == [ ];
  sshdVendorSettingsLazy = succeeds (system [ components.sshd {
    services.openssh.package = throw "Gentoo supplies sshd";
    services.openssh.settings.PasswordAuthentication = lib.mkIf false false;
  } ]).artifact.drvPath;
}
