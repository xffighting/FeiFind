#!/usr/bin/env python3
"""Archive a local FeiFind commit without reading the index or working files."""

import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
from xml.parsers.expat import ExpatError
from zipfile import ZIP_STORED, ZipFile, ZipInfo


PLIST = "Resources/Info.plist"
REQUIRED = {PLIST, "Package.swift", "ThirdParty/OilFind/LICENSE"}
ALLOWED = REQUIRED | {
    ".gitignore", ".github/workflows/ci.yml",
    "README.md", "README.en.md", "ROADMAP.md", "CHANGELOG.md",
    "docs/RELEASING.md", "docs/images/icon.png", "docs/images/search.png",
    "docs/superpowers/specs/2026-12-15-file-picker-design.md",
    "docs/superpowers/plans/2026-12-15-file-picker.md",
    "scripts/picker-host.swift",
    "scripts/icon.swift", "scripts/package.sh", "scripts/test.sh",
    "scripts/check-app.sh", "scripts/check-release.sh", "scripts/source-archive.py",
}
SWIFT = re.compile(
    r"(?:Sources/(?:FeiFind|FinderCore|LauncherUI|Probe)|Tests/(?:FinderCoreTests|LauncherUITests))"
    r"/[A-Za-z_][A-Za-z0-9_+-]*\.swift"
)
PRIVATE_KEY = re.compile(
    rb"-----BEGIN (?:[A-Z0-9-]+ )*PRIVATE KEY(?: BLOCK)?-----|PuTTY-User-Key-File-[0-9]+:"
)


def git(*args):
    # Neither local replacement refs nor on-demand fetches belong in a release.
    return subprocess.check_output(
        ["git", "--no-replace-objects", *args],
        env={**os.environ, "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""},
    )


def snapshot(ref):
    commit = git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip().decode()
    tree = git("ls-tree", "-rz", "--full-tree", commit)
    files = {}
    seen = set()
    for entry in tree.split(b"\0")[:-1]:
        metadata, path = entry.decode().split("\t", 1)
        mode, kind, oid = metadata.split()
        if kind != "blob" or mode not in ("100644", "100755"):
            raise ValueError(f"not a regular file: {path!r}")
        if path not in ALLOWED and not SWIFT.fullmatch(path):
            raise ValueError(f"unexpected file: {path!r}")
        # A default macOS volume treats names differing only in case as identical.
        if path.casefold() in seen:
            raise ValueError(f"ambiguous path: {path!r}")
        seen.add(path.casefold())
        data = git("cat-file", "blob", oid)
        if PRIVATE_KEY.search(data):
            raise ValueError(f"private key in {path!r}")
        files[path] = (int(mode, 8), data)
    missing = REQUIRED - files.keys()
    if missing:
        raise ValueError("missing: " + ", ".join(sorted(missing)))
    return files


def archive(ref, output):
    files = snapshot(ref)
    try:
        version = plistlib.loads(files[PLIST][1])["CFBundleShortVersionString"]
    except (plistlib.InvalidFileException, ExpatError, ValueError, KeyError, TypeError) as exc:
        raise ValueError(f"invalid version in {PLIST}") from exc
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError(f"invalid version in {PLIST}")

    output.mkdir(parents=True)
    path = output / f"FeiFind-{version}-source.zip"
    with ZipFile(path, "x") as bundle:
        for name, (mode, data) in sorted(files.items()):
            entry = ZipInfo(f"{path.stem}/{name}", (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3  # Unix
            entry.external_attr = mode << 16
            bundle.writestr(entry, data, compress_type=ZIP_STORED)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    with path.with_suffix(".zip.sha256").open("x", encoding="ascii", newline="\n") as checksum:
        checksum.write(f"{digest}  {path.name}\n")
    print(f"{digest}  {path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("commit", help="HEAD, commit hash or tag")
    parser.add_argument("output", type=Path, help="new output directory")
    args = parser.parse_args()
    try:
        archive(args.commit, args.output)
    except subprocess.CalledProcessError:
        parser.exit(1, "Cannot read the requested commit from local Git objects.\n")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
