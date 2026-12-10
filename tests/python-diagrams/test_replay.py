# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
"""Scratch render, drift detection (T08), and canonical V25 replay tests for python-diagrams."""

from __future__ import annotations

import hashlib
from io import BytesIO
import json
import shutil
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
SKILL_ROOT = REPO_ROOT / "squad-src" / ".github" / "skills" / "python-diagrams"
SCRIPTS_DIR = SKILL_ROOT / "scripts"
APP_SERVICE_DIR = SKILL_ROOT / "templates" / "app-service"
SHARED_ALZ_DIR = REPO_ROOT / "tests" / "fixtures" / "azure-diagrams" / "shared-alz"

if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from diagram import (  # noqa: E402
    DiagramCliError,
    EXIT_GRAPHVIZ,
    EXIT_MISSING_OUTPUT,
    EXIT_OK,
    EXIT_PATH_ESCAPE,
    EXIT_PNG_INTEGRITY,
    EXIT_PROFILE,
    EXIT_REPLAY_DRIFT,
    EXIT_SEMANTIC,
    EXIT_SVG_PORTABILITY,
    _resolve_scratch_view_targets,
    check_diagram_target,
    is_generic_icon_id,
    load_skill_configs,
    render_diagram_view,
    run_preflight,
    validate_diagram_index,
)


def _build_synthetic_png(width: int = 64, height: int = 64) -> bytes:
    buf = BytesIO()
    img = Image.new("RGBA", (width, height), (3, 105, 161, 255))
    img.save(buf, format="PNG")
    return buf.getvalue()


class TestAzureDiagramReplay(unittest.TestCase):
    """Tests for scratch replay verification (T08) and canonical V25 environment replay."""

    def test_t08_synthetic_scratch_render_and_check_drift_detection(self) -> None:
        """T08: Verify check detects missing outputs, tampered SVG/PNG, and 1-byte replay drift."""
        configs = load_skill_configs()
        svg_icon_bytes = (
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18">'
            b'<defs><linearGradient id="g1"><stop offset="0%" stop-color="#0078d4"/></linearGradient></defs>'
            b'<rect id="r1" width="18" height="18" fill="url(#g1)"/></svg>'
        )
        icon_sha = hashlib.sha256(svg_icon_bytes).hexdigest()

        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            workload_copy = tmp_root / "app-service"
            shutil.copytree(APP_SERVICE_DIR, workload_copy)
            cache_dir = tmp_root / "icon-cache"
            cache_dir.mkdir(parents=True, exist_ok=True)

            synthetic_configs = json.loads(json.dumps(configs))
            for icon_id, entry in synthetic_configs["icons"]["icons"].items():
                entry["sha256"] = icon_sha
                (cache_dir / f"{icon_id}.svg").write_bytes(svg_icon_bytes)

            index_path = workload_copy / "diagram-index.json"

            # 1. Missing committed outputs -> EXIT_MISSING_OUTPUT (30)
            with self.subTest(case="missing_committed_outputs"):
                with mock.patch("diagram.load_skill_configs", return_value=synthetic_configs):
                    with self.assertRaises(DiagramCliError) as ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            profile_arg="azure-diagrams-ci-v1",
                            icon_cache_dir=cache_dir,
                            structural_only=False,
                        )
                    self.assertEqual(ctx.exception.exit_code, EXIT_MISSING_OUTPUT)
                    self.assertEqual(ctx.exception.status, "COMMITTED_OUTPUT_MISSING")

            # Fake dot + converter execution that verifies separate SVG/PNG DOT inputs and XML-prolog normalized SVGs
            raw_png = _build_synthetic_png(64, 64)
            dot_invocations: list[tuple[str, str]] = []
            dot_dpi_flags: list[str] = []
            prolog_verified_icons: list[str] = []

            def _fake_dot_run(cmd: list[str], **_kwargs: object) -> mock.Mock:
                if "-V" in cmd:
                    return mock.Mock(returncode=0, stdout="", stderr="dot - graphviz version 2.43.0 (0)")
                if "--version" in cmd:
                    return mock.Mock(returncode=0, stdout="rsvg-convert version 2.58.0\n", stderr="")
                if "--format=png" in cmd and "--output" in cmd:
                    out_png_idx = cmd.index("--output") + 1
                    svg_in_path = Path(cmd[-1])
                    if svg_in_path.is_file():
                        svg_in_text = svg_in_path.read_text(encoding="utf-8")
                        if svg_in_text.startswith('<?xml version="1.0" encoding="UTF-8"?>\n<svg'):
                            prolog_verified_icons.append(svg_in_path.name)
                    Path(cmd[out_png_idx]).write_bytes(raw_png)
                    return mock.Mock(returncode=0, stdout="", stderr="")
                if any(str(a).startswith("--screenshot=") for a in cmd):
                    shot_arg = next(str(a) for a in cmd if str(a).startswith("--screenshot="))
                    Path(shot_arg.split("=", 1)[1]).write_bytes(raw_png)
                    return mock.Mock(returncode=0, stdout="", stderr="")
                out_idx = cmd.index("-o") + 1
                out_file = Path(cmd[out_idx])
                dot_path = next((Path(a) for a in cmd if str(a).endswith(".dot")), Path(cmd[-1]))
                dot_content = dot_path.read_text(encoding="utf-8") if dot_path.is_file() else ""
                fmt_flag = next((arg for arg in cmd if arg.startswith("-T")), "")
                dpi_flag = next((arg for arg in cmd if arg.startswith("-Gdpi=")), "")
                if dpi_flag:
                    dot_dpi_flags.append(dpi_flag)
                is_svg = fmt_flag.startswith("-Tsvg")
                if dot_path.name != "smoke.dot":
                    dot_invocations.append((fmt_flag, dot_content))
                if is_svg:
                    node_slots: list[str] = []
                    for idx_line, line in enumerate(dot_content.splitlines()):
                        if "[id=\"node_" in line:
                            node_id = line.strip().split()[0].strip('"')
                            if node_id == "__diagram_legend__":
                                continue
                            if '<IMG SRC="' in line:
                                img_part = line.split('<IMG SRC="', 1)[1].split('"', 1)[0]
                                node_slots.append(
                                    f'<g id="node_{node_id}" class="node"><title>{node_id}</title>'
                                    f'<image href="{img_part}" x="{20 + idx_line * 15}" y="-60" width="32px" height="32px"/></g>'
                                )
                            else:
                                node_slots.append(
                                    f'<g id="node_{node_id}" class="node"><title>{node_id}</title><polygon points="0,0 10,0 10,10"/></g>'
                                )
                    raw_svg = (
                        '<svg xmlns="http://www.w3.org/2000/svg" width="300pt" height="150pt" viewBox="0 0 300 150">'
                        f'<g id="graph0"><rect id="box1" width="100" height="50"/>{"".join(node_slots)}</g></svg>'
                    )
                    out_file.write_text(raw_svg, encoding="utf-8")
                else:
                    out_file.write_bytes(raw_png)
                return mock.Mock(returncode=0, stdout="", stderr="")

            with (
                mock.patch("diagram.load_skill_configs", return_value=synthetic_configs),
                mock.patch("diagram.platform.python_version", return_value="3.12.10"),
                mock.patch("diagram._normalize_host_os", return_value="linux"),
                mock.patch("diagram._normalize_host_arch", return_value="x86_64"),
                mock.patch(
                    "diagram._read_os_release",
                    return_value={"ID": "ubuntu", "VERSION_ID": "24.04"},
                ),
                mock.patch("diagram.shutil.which", return_value="/usr/bin/dot"),
                mock.patch("diagram._check_font_available", return_value=True),
                mock.patch("diagram.subprocess.run", side_effect=_fake_dot_run),
            ):
                idx_summary = validate_diagram_index(index_path, configs=synthetic_configs)
                for view in idx_summary["views"]:
                    render_diagram_view(
                        view,
                        profile=synthetic_configs["ci_profile"],
                        configs=synthetic_configs,
                        icon_cache_dir=cache_dir,
                        target_svg=Path(view["target_svg"]),
                        target_png=Path(view["target_png"]),
                        target_receipt=Path(view["target_receipt"]),
                    )

                # Verify SVG and PNG Graphviz invocations used exact configured renderers and separate .svg / .png icon DOTs
                self.assertGreaterEqual(len(dot_invocations), 4)
                self.assertGreater(len(prolog_verified_icons), 0)
                self.assertEqual(dot_invocations[0][0], "-Tsvg:cairo")
                self.assertEqual(dot_invocations[1][0], "-Tpng:cairo:gd")
                svg_dot_0 = dot_invocations[0][1]
                png_dot_0 = dot_invocations[1][1]
                self.assertNotEqual(svg_dot_0, png_dot_0)
                self.assertIn('.svg"', svg_dot_0)
                self.assertNotIn('.png"', svg_dot_0)
                self.assertIn('.png"', png_dot_0)
                self.assertNotIn('.svg"', png_dot_0)
                self.assertTrue(all(flag == "-Gdpi=96" for flag in dot_dpi_flags))
                self.assertNotIn("\\\\n", svg_dot_0)
                self.assertNotIn("Microsoft.Sql/servers/databases", svg_dot_0)
                # Ensure original external cache bytes were preserved without XML prolog mutation
                self.assertEqual(
                    (cache_dir / "azure.compute.app_service.svg").read_bytes(),
                    svg_icon_bytes,
                )
                lld_receipt_file = Path(idx_summary["views"][0]["target_receipt"])
                self.assertTrue(lld_receipt_file.is_file())
                lld_receipt_doc = json.loads(lld_receipt_file.read_text(encoding="utf-8"))
                self.assertEqual(lld_receipt_doc["distro"], "ubuntu-24.04")
                self.assertEqual(lld_receipt_doc["graphviz_version_prefix"], "2.43.")
                self.assertEqual(lld_receipt_doc["layout_engine"], "dot")
                self.assertEqual(lld_receipt_doc["svg_renderer"], "svg:cairo")
                self.assertEqual(lld_receipt_doc["png_renderer"], "png:cairo:gd")

                # 1b. Render fails closed without fallback when configured backend or converter fails during render_diagram_view
                with self.subTest(case="render_configured_backend_or_converter_fails_closed"):
                    attempted_render_flags: list[str] = []

                    def _fail_png_cairo_gd(cmd: list[str], **kwargs: object) -> mock.Mock:
                        dot_p = next((Path(a) for a in cmd if str(a).endswith(".dot")), None)
                        fmt_arg = next((a for a in cmd if a.startswith("-T")), "")
                        if dot_p and dot_p.name != "smoke.dot":
                            attempted_render_flags.append(fmt_arg)
                            if fmt_arg == "-Tpng:cairo:gd":
                                return mock.Mock(returncode=1, stdout="", stderr="cairo:gd plugin missing")
                        return _fake_dot_run(cmd, **kwargs)

                    with (
                        mock.patch("diagram.subprocess.run", side_effect=_fail_png_cairo_gd),
                        tempfile.TemporaryDirectory() as fail_scratch,
                    ):
                        scratch_p = Path(fail_scratch)
                        with self.assertRaises(DiagramCliError) as rf_ctx:
                            render_diagram_view(
                                idx_summary["views"][0],
                                profile=synthetic_configs["ci_profile"],
                                configs=synthetic_configs,
                                icon_cache_dir=cache_dir,
                                target_svg=scratch_p / "azure-webapp-lld.svg",
                                target_png=scratch_p / "azure-webapp-lld.png",
                                target_receipt=scratch_p / "azure-webapp-lld.render.json",
                                scratch_dir=scratch_p,
                            )
                        self.assertEqual(rf_ctx.exception.exit_code, EXIT_GRAPHVIZ)
                        self.assertEqual(rf_ctx.exception.status, "GRAPHVIZ_RENDER_FAILED")
                        self.assertEqual(attempted_render_flags, ["-Tsvg:cairo", "-Tpng:cairo:gd"])
                        self.assertNotIn("-Tpng", attempted_render_flags)
                        self.assertNotIn("-Tsvg", attempted_render_flags)

                    def _fail_converter_exec(cmd: list[str], **kwargs: object) -> mock.Mock:
                        if "--format=png" in cmd:
                            return mock.Mock(returncode=1, stdout="", stderr="rsvg conversion error")
                        return _fake_dot_run(cmd, **kwargs)

                    with (
                        mock.patch("diagram.subprocess.run", side_effect=_fail_converter_exec),
                        tempfile.TemporaryDirectory() as conv_fail_scratch,
                    ):
                        scratch_c = Path(conv_fail_scratch)
                        with self.assertRaises(DiagramCliError) as cf_ctx:
                            render_diagram_view(
                                idx_summary["views"][0],
                                profile=synthetic_configs["ci_profile"],
                                configs=synthetic_configs,
                                icon_cache_dir=cache_dir,
                                target_svg=scratch_c / "azure-webapp-lld.svg",
                                target_png=scratch_c / "azure-webapp-lld.png",
                                target_receipt=scratch_c / "azure-webapp-lld.render.json",
                                scratch_dir=scratch_c,
                            )
                        self.assertEqual(cf_ctx.exception.exit_code, EXIT_GRAPHVIZ)
                        self.assertEqual(cf_ctx.exception.status, "SVG_TO_PNG_CONVERTER_FAILED")

                # 1c. Non-canonical Windows preview profile rejected for check/replay and foreign non-canonical rejected
                with self.subTest(case="noncanonical_profile_rejected_for_replay_and_receipt_check"):
                    with self.assertRaises(DiagramCliError) as nc_ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            profile_arg="azure-diagrams-windows-v1",
                            icon_cache_dir=cache_dir,
                            structural_only=False,
                        )
                    self.assertEqual(nc_ctx.exception.exit_code, EXIT_PROFILE)
                    self.assertEqual(nc_ctx.exception.status, "RENDER_PROFILE_MISMATCH")

                    with self.assertRaises(DiagramCliError) as ncs_ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            profile_arg="azure-diagrams-windows-v1",
                            structural_only=True,
                            allow_missing_outputs=False,
                        )
                    self.assertEqual(ncs_ctx.exception.exit_code, EXIT_PROFILE)
                    self.assertEqual(ncs_ctx.exception.status, "RENDER_PROFILE_MISMATCH")

                # 2. Clean byte-identical replay and structural receipt check -> EXIT_OK (0)
                with self.subTest(case="byte_identical_replay_passes"):
                    res = check_diagram_target(
                        index_arg=str(index_path),
                        profile_arg="azure-diagrams-ci-v1",
                        icon_cache_dir=cache_dir,
                        structural_only=False,
                    )
                    self.assertEqual(res["status"], "OK")
                    self.assertEqual(res["checked_view_count"], 2)

                    struct_res = check_diagram_target(
                        index_arg=str(index_path),
                        structural_only=True,
                        allow_missing_outputs=False,
                    )
                    self.assertEqual(struct_res["status"], "OK")

                # 3. 1-byte drift in committed SVG -> EXIT_REPLAY_DRIFT (33)
                lld_svg_path = Path(idx_summary["views"][0]["target_svg"])
                lld_receipt_path = Path(idx_summary["views"][0]["target_receipt"])
                orig_svg_text = lld_svg_path.read_text(encoding="utf-8")
                orig_receipt_text = lld_receipt_path.read_text(encoding="utf-8")
                with self.subTest(case="svg_drift_detected"):
                    drifted_svg = orig_svg_text.replace('width="100"', 'width="101"')
                    lld_svg_path.write_text(drifted_svg, encoding="utf-8", newline="\n")
                    drifted_receipt = json.loads(orig_receipt_text)
                    drifted_receipt["svg_sha256"] = hashlib.sha256(lld_svg_path.read_bytes()).hexdigest()
                    lld_receipt_path.write_text(json.dumps(drifted_receipt), encoding="utf-8", newline="\n")
                    with self.assertRaises(DiagramCliError) as ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            profile_arg="azure-diagrams-ci-v1",
                            icon_cache_dir=cache_dir,
                            structural_only=False,
                        )
                    self.assertEqual(ctx.exception.exit_code, EXIT_REPLAY_DRIFT)
                    self.assertEqual(ctx.exception.status, "REPLAY_DRIFT_DETECTED")
                lld_svg_path.write_text(orig_svg_text, encoding="utf-8", newline="\n")
                lld_receipt_path.write_text(orig_receipt_text, encoding="utf-8", newline="\n")

                # 3b. Tampered receipt hash or backend/distro metadata -> EXIT_REPLAY_DRIFT (33) even in structural mode
                with self.subTest(case="receipt_hash_mismatch_rejected"):
                    for tamper_field, tamper_value in (
                        ("source_sha256", "0" * 64),
                        ("distro", "ubuntu-22.04"),
                        ("svg_renderer", "svg"),
                        ("png_renderer", "png"),
                    ):
                        tampered_receipt = json.loads(orig_receipt_text)
                        tampered_receipt[tamper_field] = tamper_value
                        lld_receipt_path.write_text(json.dumps(tampered_receipt), encoding="utf-8")
                        with self.assertRaises(DiagramCliError) as r_ctx:
                            check_diagram_target(
                                index_arg=str(index_path),
                                structural_only=True,
                            )
                        self.assertEqual(r_ctx.exception.exit_code, EXIT_REPLAY_DRIFT)
                        self.assertEqual(r_ctx.exception.status, "RECEIPT_FRESHNESS_MISMATCH")
                lld_receipt_path.write_text(orig_receipt_text, encoding="utf-8", newline="\n")

                # 3c. Orphan artifact in views/ -> EXIT_DUPLICATE_SOURCE (20)
                with self.subTest(case="orphan_view_artifact_rejected"):
                    orphan_file = workload_copy / "views" / "unregistered-orphan.svg"
                    orphan_file.write_text("<svg/>", encoding="utf-8")
                    try:
                        with self.assertRaises(DiagramCliError) as o_ctx:
                            check_diagram_target(
                                index_arg=str(index_path),
                                structural_only=True,
                            )
                        self.assertEqual(o_ctx.exception.status, "ORPHAN_DIAGRAM_ARTIFACT")
                    finally:
                        orphan_file.unlink(missing_ok=True)

                # 3d. Base-ref removal without retirement entry rejected; with retirement entry passes
                with self.subTest(case="base_ref_unretired_removal_rejected"):
                    base_sha = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4"
                    base_index_doc = json.loads(index_path.read_text(encoding="utf-8"))
                    base_index_doc["views"].append(
                        {
                            "diagram_id": "legacy-decommissioned-view",
                            "kind": "lld",
                            "scope": "workload",
                            "source": "views/legacy.diagram.json",
                            "svg": "views/legacy.svg",
                            "png": "views/legacy.png",
                            "receipt": "views/legacy.render.json",
                        }
                    )

                    def _fake_git_Or_dot(cmd: list[str], **kwargs: object) -> mock.Mock:
                        if cmd and "git" in Path(str(cmd[0])).name.lower():
                            if "rev-parse" in cmd:
                                return mock.Mock(returncode=0, stdout=str(workload_copy) + "\n", stderr="")
                            if "cat-file" in cmd:
                                return mock.Mock(returncode=0, stdout="commit\n", stderr="")
                            if "ls-tree" in cmd:
                                return mock.Mock(returncode=0, stdout="100644 blob deadbeef\tdiagram-index.json\n", stderr="")
                            if "show" in cmd:
                                return mock.Mock(returncode=0, stdout=json.dumps(base_index_doc), stderr="")
                        return _fake_dot_run(cmd, **kwargs)

                    with (
                        mock.patch("diagram.shutil.which", return_value="/usr/bin/git"),
                        mock.patch("diagram.subprocess.run", side_effect=_fake_git_Or_dot),
                    ):
                        with self.assertRaises(DiagramCliError) as b_ctx:
                            check_diagram_target(
                                index_arg=str(index_path),
                                structural_only=True,
                                base_ref="bad-branch-name!",
                            )
                        self.assertEqual(b_ctx.exception.status, "INVALID_BASE_REF")

                        with self.assertRaises(DiagramCliError) as rem_ctx:
                            check_diagram_target(
                                index_arg=str(index_path),
                                structural_only=True,
                                base_ref=base_sha,
                            )
                        self.assertEqual(rem_ctx.exception.status, "UNDECLARED_VIEW_REMOVAL")

                        # Now add explicit retirement record and verify it passes
                        orig_index_text = index_path.read_text(encoding="utf-8")
                        retired_index = json.loads(orig_index_text)
                        retired_index["retirements"] = [
                            {
                                "diagram_id": "legacy-decommissioned-view",
                                "rationale": "Consolidated into azure-webapp-lld.",
                                "evidence_ref": "workload-evidence.md#scope-and-alz-applicability",
                            }
                        ]
                        index_path.write_text(json.dumps(retired_index), encoding="utf-8")
                        try:
                            ret_res = check_diagram_target(
                                index_arg=str(index_path),
                                structural_only=True,
                                base_ref=base_sha,
                            )
                            self.assertEqual(ret_res["status"], "OK")
                        finally:
                            index_path.write_text(orig_index_text, encoding="utf-8")

                # 3e. Top-level symlink / workload-root escape rejected before reading
                with self.subTest(case="workload_root_outside_rejected"):
                    outside_dir = tmp_root / "outside-root"
                    outside_dir.mkdir(exist_ok=True)
                    with self.assertRaises(DiagramCliError) as w_ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            workload_root_arg=str(outside_dir),
                            structural_only=True,
                        )
                    self.assertEqual(w_ctx.exception.exit_code, EXIT_PATH_ESCAPE)
                    self.assertEqual(w_ctx.exception.status, "DIAGRAM_PATH_ESCAPE")

                    with mock.patch.object(Path, "is_symlink", return_value=True):
                        with self.assertRaises(DiagramCliError) as sym_ctx:
                            check_diagram_target(
                                index_arg=str(index_path),
                                structural_only=True,
                            )
                        self.assertEqual(sym_ctx.exception.exit_code, EXIT_PATH_ESCAPE)
                        self.assertEqual(sym_ctx.exception.status, "DIAGRAM_PATH_ESCAPE")

                    # Direct --source target output symlink escape rejected before resolve/publish
                    lld_source_path = Path(idx_summary["views"][0]["source_path"])
                    orig_is_symlink = Path.is_symlink

                    def _symlink_target_png(p: Path) -> bool:
                        if p.name == "azure-webapp-lld.png":
                            return True
                        return orig_is_symlink(p)

                    with mock.patch.object(Path, "is_symlink", autospec=True, side_effect=_symlink_target_png):
                        with self.assertRaises(DiagramCliError) as dsym_ctx:
                            check_diagram_target(
                                source_arg=str(lld_source_path),
                                structural_only=True,
                            )
                        self.assertEqual(dsym_ctx.exception.exit_code, EXIT_PATH_ESCAPE)
                        self.assertEqual(dsym_ctx.exception.status, "DIAGRAM_PATH_ESCAPE")

                # 4. Unsafe script in committed SVG -> EXIT_SVG_PORTABILITY (31)
                with self.subTest(case="tampered_svg_rejected"):
                    lld_svg_path.write_text(
                        '<svg xmlns="http://www.w3.org/2000/svg"><script>evil()</script></svg>',
                        encoding="utf-8",
                    )
                    with self.assertRaises(DiagramCliError) as ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            profile_arg="azure-diagrams-ci-v1",
                            icon_cache_dir=cache_dir,
                            structural_only=False,
                        )
                    self.assertEqual(ctx.exception.exit_code, EXIT_SVG_PORTABILITY)
                lld_svg_path.write_text(orig_svg_text, encoding="utf-8", newline="\n")

                # 5. Corrupt committed PNG -> EXIT_PNG_INTEGRITY (32)
                lld_png_path = Path(idx_summary["views"][0]["target_png"])
                orig_png_bytes = lld_png_path.read_bytes()
                with self.subTest(case="corrupt_png_rejected"):
                    lld_png_path.write_bytes(b"corrupt-png-bytes")
                    with self.assertRaises(DiagramCliError) as ctx:
                        check_diagram_target(
                            index_arg=str(index_path),
                            profile_arg="azure-diagrams-ci-v1",
                            icon_cache_dir=cache_dir,
                            structural_only=False,
                        )
                    self.assertEqual(ctx.exception.exit_code, EXIT_PNG_INTEGRITY)
                lld_png_path.write_bytes(orig_png_bytes)

                # 6. Multi-directory views with identical basename preserve distinct scratch subdirectories (RV-008)
                with self.subTest(case="scratch_preserves_index_relative_subdirectories"):
                    nested_root = tmp_root / "multi-dir-workload"
                    dir_a = nested_root / "views" / "tier-a"
                    dir_b = nested_root / "views" / "tier-b"
                    dir_a.mkdir(parents=True, exist_ok=True)
                    dir_b.mkdir(parents=True, exist_ok=True)
                    (nested_root / "workload-evidence.md").write_text(
                        (APP_SERVICE_DIR / "workload-evidence.md").read_text(encoding="utf-8"),
                        encoding="utf-8",
                    )
                    doc_a = json.loads((APP_SERVICE_DIR / "views" / "azure-webapp-lld.diagram.json").read_text(encoding="utf-8"))
                    doc_a["diagram_id"] = "tier-a-overview"
                    doc_a["view"]["companion_views"] = ["tier-b-overview"]
                    doc_b = json.loads((APP_SERVICE_DIR / "views" / "azure-webapp-ops.diagram.json").read_text(encoding="utf-8"))
                    doc_b["diagram_id"] = "tier-b-overview"
                    doc_b["view"]["companion_views"] = ["tier-a-overview"]
                    (dir_a / "overview.diagram.json").write_text(json.dumps(doc_a), encoding="utf-8")
                    (dir_b / "overview.diagram.json").write_text(json.dumps(doc_b), encoding="utf-8")
                    multi_idx_doc = {
                        "schema_version": "1.0.0",
                        "workload_id": "multi-dir-test",
                        "title": "Multi-Directory Scratch Test",
                        "evidence_doc": "workload-evidence.md",
                        "views": [
                            {
                                "diagram_id": "tier-a-overview",
                                "kind": "lld",
                                "scope": "single-subscription",
                                "source": "views/tier-a/overview.diagram.json",
                                "svg": "views/tier-a/overview.svg",
                                "png": "views/tier-a/overview.png",
                                "receipt": "views/tier-a/overview.render.json",
                            },
                            {
                                "diagram_id": "tier-b-overview",
                                "kind": "operations",
                                "scope": "single-subscription",
                                "source": "views/tier-b/overview.diagram.json",
                                "svg": "views/tier-b/overview.svg",
                                "png": "views/tier-b/overview.png",
                                "receipt": "views/tier-b/overview.render.json",
                            },
                        ],
                        "retirements": [],
                    }
                    multi_idx_path = nested_root / "diagram-index.json"
                    multi_idx_path.write_text(json.dumps(multi_idx_doc), encoding="utf-8")
                    multi_validated = validate_diagram_index(multi_idx_path, configs=synthetic_configs)
                    scratch_out = tmp_root / "multi-scratch"
                    for v_item in multi_validated["views"]:
                        s_svg, s_png, s_rec = _resolve_scratch_view_targets(v_item, scratch_out)
                        render_diagram_view(
                            v_item,
                            profile=synthetic_configs["ci_profile"],
                            configs=synthetic_configs,
                            icon_cache_dir=cache_dir,
                            target_svg=s_svg,
                            target_png=s_png,
                            target_receipt=s_rec,
                            scratch_dir=scratch_out,
                        )
                    self.assertTrue((scratch_out / "views" / "tier-a" / "overview.svg").is_file())
                    self.assertTrue((scratch_out / "views" / "tier-b" / "overview.svg").is_file())
                    rec_a = json.loads((scratch_out / "views" / "tier-a" / "overview.render.json").read_text(encoding="utf-8"))
                    rec_b = json.loads((scratch_out / "views" / "tier-b" / "overview.render.json").read_text(encoding="utf-8"))
                    self.assertEqual(rec_a["diagram_id"], "tier-a-overview")
                    self.assertEqual(rec_b["diagram_id"], "tier-b-overview")
                    self.assertNotEqual(rec_a["source_sha256"], rec_b["source_sha256"])

    def test_canonical_v25_replay_requires_verified_environment(self) -> None:
        """Fail closed (never skip) when canonical Linux profile or verified V25 icon cache is absent."""
        try:
            run_preflight(profile_arg="azure-diagrams-ci-v1", require_icons=True)
            check_diagram_target(
                index_arg=str(APP_SERVICE_INDEX),
                profile_arg="azure-diagrams-ci-v1",
                structural_only=False,
            )
            check_diagram_target(
                index_arg=str(SHARED_ALZ_DIR / "diagram-index.json"),
                profile_arg="azure-diagrams-ci-v1",
                structural_only=False,
            )
        except DiagramCliError as exc:
            self.fail(
                f"Canonical V25 replay is blocked in this environment [{exc.status} / exit {exc.exit_code}]: "
                f"{exc.message}"
            )


if __name__ == "__main__":
    unittest.main()
