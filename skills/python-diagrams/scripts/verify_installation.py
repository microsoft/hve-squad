# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
"""Verify the python-diagrams toolchain and render profile readiness.

Delegates to ``diagram.py preflight`` so standalone CLI checks and automated
harnesses share identical diagnostic codes and exit statuses:

* ``0`` — all requested checks passed
* ``10`` — skill config invalid or missing
* ``11`` — Python interpreter version mismatch
* ``12`` — pinned Python package missing or version mismatch
* ``13`` — Graphviz ``dot`` missing or version mismatch
* ``14`` — required font family missing
* ``15`` — host OS/architecture does not match the selected render profile
* ``16`` — icon lock or prepared local icon cache missing/unverified
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from diagram import DiagramCliError, run_preflight  # noqa: E402


def build_parser() -> argparse.ArgumentParser:
    """Build command-line arguments for ``verify_installation.py``."""
    parser = argparse.ArgumentParser(
        prog="verify_installation.py",
        description="Verify python-diagrams dependencies, Graphviz, fonts, and profile readiness.",
    )
    parser.add_argument(
        "--profile",
        default=None,
        help="Render profile ID (e.g. azure-diagrams-ci-v1 or azure-diagrams-windows-v1) or JSON path.",
    )
    parser.add_argument(
        "--icon-cache",
        default=None,
        help="Optional path to the prepared V25 icon cache directory.",
    )
    parser.add_argument(
        "--require-icons",
        action="store_true",
        help="Also verify that the V25 icon lock and local cache are populated and hash-verified.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON diagnostics.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """Run installation preflight checks and return a deterministic exit code."""
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        result = run_preflight(
            profile_arg=args.profile,
            icon_cache_dir=Path(args.icon_cache) if args.icon_cache else None,
            require_icons=bool(args.require_icons),
        )
        if args.json:
            print(json.dumps(result, indent=2, sort_keys=True))
        else:
            print(
                f"OK: profile '{result['profile_id']}' ready "
                f"(Python {result['python_version']}, dot {result['graphviz']['version']})."
            )
        return 0
    except DiagramCliError as exc:
        payload = {
            "status": exc.status,
            "exit_code": exc.exit_code,
            "message": exc.message,
            "details": exc.details,
        }
        if args.json:
            print(json.dumps(payload, indent=2, sort_keys=True))
        else:
            print(f"FAIL [{exc.status}] (exit {exc.exit_code}): {exc.message}", file=sys.stderr)
        return exc.exit_code


if __name__ == "__main__":
    sys.exit(main())
