"""Install a built configuration without starting or reloading services."""

import argparse
import configparser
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
            yield ["systemctl", f"--root={root}", "--no-reload", verb, "--", *units]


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
    changes = []
    installed = pending = 0
    for name, value, mode in entries(generation.parent, manifest):
        on_esp = name == "efi/loader/loader.conf"
        if on_esp:
            if not bootctl or mode is None:
                raise ValueError("loader.conf requires systemd-boot and a file source")
        elif not name.startswith(("etc/", "usr/lib/systemd/network/")):
            raise ValueError(f"unexpected profile destination: {name}")
        path = destination(root, name)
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
        if change == "conflict":
            update, change = config_update(path, value, mode)
            name = str(update.relative_to(root))
            detail += f" as /{name}"
        # Validate all destinations but publish only this bootstrap phase.
        if prepare and not name.startswith(prepare):
            continue
        if change == "create":
            installed += 1
        elif change in ("queue", "pending"):
            pending += 1
        elif change == "mode":
            # dispatch-conf discards updates whose contents are identical.
            print(f"Mode differs: review {detail} manually.", file=sys.stderr)
        print(f"{change} {detail}")
        if change in ("create", "queue"):
            changes.append((name, value, mode))

    if action in ("check", "dry-activate"):
        if bootctl:
            print(*bootctl, "install (if absent)")
        for command in commands:
            print(*command)
        return
    if prepare and not changes and not pending:
        return

    # Keep each installed generation alive: copied units reference store helpers
    # and trigger lists. Never drop an older root during a partial switch.
    pin = destination(root, f"nix/var/nix/gcroots/aptenodytes/{generation.name}")
    target = f"/nix/store/{generation.name}"
    pin.parent.mkdir(parents=True, exist_ok=True)
    if not pin.is_symlink() or os.readlink(pin) != target:
        pin.symlink_to(target)

    for name, value, mode in changes:
        path = destination(root, name)
        path.parent.mkdir(parents=True, exist_ok=True)
        # FAT has neither hard links nor POSIX permissions. Use exclusive
        # creation on the ESP, including for dispatch-conf updates.
        if name.startswith("efi/loader/"):
            with path.open("xb") as output:
                output.write(value)
            continue
        # Publish without overwriting a file or symlink created since preflight.
        with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
            staged = Path(tmp) / "new"
            if mode is None:
                staged.symlink_to(value)
            else:
                staged.write_bytes(value)
                staged.chmod(mode)
            os.link(staged, path, follow_symlinks=False)
    print(f"Installed {installed} changes under {root}; services not reloaded.")
    if pending:
        print(f"Pending updates: {pending}. Run dispatch-conf on the target.")

    if any(name.startswith("etc/kernel/") for name, _, _ in changes):
        print("Rebuild sys-kernel/gentoo-kernel to apply changes to existing UKIs.")
    if prepare:
        if pending:
            raise ValueError(f"resolve pending /{prepare} updates before emerge")
        return
    if bootctl:
        install_bootloader(bootctl)
    for command in commands:
        subprocess.run(command, check=True)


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
        switch(generation, root, args.action)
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
