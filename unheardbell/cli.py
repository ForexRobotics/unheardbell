# SPDX-License-Identifier: AGPL-3.0-or-later
"""Console entry points: each one runs a bundled bash script with bash.

The scripts are run through bash because wheel installs don't keep their
executable bit. UNHEARDBELL_PIP_BIN tells the installers where these entry
points live, so they link /usr/local/sbin/* to them instead of copying files;
``pip install -U unheardbell`` then updates the commands in place.
"""

import os
import shutil
import sys
from pathlib import Path

_PKG = Path(__file__).resolve().parent


def _run(relative: str) -> None:
    script = _PKG / relative
    if not script.is_file():
        sys.exit(f"unheardbell: bundled script missing: {script}")
    bash = shutil.which("bash") or "/bin/bash"
    env = dict(os.environ)
    env["UNHEARDBELL_PIP_BIN"] = str(Path(os.path.realpath(sys.argv[0])).parent)
    os.execve(bash, [bash, str(script), *sys.argv[1:]], env)


def main() -> None:
    """unheardbell: run, status, list, restore, verify, ssh-gate …"""
    _run("host/unheardbell")


def install_host() -> None:
    """unheardbell-install-host: set up (or upgrade) a host."""
    _run("host/install-host.sh")


def setup_server() -> None:
    """unheardbell-setup-server: set up (or upgrade) the receiver."""
    _run("server/setup-backup-server.sh")


def add_host() -> None:
    """unheardbell-add-host: register a host on the receiver."""
    _run("server/add-host.sh")


def prune() -> None:
    """unheardbell-prune: forget/prune/check every host repository (receiver)."""
    _run("server/unheardbell-prune.sh")
