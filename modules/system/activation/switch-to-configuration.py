"""Install a built configuration without starting or reloading services."""

import argparse
import configparser
import fcntl
import hashlib
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
from pathlib import Path


def directory(root, name):
    path = root
    for part in name.split("/"):
        if part in {"", ".", ".."}:
            raise ValueError(f"invalid directory: {name!r}")
        path /= part
        if path.is_symlink() or (path.exists() and not path.is_dir()):
            raise ValueError(f"not a real directory: {path}")
    return path


def destination(root, name):
    parent, leaf = name.rsplit("/", 1)
    if leaf in {"", ".", ".."}:
        raise ValueError(f"invalid destination: {name!r}")
    return directory(root, parent) / leaf


LOADER = "efi/loader/loader.conf"
UNITS = "etc/systemd/system/"
STATE = "var/lib/aptenodytes/installed.json"


def managed_path(root, name):
    if not name.startswith(("etc/", "usr/lib/systemd/network/")) and not re.fullmatch(
        r"efi/loader/(?:\._cfg[0-9]{4}_)?loader\.conf", name
    ):
        raise ValueError(f"unexpected profile destination: {name}")
    return destination(root, name)


def fingerprint(path):
    # Compare against what we actually installed (including the resolved root
    # PARTUUID), not what an old manifest proposed or Portage already provided.
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if stat.S_ISLNK(info.st_mode):
        return ["link", os.readlink(path)]
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"unexpected directory or special file: {path}")
    with path.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    return ["file", digest, stat.S_IMODE(info.st_mode), info.st_uid, info.st_gid]


def load_state(path, preview):
    empty = {"schema": 1, "files": {}, "links": {}}
    try:
        if not stat.S_ISREG(path.lstat().st_mode):
            raise ValueError(f"not a regular installation state: {path}")
        state = json.loads(path.read_text())
    except FileNotFoundError:
        return empty
    except PermissionError:
        if not preview:
            raise
        print(
            "Cannot read installation state; preview omits ownership-based changes.",
            file=sys.stderr,
        )
        return empty
    if state["schema"] != 1 or not all(
        isinstance(state[k], dict) for k in ("files", "links")
    ):
        raise ValueError(f"invalid installation state: {path}")
    return state


def save_state(path, state):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        staged = Path(tmp) / "installed.json"
        staged.write_text(json.dumps(state, sort_keys=True) + "\n")
        staged.chmod(0o600)
        staged.replace(path)


def store_path(store, logical):
    # A chroot's absolute /nix/store links cannot be followed on the host.
    relative = Path(logical).relative_to("/nix/store")
    if ".." in relative.parts:
        raise ValueError(f"invalid store source: {logical}")
    return store / relative


def entries(store, manifest):
    modes = manifest.get("modes", {})
    for name, source in sorted(manifest["files"].items()):
        if source.startswith("/nix/store/"):
            mode = int(modes.get(name, "0644"), 8)
            if not 0 <= mode <= 0o777:
                raise ValueError(f"invalid mode for {name}")
            yield name, store_path(store, source).read_bytes(), mode
        elif source.startswith("/") and source != "/" + name:
            # Native paths and /dev/null masks are references, not file data.
            yield name, source, None
        else:
            raise ValueError(f"invalid source for {name}: {source}")
    for name, target in sorted(manifest["links"].items()):
        yield name, target, None


def same_repositories(current, proposed):
    # The old Portage templates and lib.generators.toINI order their sections
    # and keys differently. Do not block bootstrap on a formatting-only change.
    def parse(data):
        parser = configparser.ConfigParser(interpolation=None)
        parser.optionxform = str
        parser.read_string(data.decode())
        return parser

    try:
        return parse(current) == parse(proposed)
    except (configparser.Error, UnicodeDecodeError):
        return False


def status(path, value, mode, *, repository=False):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return "create"
    if stat.S_ISLNK(info.st_mode):
        if mode is None and os.readlink(path) == value:
            return "keep"
    elif stat.S_ISREG(info.st_mode):
        if mode is not None and (repository or info.st_size == len(value)):
            try:
                current = path.read_bytes()
                if current == value or (
                    repository and same_repositories(current, value)
                ):
                    return "keep" if mode == stat.S_IMODE(info.st_mode) else "mode"
            except PermissionError:
                pass  # An unprivileged preview cannot establish equality.
    else:
        raise ValueError(f"unexpected directory or special file: {path}")
    return "conflict"


def config_update(path, value, mode):
    # dispatch-conf keeps only the highest numbered update for each basename.
    # Match Portage even when building a chroot on a host without portage.util.
    pattern = re.compile(r"\._cfg([0-9]{4})_" + re.escape(path.name))
    numbers = (
        int(match[1])
        for entry in path.parent.iterdir()
        if (match := pattern.fullmatch(entry.name))
    )
    last = max(numbers, default=-1)
    if last >= 0:
        previous = path.with_name(f"._cfg{last:04d}_{path.name}")
        if status(previous, value, mode) in ("keep", "mode"):
            return previous, "pending"
    if last == 9999:
        raise ValueError(f"no update slots left for {path}; run dispatch-conf first")
    return path.with_name(f"._cfg{last + 1:04d}_{path.name}"), "queue"


def mount_field(path, field):
    # --target would silently fall back to the host filesystem for an
    # unmounted chroot or ESP. Require the exact mount point instead.
    result = subprocess.run(
        ["findmnt", "-n", "-o", field, "--mountpoint", path],
        text=True,
        stdout=subprocess.PIPE,
        check=False,
    )
    if result.returncode or not result.stdout.strip():
        raise ValueError(f"cannot determine {field} for mount point {path}")
    return result.stdout.strip()


def kernel_cmdline(root, template):
    token = b"@ROOT_PARTUUID@"
    if token not in template:
        return template
    partuuid = mount_field(root, "PARTUUID")
    if not re.fullmatch(
        r"[0-9a-f]{8}-(?:[0-9a-f]{2}|(?:[0-9a-f]{4}-){3}[0-9a-f]{12})",
        partuuid,
        re.IGNORECASE,
    ):
        raise ValueError(f"invalid root PARTUUID for {root}")
    return template.replace(token, partuuid.encode("ascii"))


def bootctl_command(root, loader, preview):
    if loader["efiSysMountPoint"] != "/efi":
        raise ValueError("systemd-boot requires /efi")
    esp = directory(root, "efi")
    if not preview and mount_field(esp, "FSTYPE") != "vfat":
        raise ValueError(f"expected a mounted FAT EFI system partition at {esp}")
    command = ["bootctl", "--esp-path=/efi"]
    if root != Path("/"):
        # Never use host boot binaries or alter host firmware for another root.
        command += [f"--root={root}", "--install-source=image", "--variables=no"]
    elif not loader["canTouchEfiVariables"]:
        command.append("--variables=no")
    return command


def install_bootloader(command):
    probe = subprocess.run(
        [*command, "is-installed"], stdout=subprocess.DEVNULL, check=False
    )
    if probe.returncode == 1:
        subprocess.run([*command, "install"], check=True)
    else:
        probe.check_returncode()
        # The ESP was checked above. An equal or newer binary (ESTALE) is
        # a successful no-op, not a reason to fail every subsequent switch.
        subprocess.run([*command, "--graceful", "update"], check=True)


def systemd_commands(root, plan):
    if not isinstance(plan, dict):
        raise TypeError("expected a systemd plan object")
    # Apply explicit disables last: a vendor unit can enable others via Also=.
    for verb in ("enable", "disable"):
        units = plan.get(verb, [])
        if not isinstance(units, list) or not all(
            re.fullmatch(r"[a-zA-Z0-9@%:_.\\-]+\.[a-z]+", unit) for unit in units
        ):
            raise ValueError(f"invalid systemd {verb} list")
        if units:
            yield (
                verb,
                ["systemctl", f"--root={root}", "--no-reload", verb, "--", *units],
            )


def systemd_links(root):
    # Include aliases, template instances and links added indirectly via Also=.
    # Do not follow links out of the target or claim existing vendor/admin links.
    units = directory(root, UNITS.rstrip("/"))
    links = {}
    if units.exists():
        for path in units.iterdir():
            if path.is_symlink():
                links[UNITS + path.name] = os.readlink(path)
            elif (
                path.name.endswith((".wants", ".requires", ".upholds"))
                and path.is_dir()
            ):
                for child in path.iterdir():
                    if child.is_symlink():
                        links[str(child.relative_to(root))] = os.readlink(child)
    return links


def restore_unit_links(root, before):
    # A batch of enables can fail after creating some links, or systemctl can
    # retarget an existing .wants link even without --force. Undo both cases.
    after = systemd_links(root)
    for name, target in after.items():
        if before.get(name) != target:
            path = destination(root, name)
            if os.readlink(path) == target:
                path.unlink()
    for name, target in before.items():
        if after.get(name) != target:
            path = destination(root, name)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.symlink_to(target)


def reconcile_units(root, commands, state, preview):
    if not commands and not state["links"]:
        return
    before = systemd_links(root)
    owned = {
        name: target
        for name, target in state["links"].items()
        if name in before and before[name] == target
    }
    # Recompute [Install] from the target's actual units. `systemctl disable`
    # would also delete links created by Portage or an administrator.
    if preview:
        for name in sorted(owned):
            print(f"reconcile /{name}")
        for _, command in commands:
            print(*command)
        return
    try:
        for name, target in owned.items():
            path = destination(root, name)
            if os.readlink(path) != target:
                raise ValueError(f"unit link changed during activation: {path}")
            path.unlink()
        for verb, command in commands:
            subprocess.run(command, check=True)
            if verb == "enable":
                enabled = systemd_links(root)
                for name in before.keys() - owned.keys():
                    if enabled.get(name) != before[name]:
                        raise ValueError(
                            f"systemctl would replace unmanaged link /{name}"
                        )
    except (OSError, ValueError, subprocess.CalledProcessError):
        restore_unit_links(root, before)
        raise
    state["links"] = {
        name: target
        for name, target in systemd_links(root).items()
        if name not in before or name in owned
    }


def publish(root, name, value, mode, previous):
    path = managed_path(root, name)
    if value is None:
        if fingerprint(path) != previous:
            raise ValueError(f"file changed during activation: {path}")
        path.unlink()
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    if previous is None and name.startswith("efi/"):
        # FAT has neither hard links nor POSIX permissions.
        with path.open("xb") as output:
            output.write(value)
        return fingerprint(path)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        staged = Path(tmp) / "new"
        if mode is None:
            staged.symlink_to(value)
        else:
            staged.write_bytes(value)
            if not name.startswith("efi/"):
                staged.chmod(mode)
        if previous is not None:
            if fingerprint(path) != previous:
                raise ValueError(f"file changed during activation: {path}")
            staged.replace(path)
        else:
            os.link(staged, path, follow_symlinks=False)
    return fingerprint(path)


def switch(generation, root, action):
    if action != "dry-activate" and generation.parent != root / "nix/store":
        raise ValueError("build the system in the target's Nix store before installing")

    manifest = json.loads((generation / "manifest.json").read_text())
    if manifest["schema"] != 1 or manifest["kind"] != "system":
        raise ValueError("expected a schema-1 system configuration")
    commands = list(systemd_commands(root, manifest.get("systemd", {})))
    loader = manifest.get("boot", {}).get("systemdBoot")
    preview = action == "dry-activate"
    bootctl = bootctl_command(root, loader, preview) if loader else None
    prepare = {"prepare-boot": "etc/kernel/", "prepare-portage": "etc/portage/"}.get(
        action
    )
    state_path = destination(root, STATE)
    state = load_state(state_path, preview)
    files = state["files"]
    desired = set()
    changes = []
    pending = 0
    unit_conflict = False
    for name, value, mode in entries(generation.parent, manifest):
        on_esp = name == LOADER
        if name.startswith("efi/") and (not on_esp or not bootctl or mode is None):
            raise ValueError("loader.conf requires systemd-boot and a file source")
        path = managed_path(root, name)
        desired.add(name)
        if name == "etc/kernel/cmdline" and mode is not None:
            if preview and b"@ROOT_PARTUUID@" in value:
                print(f"Resolve root PARTUUID from {root} for /{name} at switch time")
                if os.path.lexists(path):
                    continue  # The template cannot be compared until resolved.
            else:
                value = kernel_cmdline(root, value)
        repository = name.startswith(
            ("etc/portage/repos.conf/", "etc/portage/binrepos.conf/")
        )
        change = status(path, value, mode, repository=repository)
        if on_esp and change == "mode":
            change = "keep"  # FAT modes are fixed by the mount options.
        detail = (
            f"{mode:04o} /{name}" if mode is not None else f"link /{name} -> {value}"
        )
        previous = files.get(name)
        # A formerly enabled Alias= may become a real unit or a mask. Transfer
        # it to file management only if it is still the link we created.
        if name.startswith(UNITS) and name in state["links"] and not prepare:
            alias = ["link", state["links"][name]]
            if fingerprint(path) == alias:
                previous = alias
                if change == "keep":
                    files[name] = alias
                    del state["links"][name]
        if (
            change in ("conflict", "mode")
            and previous
            and fingerprint(path) == previous
        ):
            change = "replace"
        if change == "conflict":
            update, change = config_update(path, value, mode)
            name = str(update.relative_to(root))
            desired.add(name)
            detail += f" as /{name}"
        # Validate all destinations but publish only this bootstrap phase.
        if prepare and not name.startswith(prepare):
            continue
        if change in ("queue", "pending"):
            pending += 1
            unit_conflict |= name.startswith(UNITS)
        elif change == "mode":
            # dispatch-conf discards updates whose contents are identical.
            print(f"Mode differs: review {detail} manually.", file=sys.stderr)
        print(f"{change} {detail}")
        if change in ("create", "queue", "replace"):
            changes.append(
                (name, value, mode, previous if change == "replace" else None)
            )

    # Never infer ownership from the contents of /etc or an old GC root. In
    # particular, identical pre-existing files and foreign ._cfg updates stay.
    obsolete = files.keys() - desired
    if prepare:
        obsolete = {name for name in obsolete if name.startswith(prepare)}
    for name in sorted(obsolete):
        path = managed_path(root, name)
        if (
            name.startswith("efi/")
            and not bootctl
            and not preview
            and mount_field(directory(root, "efi"), "FSTYPE") != "vfat"
        ):
            raise ValueError("expected a mounted FAT EFI system partition at /efi")
        current = fingerprint(path)
        if current is None:
            del files[name]
        elif current == files[name]:
            print(f"remove /{name}")
            changes.append((name, None, None, current))
        else:
            print(
                f"Preserving modified obsolete /{name}; review manually.",
                file=sys.stderr,
            )
            if prepare:
                raise ValueError(f"resolve obsolete /{name} before emerge")
            # Once relinquished, even a later identical vendor file is foreign.
            del files[name]

    if unit_conflict:
        print("Deferring systemd enablement; run dispatch-conf and switch again.")
    if action in ("check", "dry-activate"):
        if bootctl:
            print(*bootctl, "install (if absent) or update")
        if not unit_conflict:
            reconcile_units(root, commands, state, True)
        return
    if prepare and not changes and not pending:
        if obsolete:
            save_state(state_path, state)
        return

    # Keep each installed generation alive: copied units reference store helpers
    # and trigger lists. Never drop an older root during a partial switch.
    pin = destination(root, f"nix/var/nix/gcroots/aptenodytes/{generation.name}")
    target = f"/nix/store/{generation.name}"
    pin.parent.mkdir(parents=True, exist_ok=True)
    if not pin.is_symlink() or os.readlink(pin) != target:
        pin.symlink_to(target)

    # Record completed work even if a later bootctl/systemctl step fails. A
    # retry must distinguish our copies from pre-existing administrator files.
    try:
        for name, value, mode, previous in changes:
            result = publish(root, name, value, mode, previous)
            if result is None:
                del files[name]
            else:
                files[name] = result
                state["links"].pop(name, None)
        print(f"Installed {len(changes)} changes under {root}; services not reloaded.")
        if pending:
            print(f"Pending updates: {pending}. Run dispatch-conf on the target.")
        if any(name.startswith("etc/kernel/") for name, *_ in changes):
            print("Rebuild sys-kernel/gentoo-kernel to apply changes to existing UKIs.")
        if prepare:
            if pending:
                raise ValueError(f"resolve pending /{prepare} updates before emerge")
            return
        if bootctl:
            install_bootloader(bootctl)
        if not unit_conflict:
            reconcile_units(root, commands, state, False)
    finally:
        save_state(state_path, state)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "action",
        choices=("switch", "dry-activate", "check", "prepare-boot", "prepare-portage"),
        help="install, preview, check, or stage kernel and Portage inputs before emerge",
    )
    parser.add_argument(
        "--root", type=Path, default=Path("/"), help="Gentoo root (default: /)"
    )
    args = parser.parse_args()
    try:
        root = args.root.resolve(strict=True)
        if not root.is_dir():
            raise ValueError(f"not a directory: {root}")
        generation = Path(__file__).resolve().parents[1]
        fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            switch(generation, root, args.action)
        finally:
            os.close(fd)
    except (
        OSError,
        ValueError,
        KeyError,
        TypeError,
        subprocess.CalledProcessError,
    ) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
