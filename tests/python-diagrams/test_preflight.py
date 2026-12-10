# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
"""Preflight, dependency lock, icon preparation, and profile guard tests for python-diagrams."""

from __future__ import annotations

import hashlib
import json
import re
import sys
import tempfile
import unittest
from unittest import mock
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SKILL_ROOT = REPO_ROOT / "squad-src" / ".github" / "skills" / "python-diagrams"
SCRIPTS_DIR = SKILL_ROOT / "scripts"
APP_SERVICE_INDEX = SKILL_ROOT / "templates" / "app-service" / "diagram-index.json"

if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from diagram import (  # noqa: E402
    DiagramCliError,
    EXIT_FONT,
    EXIT_GRAPHVIZ,
    EXIT_ICONS,
    EXIT_OK,
    EXIT_PROFILE,
    EXIT_PYTHON_DEPS,
    EXIT_PYTHON_VERSION,
    _check_font_available,
    load_skill_configs,
    main as diagram_main,
    prepare_icon_cache,
    resolve_profile,
    run_preflight,
    verify_profile_identity,
)
import verify_installation  # noqa: E402


class TestAzureDiagramPreflight(unittest.TestCase):
    """Tests for preflight diagnostics, lock integrity, and profile write guards."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.configs = load_skill_configs()

    def test_skill_configs_and_hashed_requirements_contract(self) -> None:
        """Verify all config files and --require-hashes requirements.txt format."""
        self.assertEqual(self.configs["schema"]["properties"]["schema_version"]["const"], "1.0.0")
        self.assertEqual(self.configs["rules"]["rule_pack_id"], "azure-waf-caf-v1")
        self.assertEqual(self.configs["icons"]["lock_id"], "azure-icons-v25")
        self.assertEqual(
            self.configs["icons"]["archive"]["sha256"],
            "f293d99252b3638557dd08ccbff9f2529083473d39b373fb2af29a7200351339",
        )
        self.assertEqual(self.configs["icons"]["archive"]["size_bytes"], 1045239)
        self.assertEqual(self.configs["ci_profile"]["svg_to_png"]["converter"], "rsvg-convert")
        self.assertIn("librsvg2-bin", self.configs["ci_profile"]["fonts"]["apt_packages"])
        self.assertEqual(self.configs["windows_profile"]["svg_to_png"]["converter"], "msedge-headless")

        req_text = (SKILL_ROOT / "requirements.txt").read_text(encoding="utf-8")
        pinned_pkgs = re.findall(r"^([A-Za-z0-9_-]+)==([0-9.]+)", req_text, re.MULTILINE)
        self.assertGreaterEqual(len(pinned_pkgs), 12)
        for pkg_name, pkg_ver in self.configs["ci_profile"]["python_packages"].items():
            self.assertIn((pkg_name, pkg_ver), pinned_pkgs)
        self.assertGreaterEqual(len(re.findall(r"--hash=sha256:[0-9a-f]{64}", req_text)), 12)

        # Consumer CI workflow contract: pins PR base SHA, configurable verifier path, canonical runner, no --no-exec
        ci_text = (SKILL_ROOT / "templates" / "ci" / "azure-diagram-check.yml").read_text(encoding="utf-8")
        self.assertIn("github.event.pull_request.base.sha", ci_text)
        self.assertIn("AZURE_DIAGRAM_VERIFIER_PATH", ci_text)
        self.assertIn("docs/architecture/tools/azure-diagrams", ci_text)
        self.assertIn("'docs/architecture/**'", ci_text)
        self.assertIn("'docs/architecture/**/*.md'", ci_text)
        self.assertIn("'docs/architecture/tools/azure-diagrams/**'", ci_text)
        self.assertIn("'.github/workflows/azure-diagram-check.yml'", ci_text)
        self.assertIn("--base-ref", ci_text)
        self.assertIn("azure-diagrams-canonical", ci_text)
        self.assertNotIn("--no-exec", ci_text)
        self.assertNotIn("--allow-missing-outputs", ci_text)

        structural_section, canonical_section = ci_text.split("canonical-replay:", 1)
        self.assertIn("--structural-only", structural_section)
        self.assertIn('--base-ref "${BASE_SHA}"', structural_section)
        self.assertIn("--profile azure-diagrams-ci-v1", structural_section)
        self.assertIn("AZURE_DIAGRAM_WHEELHOUSE", structural_section)
        self.assertIn("--no-index --find-links", structural_section)
        self.assertIn("exit 12", structural_section)
        self.assertNotIn("else\n            python -m pip install", structural_section)
        self.assertNotIn("--structural-only", canonical_section)
        self.assertIn("AZURE_DIAGRAM_WHEELHOUSE", canonical_section)
        self.assertIn("--no-index --find-links", canonical_section)
        self.assertIn("exit 12", canonical_section)
        self.assertIn("preflight", canonical_section)
        self.assertIn("--require-icons", canonical_section)
        self.assertIn('--icon-cache "${AZURE_DIAGRAM_ICON_CACHE}"', canonical_section)
        self.assertIn('--base-ref "${BASE_SHA}"', canonical_section)

        # Repository workflow uses --allow-missing-outputs only for source-only reference fixtures
        # and fails closed on a pre-staged offline wheelhouse without online pip fallback
        repo_wf = (REPO_ROOT / ".github" / "workflows" / "azure-diagram-contract.yml").read_text(encoding="utf-8")
        self.assertIn("--allow-missing-outputs", repo_wf)
        self.assertIn("AZURE_DIAGRAM_WHEELHOUSE", repo_wf)
        self.assertIn("--no-index --find-links", repo_wf)
        self.assertIn("exit 12", repo_wf)
        self.assertNotIn("else\n            python -m pip install", repo_wf)
        self.assertNotIn("Run offline contract and preflight unit tests", repo_wf)

    def test_preflight_diagnostic_codes_and_exit_statuses(self) -> None:
        """Verify deterministic status codes, distro checks, and backend smoke without fallback (11-16)."""
        with self.subTest(case="python_version_mismatch"):
            with mock.patch("diagram.platform.python_version", return_value="3.11.9"):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_PYTHON_VERSION)
                self.assertEqual(ctx.exception.status, "PYTHON_VERSION_MISMATCH")

        with self.subTest(case="python_dependency_mismatch"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram.importlib.metadata.version", return_value="0.0.1"),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_PYTHON_DEPS)
                self.assertEqual(ctx.exception.status, "PYTHON_DEPENDENCY_MISMATCH")

        with self.subTest(case="profile_mismatch"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="windows"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_PROFILE)
                self.assertEqual(ctx.exception.status, "RENDER_PROFILE_MISMATCH")

        with self.subTest(case="linux_distro_mismatch_rejected"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "22.04"},
                ),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_PROFILE)
                self.assertEqual(ctx.exception.status, "RENDER_PROFILE_MISMATCH")
                self.assertEqual(ctx.exception.details["host_distro"], "ubuntu-22.04")
                self.assertEqual(ctx.exception.details["expected_distro"], "ubuntu-24.04")

        with self.subTest(case="windows_distro_mismatch_rejected"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="windows"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch("diagram.platform.release", return_value="10"),
                mock.patch("diagram.platform.version", return_value="10.0.19045"),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-windows-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_PROFILE)
                self.assertEqual(ctx.exception.status, "RENDER_PROFILE_MISMATCH")
                self.assertEqual(ctx.exception.details["host_distro"], "windows-10")
                self.assertEqual(ctx.exception.details["expected_distro"], "windows-11")

        with self.subTest(case="graphviz_missing"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=(None, None)),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_GRAPHVIZ)
                self.assertEqual(ctx.exception.status, "GRAPHVIZ_DOT_MISSING")

        with self.subTest(case="graphviz_version_mismatch"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=("/usr/bin/dot", "2.40.1")),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_GRAPHVIZ)
                self.assertEqual(ctx.exception.status, "GRAPHVIZ_VERSION_MISMATCH")

        with self.subTest(case="graphviz_backend_smoke_fails_closed_without_fallback"):
            backend_calls: list[str] = []

            def _failing_cairo_smoke(cmd: list[str], **_kwargs: object) -> mock.Mock:
                fmt_arg = next((a for a in cmd if a.startswith("-T")), "")
                backend_calls.append(fmt_arg)
                return mock.Mock(returncode=1, stdout="", stderr="Format: 'svg:cairo' not recognized")

            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=("/usr/bin/dot", "2.43.0")),
                mock.patch("diagram.subprocess.run", side_effect=_failing_cairo_smoke),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_GRAPHVIZ)
                self.assertEqual(ctx.exception.status, "GRAPHVIZ_BACKEND_UNAVAILABLE")
                self.assertEqual(backend_calls, ["-Tsvg:cairo"])

        with self.subTest(case="svg_to_png_converter_missing_and_failed"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=("/usr/bin/dot", "2.43.0")),
                mock.patch(
                    "diagram._probe_graphviz_backends",
                    return_value={"svg_renderer": "svg:cairo", "png_renderer": "png:cairo:gd"},
                ),
                mock.patch("diagram.shutil.which", return_value=None),
            ):
                with self.assertRaises(DiagramCliError) as conv_ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(conv_ctx.exception.exit_code, EXIT_GRAPHVIZ)
                self.assertEqual(conv_ctx.exception.status, "SVG_TO_PNG_CONVERTER_MISSING")

            orig_is_file = Path.is_file

            def _no_edge_is_file(p: Path) -> bool:
                if p.name.lower() == "msedge.exe":
                    return False
                return orig_is_file(p)

            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="windows"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch("diagram._detect_host_distro", return_value="windows-11"),
                mock.patch("diagram._probe_dot_version", return_value=("C:/Graphviz/bin/dot.exe", "16.1.3")),
                mock.patch(
                    "diagram._probe_graphviz_backends",
                    return_value={"svg_renderer": "svg", "png_renderer": "png"},
                ),
                mock.patch.object(Path, "is_file", autospec=True, side_effect=_no_edge_is_file),
            ):
                with self.assertRaises(DiagramCliError) as win_conv_ctx:
                    run_preflight(profile_arg="azure-diagrams-windows-v1")
                self.assertEqual(win_conv_ctx.exception.exit_code, EXIT_GRAPHVIZ)
                self.assertEqual(win_conv_ctx.exception.status, "SVG_TO_PNG_CONVERTER_MISSING")

            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=("/usr/bin/dot", "2.43.0")),
                mock.patch(
                    "diagram._probe_graphviz_backends",
                    return_value={"svg_renderer": "svg:cairo", "png_renderer": "png:cairo:gd"},
                ),
                mock.patch("diagram.shutil.which", return_value="/usr/bin/rsvg-convert"),
                mock.patch(
                    "diagram.subprocess.run",
                    return_value=mock.Mock(returncode=1, stdout="", stderr="rsvg failure"),
                ),
            ):
                with self.assertRaises(DiagramCliError) as fail_conv_ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(fail_conv_ctx.exception.exit_code, EXIT_GRAPHVIZ)
                self.assertEqual(fail_conv_ctx.exception.status, "SVG_TO_PNG_CONVERTER_FAILED")

        with self.subTest(case="font_missing"):
            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=("/usr/bin/dot", "2.43.0")),
                mock.patch(
                    "diagram._probe_graphviz_backends",
                    return_value={"svg_renderer": "svg:cairo", "png_renderer": "png:cairo:gd"},
                ),
                mock.patch(
                    "diagram._probe_svg_to_png_converter",
                    return_value={
                        "converter": "rsvg-convert",
                        "path": "/usr/bin/rsvg-convert",
                        "version": "2.58.0",
                        "width": 64,
                        "height": 64,
                    },
                ),
                mock.patch("diagram._check_font_available", return_value=False),
            ):
                with self.assertRaises(DiagramCliError) as ctx:
                    run_preflight(profile_arg="azure-diagrams-ci-v1")
                self.assertEqual(ctx.exception.exit_code, EXIT_FONT)
                self.assertEqual(ctx.exception.status, "FONT_MISSING")

        with self.subTest(case="verify_installation_cli_json"):
            smoke_formats: list[str] = []

            def _passing_smoke_subprocess(cmd: list[str], **_kwargs: object) -> mock.Mock:
                if "--version" in cmd:
                    return mock.Mock(returncode=0, stdout="rsvg-convert version 2.58.0\n", stderr="")
                fmt_arg = next((a for a in cmd if a.startswith("-T")), "")
                smoke_formats.append(fmt_arg)
                out_idx = cmd.index("-o") + 1
                Path(cmd[out_idx]).write_bytes(b"<svg/>" if "svg" in fmt_arg else b"\x89PNG\r\n\x1a\n")
                return mock.Mock(returncode=0, stdout="", stderr="")

            with (
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram._probe_dot_version", return_value=("/usr/bin/dot", "2.43.0")),
                mock.patch("diagram.shutil.which", return_value="/usr/bin/rsvg-convert"),
                mock.patch("diagram.subprocess.run", side_effect=_passing_smoke_subprocess),
                mock.patch("diagram._check_font_available", return_value=True),
            ):
                rc = verify_installation.main(["--profile", "azure-diagrams-ci-v1", "--json"])
                self.assertEqual(rc, EXIT_OK)
                self.assertEqual(smoke_formats, ["-Tsvg:cairo", "-Tpng:cairo:gd"])

        with self.subTest(case="windows_font_family_verification"):
            with (
                mock.patch("diagram._normalize_host_os", return_value="windows"),
                mock.patch("diagram.shutil.which", return_value=None),
            ):
                self.assertFalse(_check_font_available("NonExistentAzureDiagramFontFamily999"))

    def test_icons_prepare_offline_and_archive_validation(self) -> None:
        """Verify offline enforcement, ZIP traversal rejection, and member hash verification."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            cache_dir = tmp_dir / "cache"

            with self.subTest(case="reject_network_url"):
                with self.assertRaises(DiagramCliError) as ctx:
                    prepare_icon_cache(
                        "https://arch-center.azureedge.net/icons/Azure_Public_Service_Icons_V25.zip",
                        cache_dir,
                        self.configs["icons"],
                    )
                self.assertEqual(ctx.exception.exit_code, EXIT_ICONS)
                self.assertEqual(ctx.exception.status, "ICON_NETWORK_FETCH_FORBIDDEN")

            svg_payload = (
                b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18">'
                b'<rect id="r1" width="18" height="18"/></svg>'
            )
            svg_sha = hashlib.sha256(svg_payload).hexdigest()
            member_path = "Azure_Public_Service_Icons/Icons/app services/10035-icon-service-App-Services.svg"

            zip_path = tmp_dir / "synthetic-icons.zip"
            with zipfile.ZipFile(zip_path, "w") as zf:
                zf.writestr(member_path, svg_payload)
            zip_bytes = zip_path.read_bytes()
            zip_sha = hashlib.sha256(zip_bytes).hexdigest()

            unverified_lock = {
                "lock_id": "azure-icons-v25",
                "archive": {"size_bytes": len(zip_bytes), "sha256": zip_sha},
                "icons": {
                    "azure.compute.app_service": {
                        "official_member_path": member_path,
                        "sha256": "UNVERIFIED_OFFLINE_REQUIRES_V25_ARCHIVE",
                    }
                },
            }
            with self.subTest(case="unverified_member_lock_fails_closed"):
                with self.assertRaises(DiagramCliError) as ctx:
                    prepare_icon_cache(str(zip_path), cache_dir, unverified_lock)
                self.assertEqual(ctx.exception.exit_code, EXIT_ICONS)
                self.assertEqual(ctx.exception.status, "ICON_LOCK_UNVERIFIED")
                self.assertEqual(
                    ctx.exception.details["computed_sha256"]["azure.compute.app_service"],
                    svg_sha,
                )

            verified_lock = json.loads(json.dumps(unverified_lock))
            verified_lock["icons"]["azure.compute.app_service"]["sha256"] = svg_sha
            with self.subTest(case="verified_member_lock_succeeds"):
                res = prepare_icon_cache(str(zip_path), cache_dir, verified_lock)
                self.assertEqual(res["status"], "OK")
                self.assertTrue((cache_dir / "azure.compute.app_service.svg").is_file())

    def test_noncanonical_profile_refuses_committed_root_write(self) -> None:
        """Verify Windows preview and custom/tampered profiles enforce canonical byte-identity and scratch guards."""
        rc = diagram_main(
            [
                "render",
                "--index",
                str(APP_SERVICE_INDEX),
                "--profile",
                "azure-diagrams-windows-v1",
                "--json",
            ]
        )
        self.assertEqual(rc, EXIT_PROFILE)

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # 1. Custom JSON impersonating bundled canonical profile_id with modified bytes -> rejected
            tampered_ci = json.loads(json.dumps(self.configs["ci_profile"]))
            tampered_ci["os"] = "windows"
            tampered_ci_path = tmp_dir / "tampered-ci-profile.json"
            tampered_ci_path.write_text(json.dumps(tampered_ci), encoding="utf-8")
            with self.assertRaises(DiagramCliError) as tam_ctx:
                resolve_profile(str(tampered_ci_path), self.configs)
            self.assertEqual(tam_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(tam_ctx.exception.status, "RENDER_PROFILE_MISMATCH")

            # 2. External copy of canonical profile with same JSON values but different whitespace/formatting -> rejected
            reformatted_ci_path = tmp_dir / "reformatted-ci-profile.json"
            reformatted_ci_text = json.dumps(
                {
                    k: v
                    for k, v in self.configs["ci_profile"].items()
                    if not str(k).startswith("_profile_")
                },
                indent=4,
                sort_keys=True,
            )
            reformatted_ci_path.write_text(reformatted_ci_text + "\n\n", encoding="utf-8")
            with self.assertRaises(DiagramCliError) as ref_ctx:
                resolve_profile(str(reformatted_ci_path), self.configs)
            self.assertEqual(ref_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(ref_ctx.exception.status, "RENDER_PROFILE_MISMATCH")
            with self.assertRaises(DiagramCliError) as ref_raw_ctx:
                verify_profile_identity(
                    dict(self.configs["ci_profile"], _profile_raw_sha256="0" * 64),
                    self.configs,
                    require_canonical=True,
                )
            self.assertEqual(ref_raw_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(ref_raw_ctx.exception.status, "RENDER_PROFILE_MISMATCH")

            # 3. External copy of canonical profile with exact same bytes at a mutated path -> rejected
            bundled_ci_file = SKILL_ROOT / "config" / "azure-diagrams-ci-v1.json"
            bundled_ci_raw_bytes = bundled_ci_file.read_bytes()
            bundled_ci_raw_sha = hashlib.sha256(bundled_ci_raw_bytes).hexdigest().lower()
            copied_ci_path = tmp_dir / "azure-diagrams-ci-v1.json"
            copied_ci_path.write_bytes(bundled_ci_raw_bytes)
            with self.assertRaises(DiagramCliError) as copy_ctx:
                resolve_profile(str(copied_ci_path), self.configs)
            self.assertEqual(copy_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(copy_ctx.exception.status, "RENDER_PROFILE_MISMATCH")
            rc_copied_check = diagram_main(
                [
                    "check",
                    "--index",
                    str(APP_SERVICE_INDEX),
                    "--profile",
                    str(copied_ci_path),
                    "--structural-only",
                    "--allow-missing-outputs",
                    "--json",
                ]
            )
            self.assertEqual(rc_copied_check, EXIT_PROFILE)

            # 3b. Copy differing only by line-ending normalization (CRLF <-> LF, identical JSON & LF-normalized text) -> rejected
            newline_only_ci_bytes = (
                bundled_ci_raw_bytes.replace(b"\r\n", b"\n")
                if b"\r\n" in bundled_ci_raw_bytes
                else bundled_ci_raw_bytes.replace(b"\n", b"\r\n")
            )
            self.assertNotEqual(newline_only_ci_bytes, bundled_ci_raw_bytes)
            self.assertEqual(
                newline_only_ci_bytes.replace(b"\r\n", b"\n"),
                bundled_ci_raw_bytes.replace(b"\r\n", b"\n"),
            )
            self.assertEqual(
                json.loads(newline_only_ci_bytes.decode("utf-8")),
                json.loads(bundled_ci_raw_bytes.decode("utf-8")),
            )
            newline_only_ci_path = tmp_dir / "newline-only-azure-diagrams-ci-v1.json"
            newline_only_ci_path.write_bytes(newline_only_ci_bytes)
            newline_only_raw_sha = hashlib.sha256(newline_only_ci_path.read_bytes()).hexdigest().lower()
            self.assertNotEqual(newline_only_raw_sha, bundled_ci_raw_sha)
            with self.assertRaises(DiagramCliError) as nl_path_ctx:
                resolve_profile(str(newline_only_ci_path), self.configs)
            self.assertEqual(nl_path_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(nl_path_ctx.exception.status, "RENDER_PROFILE_MISMATCH")
            with mock.patch("diagram._raw_file_sha256", return_value=newline_only_raw_sha):
                with self.assertRaises(DiagramCliError) as nl_raw_ctx:
                    resolve_profile(str(bundled_ci_file), self.configs)
            self.assertEqual(nl_raw_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(nl_raw_ctx.exception.status, "RENDER_PROFILE_MISMATCH")
            self.assertEqual(nl_raw_ctx.exception.details["expected_raw_sha256"], bundled_ci_raw_sha)
            self.assertEqual(nl_raw_ctx.exception.details["actual_raw_sha256"], newline_only_raw_sha)

            # Trusted bundled file path still resolves cleanly
            resolved_bundled_ci = resolve_profile(str(bundled_ci_file), self.configs)
            self.assertEqual(resolved_bundled_ci["profile_id"], "azure-diagrams-ci-v1")
            self.assertEqual(resolved_bundled_ci["_profile_raw_sha256"], bundled_ci_raw_sha)

            # 4. Custom JSON with custom profile_id claiming canonical=True -> rejected
            forged_canon = json.loads(json.dumps(self.configs["windows_profile"]))
            forged_canon["profile_id"] = "custom-forged-canonical-v1"
            forged_canon["canonical"] = True
            forged_canon_path = tmp_dir / "forged-canonical.json"
            forged_canon_path.write_text(json.dumps(forged_canon), encoding="utf-8")
            with self.assertRaises(DiagramCliError) as fc_ctx:
                resolve_profile(str(forged_canon_path), self.configs)
            self.assertEqual(fc_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(fc_ctx.exception.status, "RENDER_PROFILE_MISMATCH")

            # 3. Legitimate custom noncanonical profile allowed only with --scratch
            custom_preview = json.loads(json.dumps(self.configs["windows_profile"]))
            custom_preview["profile_id"] = "custom-local-preview-v1"
            custom_preview["canonical"] = False
            custom_preview["allow_committed_root_write"] = False
            custom_preview_path = tmp_dir / "custom-preview.json"
            custom_preview_path.write_text(json.dumps(custom_preview), encoding="utf-8")
            resolved_custom = resolve_profile(str(custom_preview_path), self.configs)
            self.assertEqual(resolved_custom["profile_id"], "custom-local-preview-v1")
            with self.assertRaises(DiagramCliError) as req_canon_ctx:
                verify_profile_identity(resolved_custom, self.configs, require_canonical=True)
            self.assertEqual(req_canon_ctx.exception.exit_code, EXIT_PROFILE)
            self.assertEqual(req_canon_ctx.exception.status, "RENDER_PROFILE_MISMATCH")
            rc_custom_no_scratch = diagram_main(
                [
                    "render",
                    "--index",
                    str(APP_SERVICE_INDEX),
                    "--profile",
                    str(custom_preview_path),
                    "--json",
                ]
            )
            self.assertEqual(rc_custom_no_scratch, EXIT_PROFILE)


if __name__ == "__main__":
    unittest.main()
