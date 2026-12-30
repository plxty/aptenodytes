"""Exercise burn and the real installer with disposable stores and fake Portage."""

import configparser
import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SWITCH = REPO / "modules/system/activation/switch-to-configuration.py"


class SwitchTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.root = self.work / "target"
        self.root.mkdir()
        self.log = self.work / "log"
        self.log.touch()
        self.manifest = {
            "schema": 1,
            "kind": "system",
            "files": {
                "etc/router.conf": "/nix/store/config",
                "etc/router.rules": "/nix/store/rules",
                "etc/systemd/system/disabled.service": "/dev/null",
            },
            "links": {
                "etc/native": "/usr/lib/vendor",
                "etc/relative": "router.conf",
            },
            "modes": {"etc/router.rules": "0400"},
        }
        self.stub(
            "nix",
            """
            test "$3" = build
            test "$4" = '..#gentooConfigurations."evil".config.system.build.toplevel'
            echo nix >> "$LOG"
            echo /nix/store/gentoo-system-evil
            """,
        )
        self.stub("rsync", 'echo rsync >> "$LOG"')
        self.stub(
            "arch-chroot",
            """
            test "$1" = "$TARGET"
            shift
            echo "$*" >> "$LOG"
            case "$1" in
                emerge)
                    if [[ $* == *'@world' ]]; then
                        echo portage > "$TARGET/etc/router.conf"
                        echo update > "$TARGET/etc/._cfg0000_router.conf"
                        exit "$WORLD_EXIT"
                    fi ;;
                portageq)
                    test "$*" = "portageq envvar GENTOO_BINHOST"
                    source ../profiles/triplet/linux/uefi/x86-64-v3/make.defaults
                    echo "$GENTOO_BINHOST" ;;
                passwd) echo "$3 P" ;;
            esac
            """,
        )

    def stub(self, name, body):
        path = self.work / name
        path.write_text(f"#!/usr/bin/env bash\nset -eu\n{body}\n")
        path.chmod(0o755)

    def build(self, root):
        store = root / "nix/store"
        generation = store / "gentoo-system-evil"
        (generation / "bin").mkdir(parents=True)
        command = generation / "bin/switch-to-configuration"
        command.write_bytes(b"#!/usr/bin/python3 -I\n" + SWITCH.read_bytes())
        command.chmod(0o755)
        (generation / "manifest.json").write_text(json.dumps(self.manifest))
        (store / "config").write_text("from Nix\n")
        (store / "rules").write_text("rules\n")

    def next_generation(self):
        store = self.root / "nix/store"
        generation = store / "gentoo-system-evil"
        generation.rename(store / f"previous-{len(list(store.iterdir()))}")
        self.build(self.root)

    def burn(self, *flags, profile="evil", world_exit=0, success=True):
        result = subprocess.run(
            [REPO / "scripts/burn.sh", *flags, profile, "target"],
            cwd=self.work,
            env={
                "PATH": f"{self.work}:/usr/bin:/bin",
                "LOG": str(self.log),
                "TARGET": str(self.root),
                "XDG_CACHE_HOME": str(self.work / "cache"),
                "WORLD_EXIT": str(world_exit),
            },
            text=True,
            check=False,
            capture_output=True,
            timeout=15,
        )
        self.assertEqual(result.returncode == 0, success, result)
        return result

    def boot_profile(self):
        self.manifest["boot"] = {
            "systemdBoot": {"efiSysMountPoint": "/efi", "canTouchEfiVariables": True}
        }
        self.manifest["files"].update(
            {
                "etc/kernel/cmdline": "/nix/store/cmdline",
                "etc/kernel/config.d/0000-local.config": "/nix/store/fragment",
                "efi/loader/loader.conf": "/nix/store/loader.conf",
            }
        )
        self.build(self.root)
        store = self.root / "nix/store"
        (store / "cmdline").write_text("root=PARTUUID=@ROOT_PARTUUID@ rw\n")
        (store / "fragment").write_text("CONFIG_EFI_ZBOOT=y\n")
        (store / "loader.conf").write_text("timeout 2\n")
        (self.root / "efi").mkdir()
        self.stub(
            "findmnt",
            """
            case "$*" in
                "-n -o FSTYPE --mountpoint $TARGET/efi") echo vfat ;;
                "-n -o PARTUUID --mountpoint $TARGET") echo 01234567-89ab-cdef-0123-456789abcdef ;;
                *) exit 1 ;;
            esac
            """,
        )
        self.stub(
            "bootctl",
            """
            test "$1" = --esp-path=/efi
            test "$2" = "--root=$TARGET"
            test "$3" = --install-source=image
            test "$4" = --variables=no
            test -f "$TARGET/efi/loader/loader.conf"
            echo "bootctl ${!#}" >> "$LOG"
            case "${!#}" in
                is-installed) test -e "$TARGET/efi/installed" ;;
                install) touch "$TARGET/efi/installed" ;;
                update) test "$5" = --graceful; test -e "$TARGET/efi/installed" ;;
                *) exit 2 ;;
            esac
            """,
        )

    def test_kernel_inputs_before_emerge_and_bootctl_after_success(self):
        self.boot_profile()
        self.stub(
            "arch-chroot",
            """
            test "$1" = "$TARGET"
            test "$(<"$TARGET/etc/kernel/cmdline")" = \
                'root=PARTUUID=01234567-89ab-cdef-0123-456789abcdef rw'
            grep -qx 'CONFIG_EFI_ZBOOT=y' "$TARGET/etc/kernel/config.d/0000-local.config"
            if [[ $* == *'@world' ]]; then
                test ! -e "$TARGET/efi/loader/loader.conf"
                test ! -e "$TARGET/etc/router.conf"
                echo world >> "$LOG"
            fi
            if [[ $2 == passwd ]]; then echo "$4 P"; fi
            """,
        )
        self.burn("--switch")
        self.assertEqual(
            self.log.read_text().splitlines(),
            ["nix", "rsync", "world", "bootctl is-installed", "bootctl install"],
        )
        loader = self.root / "efi/loader/loader.conf"
        self.assertEqual(loader.read_text(), "timeout 2\n")
        loader.chmod(0o700)  # Simulate fixed VFAT permissions.
        repeat = self.burn("--switch-only")
        self.assertIn("Installed 0 changes", repeat.stdout)
        self.assertNotIn("Mode differs", repeat.stderr)
        self.assertEqual(self.log.read_text().count("bootctl install"), 1)
        self.assertEqual(self.log.read_text().count("bootctl update"), 1)
        loader.write_text("timeout 10\n")
        self.burn("--switch-only")
        self.assertEqual(loader.read_text(), "timeout 10\n")
        update = loader.with_name("._cfg0000_loader.conf")
        self.assertEqual(update.read_text(), "timeout 2\n")
        update.chmod(0o700)
        self.burn("--switch-only")
        self.assertFalse(loader.with_name("._cfg0001_loader.conf").exists())

    def test_failed_world_does_not_install_loader(self):
        self.boot_profile()
        self.burn("--switch", world_exit=1, success=False)
        self.assertTrue((self.root / "etc/kernel/cmdline").is_file())
        self.assertFalse((self.root / "efi/loader").exists())
        self.assertNotIn("bootctl", self.log.read_text())

    def test_pending_kernel_input_stops_before_emerge(self):
        self.boot_profile()
        cmdline = self.root / "etc/kernel/cmdline"
        cmdline.parent.mkdir(parents=True)
        cmdline.write_text("custom\n")
        result = self.burn("--switch", success=False)
        self.assertIn("dispatch-conf", result.stdout)
        self.assertEqual(cmdline.read_text(), "custom\n")
        self.assertTrue(cmdline.with_name("._cfg0000_cmdline").is_file())
        self.assertEqual(self.log.read_text(), "nix\n")

    def test_missing_esp_or_root_partuuid_fails_before_writing(self):
        self.boot_profile()
        for output in ("exit 1", "echo ext4", "echo vfat"):
            self.stub("findmnt", output)
            self.burn("--switch", success=False)
            self.assertFalse((self.root / "etc").exists())
            self.assertFalse(list((self.root / "efi").iterdir()))
        self.assertEqual(self.log.read_text(), "nix\nnix\nnix\n")

    def test_preview_does_not_touch_target(self):
        self.manifest["systemd"] = {"enable": ["example.service"]}
        self.stub("systemctl", "exit 1")
        self.build(self.work / "cache/aptenodytes/nix")
        result = self.burn("--dry-run")
        self.assertIn("create 0400 /etc/router.rules", result.stdout)
        self.assertIn("enable -- example.service", result.stdout)
        self.assertEqual(list(self.root.iterdir()), [])
        self.assertEqual(self.log.read_text(), "nix\n")

    def test_reject_home_manifest(self):
        self.manifest["kind"] = "home"
        self.build(self.root)
        result = self.burn("--switch-only", success=False)
        self.assertIn("expected a schema-1 system configuration", result.stderr)
        self.assertFalse((self.root / "etc").exists())
        self.assertFalse((self.root / "var/lib/aptenodytes/installed.json").exists())

    def test_switch_only_copies_pins_and_is_idempotent(self):
        self.build(self.root)
        self.burn("--switch-only")
        config = self.root / "etc/router.conf"
        self.assertFalse(config.is_symlink())
        self.assertEqual(config.read_text(), "from Nix\n")
        self.assertEqual(stat.S_IMODE(config.stat().st_mode), 0o644)
        self.assertEqual(
            stat.S_IMODE((self.root / "etc/router.rules").stat().st_mode), 0o400
        )
        for name, target in self.manifest["links"].items():
            self.assertEqual(os.readlink(self.root / name), target)
        self.assertEqual(
            os.readlink(self.root / "etc/systemd/system/disabled.service"), "/dev/null"
        )
        pin = self.root / "nix/var/nix/gcroots/aptenodytes/gentoo-system-evil"
        self.assertEqual(os.readlink(pin), "/nix/store/gentoo-system-evil")
        self.assertIn("Installed 0 changes", self.burn("--switch-only").stdout)
        self.assertEqual(self.log.read_text(), "nix\nnix\n")

    def test_switch_reconciles_only_unchanged_installed_paths(self):
        self.manifest["files"].update(
            {
                "etc/sudoers.d/wheel": "/nix/store/rules",
                "etc/preexisting": "/nix/store/config",
                "usr/lib/systemd/network/50-old.network": "/nix/store/config",
            }
        )
        self.build(self.root)
        etc = self.root / "etc"
        etc.mkdir()
        (etc / "preexisting").write_text("from Nix\n")
        (etc / "native").symlink_to(self.manifest["links"]["etc/native"])
        self.burn("--switch-only")
        (etc / "router.conf").write_text("admin\n")
        (etc / "router.rules").chmod(0o600)
        (etc / "relative").unlink()
        (etc / "relative").symlink_to("elsewhere")
        self.manifest["files"] = {}
        self.manifest["links"] = {}
        self.next_generation()
        self.build(self.work / "cache/aptenodytes/nix")
        before = (self.root / "var/lib/aptenodytes/installed.json").read_bytes()
        self.assertIn("remove /etc/sudoers.d/wheel", self.burn("--dry-run").stdout)
        self.assertTrue((etc / "sudoers.d/wheel").exists())
        self.assertEqual(
            (self.root / "var/lib/aptenodytes/installed.json").read_bytes(), before
        )
        result = self.burn("--switch-only")
        self.assertIn("Preserving modified obsolete", result.stderr)
        self.assertFalse((etc / "sudoers.d/wheel").exists())
        self.assertFalse(
            (self.root / "usr/lib/systemd/network/50-old.network").exists()
        )
        self.assertFalse((etc / "systemd/system/disabled.service").is_symlink())
        self.assertEqual((etc / "preexisting").read_text(), "from Nix\n")
        self.assertTrue((etc / "native").is_symlink())
        self.assertEqual((etc / "router.conf").read_text(), "admin\n")
        self.assertEqual(stat.S_IMODE((etc / "router.rules").stat().st_mode), 0o600)
        self.assertEqual(os.readlink(etc / "relative"), "elsewhere")
        # A subsequent vendor update must not reactivate an old claim.
        (etc / "router.conf").write_text("from Nix\n")
        self.burn("--switch-only")
        self.assertEqual((etc / "router.conf").read_text(), "from Nix\n")

    def test_unreadable_state_is_preview_only(self):
        self.build(self.root)
        self.build(self.work / "cache/aptenodytes/nix")
        self.burn("--switch-only")
        state = self.root / "var/lib/aptenodytes/installed.json"
        state.chmod(0)
        if os.access(state, os.R_OK):
            self.skipTest("running with permission to read mode 000 files")
        self.assertIn("preview omits ownership", self.burn("--dry-run").stderr)
        self.burn("--switch-only", success=False)

    def test_replace_owned_files_and_retire_only_our_pending_updates(self):
        self.build(self.root)
        self.burn("--switch-only")
        etc = self.root / "etc"
        (etc / "router.rules").chmod(0o600)
        (etc / "router.rules").write_text("edited\n")
        (etc / "._cfg0000_router.rules").write_text("from Portage\n")
        self.manifest["files"]["etc/router.conf"] = "/nix/store/rules"
        self.manifest["links"]["etc/native"] = "new-target"
        self.next_generation()
        self.burn("--switch-only")
        self.assertEqual((etc / "router.conf").read_text(), "rules\n")
        self.assertEqual(os.readlink(etc / "native"), "new-target")
        self.assertTrue((etc / "._cfg0001_router.rules").exists())
        del self.manifest["files"]["etc/router.rules"]
        self.next_generation()
        self.burn("--switch-only")
        self.assertEqual((etc / "router.rules").read_text(), "edited\n")
        self.assertEqual((etc / "._cfg0000_router.rules").read_text(), "from Portage\n")
        self.assertFalse((etc / "._cfg0001_router.rules").exists())

    def test_prepare_removes_only_obsolete_phase_inputs_even_after_failed_burn(self):
        self.boot_profile()
        self.manifest["files"]["etc/portage/package.use/example"] = "/nix/store/config"
        self.next_generation()
        self.burn("--switch-only")
        del self.manifest["files"]["etc/kernel/config.d/0000-local.config"]
        del self.manifest["files"]["etc/portage/package.use/example"]
        del self.manifest["files"]["etc/router.rules"]
        self.next_generation()
        kernel = self.root / "etc/kernel/config.d/0000-local.config"
        kernel.write_text("edited\n")
        result = self.burn("--switch", success=False)
        self.assertIn("before emerge", result.stderr)
        self.assertEqual(kernel.read_text(), "edited\n")
        self.assertTrue((self.root / "etc/portage/package.use/example").exists())
        kernel.write_text("CONFIG_EFI_ZBOOT=y\n")
        self.burn("--switch", world_exit=1, success=False)
        self.assertFalse(kernel.exists())
        self.assertFalse((self.root / "etc/portage/package.use/example").exists())
        self.assertTrue((self.root / "etc/router.rules").exists())

    def test_enablement_tracks_changes_but_preserves_unmanaged_links(self):
        vendor = self.root / "usr/lib/systemd/system"
        vendor.mkdir(parents=True)
        unit = "[Service]\nExecStart=/usr/bin/true\n[Install]\nWantedBy=one.target\n"
        (vendor / "sshd.service").write_text(unit + "Alias=ssh.service\n")
        system = self.root / "etc/systemd/system"
        administrator = system / "extra.target.wants/sshd.service"
        administrator.parent.mkdir(parents=True)
        administrator.symlink_to("/usr/lib/systemd/system/sshd.service")
        self.manifest["files"]["etc/systemd/system/local.service"] = "/nix/store/unit"
        self.manifest["systemd"] = {"enable": ["sshd.service", "local.service"]}
        self.build(self.root)
        (self.root / "nix/store/unit").write_text(unit)
        self.burn("--switch-only")
        self.assertTrue((system / "ssh.service").is_symlink())
        self.assertTrue((system / "one.target.wants/local.service").is_symlink())
        self.manifest["systemd"] = {"enable": ["local.service"]}
        self.manifest["files"]["etc/systemd/system/ssh.service"] = "/dev/null"
        self.manifest["files"]["etc/systemd/system/local.service"] = (
            "/nix/store/updated"
        )
        self.next_generation()
        (self.root / "nix/store/updated").write_text(
            unit.replace("one.target", "two.target")
        )
        self.burn("--switch-only")
        self.assertFalse((system / "one.target.wants/local.service").is_symlink())
        self.assertTrue((system / "two.target.wants/local.service").is_symlink())
        self.assertFalse((system / "one.target.wants/sshd.service").is_symlink())
        self.assertEqual(os.readlink(system / "ssh.service"), "/dev/null")
        self.assertFalse(list(system.glob("._cfg*")))
        self.assertTrue(administrator.is_symlink())
        self.manifest["systemd"] = {}
        del self.manifest["files"]["etc/systemd/system/ssh.service"]
        self.manifest["files"]["etc/systemd/system/local.service"] = "/dev/null"
        self.next_generation()
        self.burn("--switch-only")
        self.assertEqual(os.readlink(system / "local.service"), "/dev/null")
        self.assertFalse((system / "ssh.service").is_symlink())
        self.assertFalse((system / "two.target.wants/local.service").is_symlink())
        self.assertTrue(administrator.is_symlink())

    def test_conflicting_unit_defers_systemctl_until_dispatch_conf(self):
        self.stub("systemctl", 'echo systemctl >> "$LOG"')
        name = "etc/systemd/system/example.service.d/overrides.conf"
        self.manifest["files"][name] = "/nix/store/config"
        self.manifest["systemd"] = {"enable": ["example.service"]}
        self.build(self.root)
        path = self.root / name
        path.parent.mkdir(parents=True)
        path.write_text("[Install]\nWantedBy=old.target\n")
        result = self.burn("--switch-only")
        self.assertIn("Deferring systemd", result.stdout)
        self.assertNotIn("systemctl", self.log.read_text())
        path.with_name("._cfg0000_overrides.conf").replace(path)
        self.burn("--switch-only")
        self.assertIn("systemctl", self.log.read_text())

    def test_systemctl_installs_vendor_and_local_units_offline(self):
        unit = "[Service]\nExecStart=/usr/bin/true\n[Install]\nWantedBy=multi-user.target\n"
        vendor = self.root / "usr/lib/systemd/system"
        vendor.mkdir(parents=True)
        (vendor / "example.service").write_text(unit + "Alias=alias.service\n")
        (vendor / "old.service").write_text(unit)
        (vendor / "multi-user.target").write_text("[Unit]\nDescription=Test\n")
        system = self.root / "etc/systemd/system"
        wants = system / "multi-user.target.wants"
        wants.mkdir(parents=True)
        old = wants / "old.service"
        old.symlink_to("/usr/lib/systemd/system/old.service")
        self.manifest["files"]["etc/systemd/system/local@sample.service"] = (
            "/nix/store/unit"
        )
        self.manifest["systemd"] = {
            "enable": ["example.service", "local@sample.service"],
            "disable": ["old.service"],
        }
        self.build(self.root)
        (self.root / "nix/store/unit").write_text(unit)
        for _ in range(2):
            self.burn("--switch-only")
            self.assertFalse(old.is_symlink())
            self.assertTrue((wants / "local@sample.service").is_symlink())
            self.assertTrue((wants / "example.service").is_symlink())
            self.assertTrue((system / "alias.service").is_symlink())

    def test_partial_enablement_rolls_back_and_retry_uses_installed_state(self):
        self.stub(
            "systemctl",
            'ln -s /usr/lib/systemd/system/old.service "$TARGET/etc/systemd/system/old.service"',
        )
        self.manifest["systemd"] = {"enable": ["old.service"]}
        self.build(self.root)
        self.burn("--switch-only")
        system = self.root / "etc/systemd/system"
        old = system / "old.service"
        local = system / "local.service"
        local.symlink_to("/usr/lib/systemd/system/local.service")
        self.manifest["systemd"] = {"enable": ["new.service"]}
        self.manifest["files"]["etc/added"] = "/nix/store/config"
        self.next_generation()
        for status in (1, 0):
            self.stub(
                "systemctl",
                f"""
                cd "$TARGET/etc/systemd/system"
                ln -s /usr/lib/systemd/system/new.service new.service
                ln -sfn new.service local.service
                exit {status}
            """,
            )
            self.burn("--switch-only", success=False)
            self.assertFalse((system / "new.service").is_symlink())
            self.assertEqual(os.readlink(old), "/usr/lib/systemd/system/old.service")
            self.assertEqual(
                os.readlink(local), "/usr/lib/systemd/system/local.service"
            )
            self.assertTrue((self.root / "etc/added").exists())
        self.manifest["systemd"] = {}
        del self.manifest["files"]["etc/added"]
        self.next_generation()
        self.burn("--switch-only")
        self.assertFalse(old.is_symlink())
        self.assertFalse((self.root / "etc/added").exists())
        self.assertTrue(local.is_symlink())

    def test_systemctl_failure_fails_switch_after_install(self):
        self.manifest["systemd"] = {"enable": ["example.service"]}
        self.stub(
            "systemctl",
            """
            test -f "$TARGET/etc/router.rules"
            echo "$*" >> "$LOG"
            exit 1
            """,
        )
        self.build(self.root)
        self.burn("--switch", success=False)
        self.assertEqual(
            self.log.read_text().splitlines()[-1],
            f"--root={self.root} --no-reload enable -- example.service",
        )

    def test_invalid_unit_rejected_before_install(self):
        self.manifest["systemd"] = {"enable": ["../other.service"]}
        self.build(self.root)
        self.burn("--switch-only", success=False)
        self.assertFalse((self.root / "etc").exists())

    def test_preview_and_queue_conflict_once_even_with_yes(self):
        self.build(self.work / "cache/aptenodytes/nix")
        self.build(self.root)
        etc = self.root / "etc"
        etc.mkdir()
        current = etc / "router.rules"
        current.write_text("custom")
        update = etc / "._cfg0000_router.rules"
        self.assertIn(f"as /etc/{update.name}", self.burn("--dry-run").stdout)
        self.assertEqual(list(etc.iterdir()), [current])

        result = self.burn("--switch-only", "--yes")
        self.assertIn("dispatch-conf", result.stdout)
        self.assertEqual(current.read_text(), "custom")
        self.assertEqual(update.read_text(), "rules\n")
        self.assertEqual(stat.S_IMODE(update.stat().st_mode), 0o400)
        self.assertEqual((etc / "router.conf").read_text(), "from Nix\n")
        again = self.burn("--switch-only")
        self.assertIn("Installed 0 changes", again.stdout)
        self.assertIn("dispatch-conf", again.stdout)
        self.assertEqual(list(etc.glob("._cfg*")), [update])

    def test_only_latest_pending_update_counts(self):
        name = "usr/lib/systemd/network/50-lo.network"
        self.manifest["files"][name] = "/nix/store/config"
        self.build(self.root)
        network = self.root / "usr/lib/systemd/network"
        network.mkdir(parents=True)
        (network / "50-lo.network").write_text("local")
        (network / "._cfg0001_50-lo.network").write_text("from Nix\n")
        (network / "._cfg0005_50-lo.network").write_text("edited")
        (network / "._cfg9999_50-lo.network.bak").write_text("backup")
        self.burn("--switch-only")
        self.assertEqual((network / "50-lo.network").read_text(), "local")
        self.assertEqual((network / "._cfg0005_50-lo.network").read_text(), "edited")
        self.assertEqual(
            (network / "._cfg0006_50-lo.network").read_text(), "from Nix\n"
        )

    def test_conflicting_links_are_not_followed_or_overwritten(self):
        self.build(self.root)
        outside = self.work / "external"
        outside.write_text("keep")
        etc = self.root / "etc"
        etc.mkdir()
        (etc / "router.conf").symlink_to(outside)
        (etc / "native").symlink_to("missing")
        self.burn("--switch-only")
        self.assertEqual(outside.read_text(), "keep")
        self.assertEqual((etc / "router.conf").readlink(), outside)
        self.assertEqual((etc / "._cfg0000_router.conf").read_text(), "from Nix\n")
        self.assertEqual(os.readlink(etc / "native"), "missing")
        self.assertEqual(os.readlink(etc / "._cfg0000_native"), "/usr/lib/vendor")
        self.burn("--switch-only")
        self.assertFalse((etc / "._cfg0001_native").is_symlink())

    def test_permission_only_difference_is_reported_not_queued(self):
        self.build(self.root)
        current = self.root / "etc/router.rules"
        current.parent.mkdir()
        current.write_text("rules\n")
        current.chmod(0o600)
        self.assertIn("0400 /etc/router.rules", self.burn("--switch-only").stderr)
        self.assertEqual(stat.S_IMODE(current.stat().st_mode), 0o600)
        self.assertFalse(list(current.parent.glob("._cfg*")))

    def test_exhausted_numbers_fail_before_writing(self):
        self.build(self.root)
        etc = self.root / "etc"
        etc.mkdir()
        (etc / "router.rules").write_text("custom")
        (etc / "._cfg9999_router.rules").write_text("older")
        result = self.burn("--switch-only", success=False)
        self.assertIn("dispatch-conf", result.stderr)
        self.assertFalse((etc / "router.conf").exists())
        self.assertFalse((etc / "._cfg10000_router.rules").exists())

    def test_symlinked_parent_is_rejected_before_burn(self):
        self.build(self.root)
        (self.root / "etc").symlink_to(self.work)
        self.burn("--switch", success=False)
        self.assertEqual(self.log.read_text(), "nix\n")
        self.assertFalse((self.work / "router.conf").exists())

    def test_obsolete_parent_redirect_is_rejected_before_changes(self):
        self.manifest["files"]["etc/retired/old"] = "/nix/store/config"
        self.build(self.root)
        self.burn("--switch-only")
        original = self.root / "etc/retired"
        moved = self.work / "moved"
        original.rename(moved)
        original.symlink_to(moved)
        del self.manifest["files"]["etc/retired/old"]
        self.manifest["files"]["etc/new"] = "/nix/store/config"
        self.next_generation()
        self.burn("--switch-only", success=False)
        self.assertTrue((moved / "old").is_file())
        self.assertFalse((self.root / "etc/new").exists())

    def test_failed_world_does_not_switch(self):
        self.manifest["systemd"] = {"enable": ["example.service"]}
        self.stub("systemctl", 'echo systemctl >> "$LOG"')
        self.build(self.root)
        self.burn("--switch", world_exit=1, success=False)
        self.assertNotIn("systemctl", self.log.read_text())
        self.assertEqual((self.root / "etc/router.conf").read_text(), "portage\n")
        self.assertFalse((self.root / "etc/._cfg0001_router.conf").exists())
        self.assertFalse((self.root / "etc/router.rules").exists())

    def test_switch_queues_after_portage_update(self):
        self.build(self.root)
        etc = self.root / "etc"
        etc.mkdir()
        (etc / "router.conf").write_text("custom")
        self.burn("--switch")
        self.assertIn("emerge -va -uND @world", self.log.read_text())
        self.assertEqual((etc / "router.conf").read_text(), "portage\n")
        self.assertEqual((etc / "._cfg0000_router.conf").read_text(), "update\n")
        self.assertEqual((etc / "._cfg0001_router.conf").read_text(), "from Nix\n")

    def test_native_portage_staged_after_webrsync_before_eselect(self):
        self.manifest["files"].update(
            {
                "etc/portage/repos.conf/aptenodytes.conf": "/nix/store/overlay",
                "etc/portage/repos.conf/gentoo.conf": "/nix/store/gentoo",
            }
        )
        self.build(self.root)
        store = self.root / "nix/store"
        (store / "overlay").write_text("[aptenodytes]\npriority = 3\n")
        (store / "gentoo").write_text("[gentoo]\nsync-type = git\n")
        self.stub(
            "arch-chroot",
            """
            test "$1" = "$TARGET"
            repos="$TARGET/etc/portage/repos.conf"
            case "$2" in
                emerge-webrsync) test ! -e "$repos/gentoo.conf" ;;
                eselect|emerge)
                    cmp "$repos/gentoo.conf" "$TARGET/nix/store/gentoo"
                    cmp "$repos/aptenodytes.conf" "$TARGET/nix/store/overlay"
                    test ! -e "$TARGET/etc/router.conf" ;;
                passwd) echo "$4 P" ;;
            esac
            echo "$2" >> "$LOG"
            """,
        )
        self.burn("--switch")
        self.assertEqual(
            self.log.read_text().splitlines()[:5],
            ["nix", "emerge-webrsync", "rsync", "eselect", "emerge"],
        )
        self.assertFalse(list(self.root.rglob("._cfg*")))
        repos = self.root / "etc/portage/repos.conf"
        (repos / "gentoo.conf").write_text("[gentoo]\nsync-type = git\npriority = 1\n")
        self.log.write_text("")
        result = self.burn("--switch", success=False)
        self.assertIn("dispatch-conf", result.stdout)
        self.assertEqual(self.log.read_text().splitlines(), ["nix", "emaint", "rsync"])
        self.assertEqual(
            (repos / "._cfg0000_gentoo.conf").read_text(),
            (store / "gentoo").read_text(),
        )
        self.assertIn("priority = 1", (repos / "gentoo.conf").read_text())

    def test_portage_migration_keeps_equivalent_repository_files(self):
        name = "etc/portage/repos.conf/gentoo.conf"
        self.manifest["files"][name] = "/nix/store/gentoo"
        self.build(self.root)
        (self.root / "nix/store/gentoo").write_text(
            "[gentoo]\npriority = -1000\nsync-type = git\n"
        )
        repo = self.root / name
        repo.parent.mkdir(parents=True)
        old = "# existing\n[gentoo]\nsync-type = git\npriority = -1000\n"
        repo.write_text(old)
        self.burn("--switch")
        self.assertEqual(repo.read_text(), old)
        self.assertFalse(list(repo.parent.glob("._cfg*")))

    def test_plain_burn_does_not_require_nix(self):
        portage = self.root / "etc/portage"
        portage.mkdir(parents=True)
        (portage / "make.conf").write_text('USE="custom"\n')
        result = self.burn("--yes")
        self.assertIn("--switch-only", result.stderr)
        self.assertNotIn("nix", self.log.read_text())
        self.assertIn("emerge -uND @world", self.log.read_text())
        self.assertEqual((portage / "make.conf").read_text(), 'USE="custom"\n')
        gentoo = portage / "repos.conf/gentoo.conf"
        self.assertIn("location = /var/db/repos/gentoo\n", gentoo.read_text())
        self.assertIn("sync-type = git", gentoo.read_text())
        binrepo = (portage / "binrepos.conf/gentoo.conf").read_text()
        self.assertIn("/x86-64-v3\n", binrepo)
        self.assertIn("location = /var/cache/binhost/gentoo\n", binrepo)
        gentoo.write_text("# local\n")
        self.burn("--yes")
        self.assertEqual(gentoo.read_text(), "# local\n")

    def check_prefix_portage(self, profile, repo, sync):
        # Intercept the Prefix shell itself; never execute host Portage.
        (self.root / "usr/bin").mkdir(parents=True)
        (self.root / "home").mkdir()
        self.stub("target/usr/bin/bash", 'echo "${@:5}" >> "$LOG"')
        portage = self.root / "etc/portage"
        (portage / "make.conf").mkdir(parents=True)
        fragment = portage / "make.conf/0100_bootstrap_prefix_make.conf"
        fragment.write_text("# bootstrap\n")
        self.burn("--yes", profile=profile)
        self.assertNotIn("nix", self.log.read_text())
        self.assertIn("emerge -uND @world", self.log.read_text())
        self.assertEqual(fragment.read_text(), "# bootstrap\n")
        self.assertFalse((portage / "binrepos.conf").exists())
        parser = configparser.ConfigParser(interpolation=None)
        parser.read(sorted((portage / "repos.conf").glob("*.conf")))
        self.assertEqual(parser.defaults()["main-repo"], repo)
        self.assertEqual(parser.defaults()["eclass-overrides"], "aptenodytes")
        self.assertEqual(parser[repo]["sync-type"], sync)
        if repo == "gentoo_prefix":
            self.assertEqual(parser[repo]["aliases"], "gentoo")
        self.assertEqual(
            set(parser.sections()),
            {repo, "guru", "gentoo-zh", "nix-guix", "aptenodytes"},
        )
        for name in parser.sections():
            self.assertEqual(
                parser[name]["location"], f"{self.root}/var/db/repos/{name}"
            )

    def test_linux_prefix_bootstrap(self):
        self.check_prefix_portage("twenty", "gentoo", "git")

    def test_macos_guest_bootstrap(self):
        self.check_prefix_portage("subsys", "gentoo_prefix", "rsync")

    def test_prefix_switch_rejected_before_build(self):
        self.burn("--switch", profile="twenty", success=False)
        self.assertEqual(self.log.read_text(), "")
