{
  # sys-apps/portage:ridgeni still installs these during bootstrap. Keep the
  # declaration available for evaluation without giving the files two owners.
  portage.repos = {
    "gentoo.conf" = {
      DEFAULT = {
        main-repo = "gentoo";
        eclass-overrides = "aptenodytes";
      };
      gentoo = {
        priority = -1000;
        location = "/var/db/repos/gentoo";
        sync-type = "git";
        sync-uri = "https://mirrors.nju.edu.cn/git/gentoo.git";
        auto-sync = "yes";
        sync-openpgp-key-path = "/usr/share/openpgp-keys/gentoo-release.asc";
        sync-openpgp-keyserver = "https://keys.gentoo.org";
        sync-openpgp-key-refresh-retry-count = 40;
        sync-openpgp-key-refresh-retry-overall-timeout = 1200;
        sync-openpgp-key-refresh-retry-delay-exp-base = 2;
        sync-openpgp-key-refresh-retry-delay-max = 60;
        sync-openpgp-key-refresh-retry-delay-mult = 4;
        sync-git-verify-commit-signature = true;
      };
    };
    "aptenodytes.conf" = {
      guru = {
        priority = 0;
        location = "/var/db/repos/guru";
        sync-type = "git";
        sync-uri = "https://github.com/gentoo/guru.git";
        auto-sync = "yes";
      };
      gentoo-zh = {
        priority = 1;
        location = "/var/db/repos/gentoo-zh";
        sync-type = "git";
        sync-uri = "https://mirror.nju.edu.cn/git/gentoo-zh.git";
        auto-sync = "yes";
      };
      nix-guix = {
        priority = 2;
        location = "/var/db/repos/nix-guix";
        sync-type = "git";
        sync-uri = "https://github.com/trofi/nix-guix-gentoo.git";
      };
      aptenodytes = {
        priority = 3;
        location = "/var/db/repos/aptenodytes";
        auto-sync = "no";
      };
    };
  };

  portage.binrepos."gentoo.conf".gentoo = {
    priority = 1;
    sync-uri = "https://mirrors.tuna.tsinghua.edu.cn/gentoo/releases/amd64/binpackages/23.0/x86-64-v3";
    location = "/var/cache/binhost/gentoo";
    verify-signature = true;
  };
}
