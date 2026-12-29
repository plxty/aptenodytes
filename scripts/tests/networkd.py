"""Inspect generated networkd artifacts without activation or live networking."""

import argparse
import json
import os
import shlex
import subprocess
import tempfile
from pathlib import Path

from integration import ini

NETWORK_DIR = "usr/lib/systemd/network/"
UNIT_DIR = "etc/systemd/system/"
VENDOR_DIR = "/usr/lib/systemd/system/"
NETWORK_FILES = {
    "00-br-lan.netdev",
    "30-eth0.link",
    "31-eth1.link",
    "32-eth2.link",
    "33-eth3.link",
    "50-lo.network",
    "51-br-lan.network",
    "52-eth0.network",
    "53-eth1.network",
    "54-eth2.network",
    "55-ppp-wan.network",
}
VENDOR_UNITS = {
    "systemd-networkd.service",
    "systemd-networkd.socket",
    "systemd-networkd-wait-online.service",
    "systemd-networkd-wait-online@.service",
    "systemd-networkd-resolve-hook.socket",
    "systemd-networkd-varlink-metrics.socket",
    "systemd-networkd-varlink.socket",
    "systemd-networkd-persistent-storage.service",
}
DROPIN_UNITS = {
    "systemd-networkd.service",
    "systemd-networkd-wait-online.service",
    "systemd-networkd-wait-online@.service",
    "systemd-networkd.socket",
    "systemd-networkd-varlink-metrics.socket",
}


def check_routes(configs):
    """Keep independent assertions for the router's local routes and IPv6 PD."""
    lo = configs["50-lo.network"]
    assert lo["Route"] == [
        {"Type": ["local"], "Destination": ["198.18.0.0/15"]},
        {
            "Type": ["local"],
            "Destination": ["0.0.0.0/0"],
            "Table": ["100"],
        },
    ], lo
    assert lo["RoutingPolicyRule"] == [
        {
            "FirewallMark": ["0xfeedc1a5"],
            "Priority": ["100"],
            "Table": ["100"],
        }
    ], lo

    wan = configs["55-ppp-wan.network"]
    assert wan["Match"] == [{"Name": ["ppp-wan"]}], wan
    assert "Link" not in wan, wan
    assert wan["Network"] == [
        {
            "DHCP": ["ipv6"],
            "LinkLocalAddressing": ["ipv6"],
            "DefaultRouteOnDevice": ["true"],
            "KeepConfiguration": ["static"],
        }
    ], wan
    assert wan["DHCPv6"] == [
        {
            "PrefixDelegationHint": ["::/64"],
            "UseDNS": ["false"],
            "UseHostname": ["false"],
            "WithoutRA": ["solicit"],
        }
    ], wan
    assert "DHCPPrefixDelegation" not in wan and "IPv6SendRA" not in wan, wan

    lan = configs["51-br-lan.network"]
    network = lan["Network"][0]
    assert network["Address"] == ["10.172.42.1/24"], lan
    assert network["DHCPPrefixDelegation"] == ["true"], lan
    assert network["LinkLocalAddressing"] == ["ipv6"], lan
    assert network["IPv6AcceptRA"] == ["false"], lan
    assert network["IPv6SendRA"] == ["true"], lan
    assert lan["DHCPPrefixDelegation"] == [{"Token": ["::1"]}], lan
    assert lan["IPv6SendRA"] == [{"Managed": ["true"], "OtherInformation": ["true"]}], (
        lan
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--artifact", required=True)
    parser.add_argument(
        "--repo", type=Path, default=Path(__file__).resolve().parents[2]
    )
    parser.add_argument("--store-root", default="/nix/store")
    args = parser.parse_args()

    def physical(path):
        # Resolve logical store paths, including symlinks within relocated,
        # user-owned stores, without accessing or activating live networking.
        path = str(path)
        for _ in range(40):
            if path.startswith("/nix/store/"):
                path = args.store_root.rstrip("/") + path[len("/nix/store") :]
            resolved = os.path.realpath(path)
            if resolved == path:
                return Path(path)
            path = resolved
        raise AssertionError(f"symlink loop: {path}")

    artifact = physical(args.artifact)
    manifest_path = artifact / "manifest.json"
    assert manifest_path.is_file() and not manifest_path.is_symlink()
    manifest = json.loads(manifest_path.read_text())
    assert manifest["schema"] == 1 and manifest["kind"] == "system"
    files, links = manifest["files"], manifest["links"]
    assert isinstance(files, dict) and isinstance(links, dict)
    expected = dict(files)
    for name, target in links.items():
        assert name not in expected or expected[name] == target, name
        expected[name] = target
    for name, target in expected.items():
        destination = artifact / name
        assert destination.is_symlink(), name
        assert os.readlink(destination) == target, (name, target)
    leaves = {
        str(path.relative_to(artifact))
        for path in artifact.rglob("*")
        if path.is_symlink() or path.is_file()
    }
    assert leaves == set(expected) | {"manifest.json"}, leaves ^ (
        set(expected) | {"manifest.json"}
    )
    assert not any(
        name == "etc/systemd/network" or name.startswith("etc/systemd/network/")
        for name in expected
    ), "networkd configuration must not be duplicated in /etc"
    assert not any(
        name == "etc/ppp/keys"
        or name.startswith("etc/ppp/keys/")
        or name in {"etc/ppp/chap-secrets", "etc/ppp/pap-secrets"}
        for name in expected
    ), "credentials must remain external"
    assert not os.path.lexists(artifact / "etc/ppp/keys")

    def text(name):
        return physical(files[name]).read_text()

    network_names = {NETWORK_DIR + name for name in NETWORK_FILES}
    assert {name for name in expected if name.startswith(NETWORK_DIR)} == network_names
    assert network_names <= files.keys(), (
        "networkd configuration must be manifest files"
    )
    configs = {name: ini(text(NETWORK_DIR + name)) for name in NETWORK_FILES}
    with tempfile.TemporaryDirectory() as temp:
        subprocess.run(
            [
                "/usr/bin/bash",
                "-c",
                'set -ea; source "$1"; exec /usr/bin/python3 "$2" networkd "$3"',
                "baseline",
                str(args.repo / "profiles/iglu/evil/make.defaults"),
                str(args.repo / "scripts/gen-network.py"),
                temp,
            ],
            check=True,
        )
        baseline = Path(temp)
        assert {path.name for path in baseline.iterdir()} == NETWORK_FILES
        for name in sorted(NETWORK_FILES):
            # ini retains lists of section blocks and directive values: both
            # local Route blocks (and any duplicate directives) survive.
            old = ini((baseline / name).read_text())
            assert configs[name] == old, (name, configs[name], old)
    check_routes(configs)
    print(
        "PASS: all 11 networkd files match gen-network.py (4 link, 1 netdev, 6 network)"
    )
    print("PASS: loopback local routes/fwmark rule and WAN/LAN DHCPv6 prefix behavior")

    vendor_units = manifest["vendorUnits"]
    assert isinstance(vendor_units, list)
    assert all(isinstance(name, str) and "/" not in name for name in vendor_units)
    assert len(vendor_units) == len(set(vendor_units)), vendor_units
    assert VENDOR_UNITS <= set(vendor_units), vendor_units
    for name in VENDOR_UNITS:
        assert UNIT_DIR + name not in expected, f"vendor unit replaced: {name}"
        assert "usr/lib/systemd/system/" + name not in expected, name

    native_links = {
        "dbus-org.freedesktop.network1.service": "systemd-networkd.service",
        "multi-user.target.wants/systemd-networkd.service": "systemd-networkd.service",
        "network-online.target.wants/systemd-networkd-wait-online.service": (
            "systemd-networkd-wait-online.service"
        ),
        "sockets.target.wants/systemd-networkd.socket": "systemd-networkd.socket",
        "sockets.target.wants/systemd-networkd-varlink-metrics.socket": (
            "systemd-networkd-varlink-metrics.socket"
        ),
    }
    for name, unit_name in native_links.items():
        assert links[UNIT_DIR + name] == VENDOR_DIR + unit_name, name
    for name, target in links.items():
        if Path(name).name in VENDOR_UNITS or Path(target).name in VENDOR_UNITS:
            assert target == VENDOR_DIR + Path(target).name, (name, target)
            assert Path(target).name in vendor_units, (name, target)

    dropins = {}
    for name in sorted(DROPIN_UNITS):
        dropin_name = UNIT_DIR + name + ".d/overrides.conf"
        dropin_text = text(dropin_name)
        assert "/run/current-system" not in dropin_text, name
        assert "LD_PRELOAD" not in dropin_text and "NIX_REDIRECTS" not in dropin_text, (
            name
        )
        dropins[name] = ini(dropin_text)
    networkd = dropins["systemd-networkd.service"]
    assert all(
        "ExecStart" not in block for blocks in networkd.values() for block in blocks
    ), "networkd must inherit the native vendor ExecStart"
    for name in (
        "systemd-networkd-wait-online.service",
        "systemd-networkd-wait-online@.service",
    ):
        service = dropins[name]["Service"]
        assert len(service) == 1, name
        commands = service[0]["ExecStart"]
        assert len(commands) == 2 and commands[0] == "", (name, commands)
        command = shlex.split(commands[1])
        assert command[0] == "/usr/lib/systemd/systemd-networkd-wait-online", command
        assert "/nix/store/" not in commands[1], command
        if "@" in name:
            assert command[1:3] == ["-i", "%i"], command
    print("PASS: native vendor units, alias/enable links, and service/socket drop-ins")

    global_config = "etc/systemd/networkd.conf"
    assert global_config in files
    # Upstream collects source paths in attribute-name order, then appends the
    # global configuration to the non-reloadable (.link/.netdev) sources.
    restart_sources = [
        files[NETWORK_DIR + name]
        for name in sorted(NETWORK_FILES)
        if not name.endswith(".network")
    ] + [files[global_config]]
    reload_sources = [
        files[NETWORK_DIR + name]
        for name in sorted(NETWORK_FILES)
        if name.endswith(".network")
    ]
    service = manifest["services"]["systemd-networkd.service"]
    assert service["restartTriggers"] == restart_sources, service
    assert service["reloadTriggers"] == reload_sources, service
    assert service["enable"] and service["notSocketActivated"], service
    assert not service["stopIfChanged"], service
    assert len(networkd["Unit"]) == 1, networkd
    for field, sources in (
        ("X-Restart-Triggers", restart_sources),
        ("X-Reload-Triggers", reload_sources),
    ):
        trigger_files = networkd["Unit"][0][field]
        assert len(trigger_files) == 1, (field, trigger_files)
        assert physical(trigger_files[0]).read_text() == " ".join(sources), field
    print(
        "PASS: restart/reload trigger sources, complete manifest layout, no credentials"
    )


if __name__ == "__main__":
    main()
