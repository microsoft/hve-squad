# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
"""Thin compatibility adapter for the App Service internal web app LLD template.

Committed Azure diagrams in ``python-diagrams`` are authored declaratively in
``app-service/views/azure-webapp-lld.diagram.json`` and validated or rendered
through ``scripts/diagram.py``. This module intentionally contains zero inline
topology definitions so ``.diagram.json`` remains the single authoritative source.
"""

from __future__ import annotations

import sys
from pathlib import Path

_SKILL_ROOT = Path(__file__).resolve().parent.parent
_SCRIPTS_DIR = _SKILL_ROOT / "scripts"
_DEFAULT_INDEX = Path(__file__).resolve().parent / "app-service" / "diagram-index.json"

if str(_SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(_SCRIPTS_DIR))

from diagram import main as diagram_main  # noqa: E402


def main(argv: list[str] | None = None) -> int:
    """Delegate execution to ``diagram.py`` for the App Service reference fixture."""
    forwarded = list(argv) if argv is not None else sys.argv[1:]
    if not forwarded:
        forwarded = [
            "check",
            "--index",
            str(_DEFAULT_INDEX),
            "--structural-only",
            "--allow-missing-outputs",
        ]
    return diagram_main(forwarded)


if __name__ == "__main__":
    sys.exit(main())
