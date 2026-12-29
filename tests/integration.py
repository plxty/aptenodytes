"""Verify the evil configuration against the original Gentoo network files."""

import os
import shlex
import subprocess
from collections import defaultdict
from pathlib import Path

from artifact import FIXTURES, UNIT_DIR, VENDOR_DIR, Artifact, ini, parser
from networkd import check_networkd

# Router configuration files and their native service drop-ins.
CONFIGS = {
    "sysctl": ("etc/sysctl.d/00-router.conf", "systemd-sysctl.service"),
    "dnsmasq": ("etc/dnsmasq.conf", "dnsmasq.service"),
    "nftables": ("etc/nftables.rules.d/00-route.rules", "nftables-load.service"),
}


def check_pppd(artifact, standalone):
    peer_name = "etc/ppp/peers/ppp-wan"
    service = "pppd@ppp-wan.service"
    unit_name = UNIT_DIR + service
    enablement = UNIT_DIR + "multi-user.target.wants/" + service
    assert artifact.links[enablement] == "../" + service
    assert service in artifact.manifest["services"]
    preset = "etc/systemd/system-preset/01-pppd.preset"
    assert artifact.text(preset) == f"enable {service}\n"
    if standalone:
        assert set(artifact.files) == {peer_name, unit_name, preset}
        assert set(artifact.links) == {enablement}
        assert set(artifact.manifest["services"]) == {service}

    peer = artifact.physical(artifact.files[peer_name])
    assert peer.read_bytes() == (FIXTURES / "ppp-wan").read_bytes()
    assert "file /etc/ppp/keys/ppp-wan\n" in peer.read_text()
    unit_text = artifact.text(unit_name)
    unit = ini(unit_text)
    old_unit = ini((FIXTURES / "pppd@.service").read_text().replace("%i", "ppp-wan"))
    trigger = unit["Unit"][0].pop("X-Restart-Triggers")[0]
    assert artifact.physical(trigger).read_text() == artifact.files[peer_name]
    helper = unit["Service"][0].pop("ExecStartPre")[0]
    old_unit["Service"][0].pop("ExecStartPre")
    assert unit == old_unit, (unit, old_unit)
    helper_path = artifact.physical(helper)
    helper_text = helper_path.read_text()
    assert helper_text.startswith("#!/usr/bin/bash\n")
    assert "exec /usr/bin/ip link set up dev eth3" in helper_text
    assert os.access(helper_path, os.X_OK)
    subprocess.run(["/usr/bin/bash", "-n", helper_path], check=True)
    assert "LD_PRELOAD" not in unit_text and "NIX_REDIRECTS" not in unit_text
    assert "/run/current-system" not in unit_text
    print("PASS: PPP peer, ridgeni unit, native helper, trigger and enablement")


def dnsmasq_settings(text):
    # The upstream format sorts keys. Repeated values (notably strict-order
    # servers) must retain their original ordering; flags have no '='.
    settings = defaultdict(list)
    for line in text.splitlines():
        key, sep, value = line.partition("=")
        settings[key].append(value if sep else None)
    return settings


def check_config(artifact, target, standalone):
    file, service = CONFIGS[target]
    actual = artifact.text(file)
    expected = (FIXTURES / Path(file).name).read_text()
    if target == "dnsmasq":
        assert dnsmasq_settings(actual) == dnsmasq_settings(expected), actual
    elif target == "nftables":
        # Ignore blank lines only; rule order, continuations and counters matter.
        assert list(filter(None, actual.splitlines())) == list(
            filter(None, expected.splitlines())
        ), actual
    else:
        assert actual == expected, actual

    dropin = UNIT_DIR + service + ".d/overrides.conf"
    assert service in artifact.manifest["vendorUnits"]
    assert UNIT_DIR + service not in artifact.names
    unit = ini(artifact.text(dropin))
    triggers = artifact.manifest["services"][service]["restartTriggers"]
    assert triggers == [artifact.files[file]]
    (trigger,) = unit["Unit"][0]["X-Restart-Triggers"]
    assert artifact.physical(trigger).read_text() == artifact.files[file]
    commands = unit["Service"][0].get("ExecStart", [])
    if target == "nftables":
        reset, command = commands
        assert reset == ""
        helper, action, include = shlex.split(command)
        assert (helper, action) == ("/usr/libexec/nftables/nftables.sh", "load")
        assert artifact.physical(include).read_text() == (
            'include "/etc/nftables.rules.d/*.rules"\n'
        )
        assert "nftables-store.service" not in artifact.manifest["services"]
    else:
        assert not commands, commands
    link = UNIT_DIR + "multi-user.target.wants/" + service
    if target == "sysctl":
        assert link not in artifact.names  # Native static unit.
    else:
        assert artifact.links[link] == VENDOR_DIR + service
    expected_files = {file, dropin}
    if target == "dnsmasq":
        preset = "etc/systemd/system-preset/02-dnsmasq.preset"
        assert artifact.text(preset) == "enable dnsmasq.service\n"
        assert artifact.text("etc/resolv.conf").splitlines()[1:] == [
            "nameserver 127.0.0.1",
            "options edns0 trust-ad",
            "search xas.is",
        ]
        expected_files.update({preset, "etc/resolv.conf"})
    elif target == "nftables":
        preset = "etc/systemd/system-preset/03-nftables.preset"
        assert artifact.text(preset) == (
            "disable nftables-store.service\nenable nftables-load.service\n"
        )
        expected_files.add(preset)
    if standalone:
        assert set(artifact.files) == expected_files
        assert set(artifact.links) == (set() if target == "sysctl" else {link})
        assert set(artifact.manifest["services"]) == {service}
    print(f"PASS: {file} matches Gentoo; native {service} and trigger")


def main():
    cli = parser(__doc__)
    cli.add_argument(
        "--target", choices=["*", "pppd", "networkd", *CONFIGS], default="*"
    )
    args = cli.parse_args()
    artifact = Artifact(args)
    standalone = args.target != "*"
    if args.target in ("*", "pppd"):
        check_pppd(artifact, standalone)
    for name in CONFIGS:
        if args.target in ("*", name):
            check_config(artifact, name, standalone)
    if args.target in ("*", "networkd"):
        check_networkd(artifact)


if __name__ == "__main__":
    main()
