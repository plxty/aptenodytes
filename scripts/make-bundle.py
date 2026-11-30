#!/usr/bin/env python3

import json
import mimetypes
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from subprocess import check_call
from typing import Any, Self, override

from portage.versions import catpkgsplit


def github_request(
    url: str,
    method: str,
    data: bytes | None,
    content_type: str | None,
    token: str,
) -> Any | None:
    headers = {
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {token}",
        "X-GitHub-Api-Version": "2026-03-10",
        "User-Agent": "github.com/plxty/aptenodytes",
    }
    if content_type:
        headers["Content-Type"] = content_type

    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req) as resp:
        body = resp.read()
        if not body:
            return None
        return json.loads(body)


def github_upload(tag: str, name: str, path: Path, token: str) -> Any | None:
    tag = urllib.parse.quote(tag, safe="")
    url = f"https://api.github.com/repos/plxty/aptenodytes/releases/tags/{tag}"
    resp = github_request(url, "GET", None, None, token)
    if resp is None:
        return None

    # https://uploads.github.com/repos/OWNER/REPO/releases/ID/assets{?name,label}
    url = resp["upload_url"].split("{", 1)[0]
    url = f"{url}?{urllib.parse.urlencode({'name': name})}"
    with open(path, "rb") as f:
        data = f.read()
    return github_request(
        url,
        "POST",
        data,
        mimetypes.guess_type(name)[0] or "application/octet-stream",
        token,
    )


def call(commands: list[str], cwd: Path) -> None:
    print(f">>> Running {' '.join(commands)} in {cwd}...")
    check_call(commands, cwd=cwd)


@dataclass
class Vendor:
    name: str
    version: str
    repo: str
    tag: str | None = None

    def flight(self: Self, cwd: Path) -> list[Path]:
        raise

    def __post_init__(self: Self) -> None:
        if self.tag is None:
            self.tag = f"v{self.version}"


@dataclass
class GoVendor(Vendor):
    xform: str | None = None

    @override
    def flight(self: Self, cwd: Path) -> list[Path]:
        # treat some special workdir:
        artifact = f"{self.name}-{self.version}-vendor.tar.xz"
        if self.xform is None:
            self.xform = f"{self.name}-{self.version}"

        call(["go", "mod", "vendor"], cwd)
        call(
            [
                "tar",
                "-caf",
                artifact,
                "--owner=root",
                "--group=root",
                f"--xform=s/{cwd.name}/{self.xform}/",
                "-C",
                str(cwd.parent),
                f"{cwd.name}/vendor",
            ],
            cwd,
        )
        return [cwd / artifact]

    def __post_init__(self: Self) -> None:
        super().__post_init__()


@dataclass
class CargoVendor(Vendor):
    @override
    def flight(self: Self, cwd: Path) -> list[Path]:
        artifact = f"{self.name}-{self.version}-crates.tar.xz"
        call(
            [
                "pycargoebuild",
                "-o",
                "/dev/null",
                "-f",
                "-c",
                "--crate-tarball-path",
                artifact,
            ],
            cwd,
        )
        return [cwd / artifact]


def store_vendors(vendor: Vendor, cwd: Path) -> list[Path]:
    assert vendor.tag is not None

    # init if not ready:
    if not os.path.exists(cwd):
        call(["git", "clone", "--recursive", vendor.repo, cwd.name], cwd.parent)

    # check the git out:
    call(["git", "reset", "--hard"], cwd)
    call(["git", "clean", "-fdx"], cwd)
    call(["git", "fetch", "-fPp"], cwd)
    call(["git", "checkout", vendor.tag], cwd)

    # do vendors:
    return vendor.flight(cwd)


def main() -> None:
    # steal content from file if it is:
    token = os.environ.get("GITHUB_TOKEN")
    if token is None and os.path.exists(".github_token"):
        with open(".github_token", "r") as reader:
            token = reader.read().strip()

    # doing work:
    cpv, git_dir, *_ = sys.argv[1:]
    cat, pkgname, version, _ = catpkgsplit(cpv)
    vendor: Vendor | None = None
    match f"{cat}/{pkgname}":
        # special packages, TODO: from [aptenodytes] ebuild?
        case "app-office/lark-cli":
            vendor = GoVendor(
                pkgname,
                version,
                "https://github.com/larksuite/cli.git",
                xform=f"cli-{version}",
            )

        # default packages, deduce from ebuild:
        case _:
            pv = cpv.split("/", maxsplit=1)[-1]
            with open(f"{cat}/{pkgname}/{pv}.ebuild", "r") as reader:
                lines = reader.readlines()

            repo: str | None = None
            for line in lines:
                prefix_github = "https://github.com/"
                if prefix_github in line:
                    owner, repo_name, *_ = line.split(prefix_github)[-1].split("/")
                    repo = f"{prefix_github}{owner}/{repo_name}.git"
                    break

            if repo is not None:
                for line in lines:
                    if "cargo" in line:
                        vendor = CargoVendor(pkgname, version, repo)
                    else:
                        continue
                    break

    if vendor is None:
        raise

    # TODO: cleanup previous?
    print(f">>> Vendoring {cpv}...")
    for path in store_vendors(vendor, Path(git_dir).absolute()):
        print(f">>> Uploading {path!s}...")
        resp = github_upload("dist", path.name, path, token)
        if resp is None:
            print("!!! Failed to upload the artifact")
        else:
            print(f">>> Successfully upload to {resp['browser_download_url']}")


if __name__ == "__main__":
    main()
