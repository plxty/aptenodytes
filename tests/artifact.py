"""Shared checks for native configuration trees and the ridgeni baseline."""

import argparse
import json
import os
import subprocess
import tempfile
from collections import defaultdict
from pathlib import Path

UNIT_DIR = "etc/systemd/system/"
VENDOR_DIR = "/usr/lib/systemd/system/"


def parser(description):
    result = argparse.ArgumentParser(description=description)
    result.add_argument("--artifact", required=True)
    result.add_argument(
        "--repo", type=Path, default=Path(__file__).resolve().parents[1]
    )
    result.add_argument("--store-root", default="/nix/store")
    return result


def baseline(repo, target):
    """Generate a reference in a temporary directory, never the live tree."""
    with tempfile.TemporaryDirectory() as temp:
        subprocess.run(
            [
                "/usr/bin/bash",
                "-c",
                'set -ea; source "$1"; exec /usr/bin/python3 "$2" "$3" "$4"',
                "baseline",
                repo / "profiles/iglu/evil/make.defaults",
                repo / "scripts/gen-network.py",
                target,
                temp,
            ],
            check=True,
        )
        return {file.name: file.read_bytes() for file in Path(temp).iterdir()}


def ini(text):
    """Preserve repeated sections/directives and normalize systemd booleans."""
    sections = defaultdict(list)
    block = None
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith(("#", ";")):
            continue
        if line.startswith("[") and line.endswith("]"):
            block = defaultdict(list)
            sections[line[1:-1]].append(block)
        else:
            key, value = line.split("=", 1)
            block[key].append({"yes": "true", "no": "false"}.get(value, value))
    return dict(sections)


class Artifact:
    def __init__(self, args):
        self.store_root = args.store_root.rstrip("/")
        root = self.physical(args.artifact)
        manifest_path = root / "manifest.json"
        assert manifest_path.is_file() and not manifest_path.is_symlink()
        self.manifest = json.loads(manifest_path.read_text())
        assert self.manifest["schema"] == 1 and self.manifest["kind"] == "system"
        self.files = self.manifest["files"]
        self.links = self.manifest["links"]
        for entries in (self.files, self.links):
            assert isinstance(entries, dict)
            for name, target in entries.items():
                assert os.readlink(root / name) == target, (name, target)
        self.names = self.files.keys() | self.links.keys()
        leaves = {
            str(path.relative_to(root))
            for path in root.rglob("*")
            if path.is_symlink() or path.is_file()
        }
        expected = self.names | {"manifest.json"}
        assert leaves == expected, leaves ^ expected
        assert not any(
            name.startswith("etc/ppp/keys/")
            or name in {"etc/ppp/chap-secrets", "etc/ppp/pap-secrets"}
            for name in self.names
        ), "credentials must remain external"
        assert not os.path.lexists(root / "etc/ppp/keys")

    def physical(self, path):
        # Absolute links inside a user-owned store still start with /nix/store.
        path = str(path)
        for _ in range(40):
            if path.startswith("/nix/store/"):
                path = self.store_root + path[len("/nix/store") :]
            resolved = os.path.realpath(path)
            if resolved == path:
                return Path(path)
            path = resolved
        raise AssertionError(f"symlink loop: {path}")

    def text(self, name):
        return self.physical(self.files[name]).read_text()
