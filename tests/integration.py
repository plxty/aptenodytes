"""Compare an evil profile package with gen-network.py without activation."""

import os
import shlex
import subprocess
from collections import defaultdict
from pathlib import Path

from artifact import UNIT_DIR, VENDOR_DIR, Artifact, baseline, ini, parser
from networkd import check_networkd

# The remaining targets each own one file and a native service drop-in.
CONFIGS = {
    "sysctl": ("etc/sysctl.d/00-router.conf", "systemd-sysctl.service"),
    "dnsmasq": ("etc/dnsmasq.conf", "dnsmasq.service"),
    "nftables": ("etc/nftables.rules.d/00-route.rules", "nftables-load.service"),
}
TARGETS = {
    "evil": "*",
    "evil-pppd": "pppoe",
    "evil-networkd": "networkd",
    **{f"evil-{name}": name for name in CONFIGS},
}


def check_pppd(artifact, repo, reference, standalone):
    peer_name = "etc/ppp/peers/ppp-wan"
    service = "pppd@ppp-wan.service"
    unit_name = UNIT_DIR + service
    enablement = UNIT_DIR + "multi-user.target.wants/" + service
    assert artifact.links[enablement] == "../" + service
    assert service in artifact.manifest["services"]
    if standalone:
        assert set(artifact.files) == {peer_name, unit_name}
        assert set(artifact.links) == {enablement}
        assert set(artifact.manifest["services"]) == {service}

    peer = artifact.physical(artifact.files[peer_name])
    assert peer.read_bytes() == reference
    assert "file /etc/ppp/keys/ppp-wan\n" in peer.read_text()
    unit_text = artifact.text(unit_name)
    unit = ini(unit_text)
    old_unit = ini(
        (repo / "net-dialup/ppp/files/pppd@.service")
        .read_text()
        .replace("%i", "ppp-wan")
    )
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


def check_config(artifact, target, reference, standalone):
    file, service = CONFIGS[target]
    actual = artifact.text(file)
    expected = reference.decode()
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
    if standalone:
        assert set(artifact.files) == {file, dropin}
        assert set(artifact.links) == (set() if target == "sysctl" else {link})
        assert set(artifact.manifest["services"]) == {service}
    print(f"PASS: {file} matches gen-network.py; native {service} and trigger")


def main():
    cli = parser(__doc__)
    cli.add_argument("--package", choices=TARGETS, default="evil")
    cli.add_argument(
        "--allow-extra", action="store_true", help="Allow other components in the tree."
    )
    args = cli.parse_args()
    artifact = Artifact(args)
    target = TARGETS[args.package]
    combined = target == "*"
    standalone = not (combined or args.allow_extra)
    if combined:
        targets = subprocess.check_output(
            ["/usr/bin/python3", args.repo / "scripts/gen-network.py", "--list"],
            text=True,
        ).splitlines()
        assert targets == sorted(set(TARGETS.values()) - {"*"}), targets
    reference = baseline(args.repo, target)
    if combined or target == "pppoe":
        check_pppd(artifact, args.repo, reference.pop("ppp-wan"), standalone)
    for name, (file, _) in CONFIGS.items():
        if combined or target == name:
            check_config(artifact, name, reference.pop(Path(file).name), standalone)
    if combined or target == "networkd":
        check_networkd(artifact, reference)
    else:
        assert not reference, reference.keys()


if __name__ == "__main__":
    main()
