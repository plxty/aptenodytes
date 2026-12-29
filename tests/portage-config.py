"""Compare the opt-in native repositories with the installed ebuild templates."""

import configparser
import sys
from pathlib import Path


def ini(text):
    parser = configparser.ConfigParser(interpolation=None)
    parser.optionxform = str
    parser.read_string(text)
    return {section: dict(parser[section]) for section in parser}


def main(root, templates, binhost):
    files = {
        "repos.conf/gentoo.conf": "gentoo.conf",
        "repos.conf/aptenodytes.conf": "aptenodytes.conf",
        "binrepos.conf/gentoo.conf": "gentoobinhost.conf",
    }
    assert {str(p.relative_to(root)) for p in root.rglob("*") if p.is_file()} == set(
        files
    )
    for path, template in files.items():
        original = (templates / template).read_text()
        expected = original.replace("${EPREFIX}", "").replace(
            "${GENTOO_BINHOST}", binhost
        )
        assert ini((root / path).read_text()) == ini(expected), path
    print("PASS: native Portage repository and binhost settings match Gentoo")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
