"""Verify the evil configuration against the original Gentoo network files."""

import os
import shlex
import subprocess
from collections import defaultdict
from pathlib import Path

from artifact import FIXTURES, UNIT_DIR, Artifact, ini, parser
from networkd import check_networkd

# Router configuration files and their native service drop-ins.
CONFIGS = {
    "sysctl": ("etc/sysctl.d/90-router.conf", "systemd-sysctl.service"),
    "dnsmasq": ("etc/dnsmasq.conf", "dnsmasq.service"),
    "nftables": ("etc/nftables.rules.d/00-route.rules", "nftables-load.service"),
}


def check_pppd(artifact, standalone):
    peer_name = "etc/ppp/peers/ppp-wan"
    service = "pppd@ppp-wan.service"
    unit_name = UNIT_DIR + service
    assert service in artifact.enabled
    assert service in artifact.manifest["services"]
    if standalone:
        assert set(artifact.files) == {peer_name, unit_name}
        assert artifact.enabled == {service}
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


def check_mihomo(artifact, standalone):
    service = "mihomo.service"
    dropin = UNIT_DIR + service + ".d/overrides.conf"
    assert service in artifact.manifest["vendorUnits"]
    assert UNIT_DIR + service not in artifact.names
    assert service in artifact.enabled
    unit = ini(artifact.text(dropin))
    assert unit["Install"] == [{"WantedBy": ["multi-user.target"]}]
    assert not any(unit.get("Service", [])), "inherit Gentoo's service settings"

    file = "etc/mihomo/config.yaml"
    (trigger,) = unit["Unit"][0]["X-Reload-Triggers"]
    assert artifact.physical(trigger).read_text() == artifact.files[file]
    triggers = artifact.manifest["services"][service]["reloadTriggers"]
    assert triggers == [artifact.files[file]]
    policy = artifact.text(file)
    assert "tproxy-port: 7892\n" in policy and "listen: :1053\n" in policy
    assert "fake-ip-range: 198.18.0.0/15\n" in policy
    assert "DOMAIN-SUFFIX,xas.is,real-ip" in policy
    assert "path: ./proxy-default.yaml" in policy
    assert "password:" not in policy
    data = {
        "etc/mihomo/GeoIP.dat": "/usr/share/geoip/loyalsoldier.dat",
        "etc/mihomo/GeoSite.dat": "/usr/share/geosite/loyalsoldier.dat",
    }
    assert data.items() <= artifact.files.items()
    assert {p for p in artifact.names if p.startswith("etc/mihomo/")} == {file, *data}
    if standalone:
        assert set(artifact.files) == {file, *data, dropin}
        assert artifact.enabled == {service}
        assert set(artifact.manifest["services"]) == {service}
    print("PASS: native Mihomo drop-in, public policy, geodata and external provider")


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
    assert (service in artifact.enabled) == (target != "sysctl")
    expected_files = {file, dropin}
    if target == "dnsmasq":
        assert "systemd-resolved.service" in artifact.disabled
        assert artifact.text("etc/resolv.conf").splitlines()[1:] == [
            "nameserver 127.0.0.1",
            "options edns0 trust-ad",
            "search xas.is",
        ]
        expected_files.add("etc/resolv.conf")
    elif target == "nftables":
        assert "nftables-store.service" in artifact.disabled
        assert unit["Install"] == [{"WantedBy": ["basic.target"]}]
    if standalone:
        assert set(artifact.files) == expected_files
        assert artifact.enabled == (set() if target == "sysctl" else {service})
        assert set(artifact.manifest["services"]) == {service}
    print(f"PASS: {file} matches Gentoo; native {service} and trigger")


def check_boot(artifact, standalone):
    cmdline = "etc/kernel/cmdline"
    config = "etc/kernel/config.d/0000-localmod.config"
    loader = "efi/loader/loader.conf"
    assert artifact.text(cmdline) == (
        "root=PARTUUID=@ROOT_PARTUUID@ rootflags=subvol=@gentoo rw\n"
    )
    baseline = (FIXTURES / "0000-localmod.config").read_text().splitlines()
    assert artifact.text(config).splitlines() == sorted(
        line for line in baseline if line.startswith("CONFIG_")
    )
    assert artifact.text(loader) == (FIXTURES / "loader.conf").read_text()
    assert artifact.manifest["boot"]["systemdBoot"] == {
        "efiSysMountPoint": "/efi",
        "canTouchEfiVariables": False,
    }
    if standalone:
        assert artifact.names == {cmdline, config, loader}
        assert not artifact.enabled and not artifact.disabled
    print("PASS: Gentoo kernel command line, localmod fragment and UKI loader")


def check_sudo(artifact, standalone):
    fragment = "etc/sudoers.d/wheel"
    assert "etc/sudoers" not in artifact.names
    assert artifact.text(fragment) == "%wheel ALL=(ALL:ALL) ALL\n"
    assert artifact.manifest["modes"][fragment] == "0440"
    if standalone:
        assert artifact.names == {fragment}
        assert not artifact.enabled
    print("PASS: only the Gentoo wheel rule, mode 0440")


def check_sshd(artifact, standalone):
    assert "sshd.service" in artifact.enabled
    assert "sshd.service" in artifact.manifest["vendorUnits"]
    assert not any(
        path.startswith(("etc/ssh/", UNIT_DIR + "sshd")) for path in artifact.names
    )
    if standalone:
        assert not artifact.names and artifact.enabled == {"sshd.service"}
    print("PASS: OpenSSH uses the unmodified Gentoo sshd.service")


def main():
    cli = parser(__doc__)
    cli.add_argument(
        "--target",
        choices=["*", "boot", "pppd", "mihomo", "networkd", "sshd", "sudo", *CONFIGS],
        default="*",
    )
    args = cli.parse_args()
    artifact = Artifact(args)
    standalone = args.target != "*"
    if args.target in ("*", "boot"):
        check_boot(artifact, standalone)
    if args.target in ("*", "sshd"):
        check_sshd(artifact, standalone)
    if args.target in ("*", "sudo"):
        check_sudo(artifact, standalone)
    if args.target in ("*", "pppd"):
        check_pppd(artifact, standalone)
    if args.target in ("*", "mihomo"):
        check_mihomo(artifact, standalone)
    for name in CONFIGS:
        if args.target in ("*", name):
            check_config(artifact, name, standalone)
    if args.target in ("*", "networkd"):
        check_networkd(artifact)


if __name__ == "__main__":
    main()
