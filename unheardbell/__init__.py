# SPDX-License-Identifier: AGPL-3.0-or-later
"""Unheard Bell: per-product backups and one-command restores on an append-only restic store.

The tool itself is bash (``unheardbell/host/unheardbell`` and the scripts under
``server/``). This package ships those scripts and gives them console entry points,
so it can be installed and upgraded with pip.
"""

try:
    from importlib.metadata import version as _version

    __version__ = _version("unheardbell")
except Exception:  # pragma: no cover - running from a source tree
    __version__ = "0+unknown"
