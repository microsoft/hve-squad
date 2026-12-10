# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
"""Offline contract, WAF/CAF rule, and SVG/PNG safety tests for python-diagrams (T01-T07)."""

from __future__ import annotations

import copy
from io import BytesIO
import json
import os
import struct
import sys
import tempfile
import unittest
from unittest import mock
import zlib
from pathlib import Path

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
SKILL_ROOT = REPO_ROOT / "squad-src" / ".github" / "skills" / "python-diagrams"
SCRIPTS_DIR = SKILL_ROOT / "scripts"
APP_SERVICE_INDEX = SKILL_ROOT / "templates" / "app-service" / "diagram-index.json"
SHARED_ALZ_INDEX = REPO_ROOT / "tests" / "fixtures" / "azure-diagrams" / "shared-alz" / "diagram-index.json"

if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from diagram import (  # noqa: E402
    DiagramCliError,
    EXIT_DUPLICATE_SOURCE,
    EXIT_MISSING_OUTPUT,
    EXIT_OK,
    EXIT_PATH_ESCAPE,
    EXIT_SCHEMA,
    EXIT_SEMANTIC,
    EXIT_SVG_PORTABILITY,
    _assert_dot_icon_slots,
    build_deterministic_dot,
    check_diagram_target,
    is_generic_icon_id,
    is_known_icon_id,
    load_json_no_duplicates,
    load_skill_configs,
    postprocess_rendered_svg,
    validate_diagram_index,
    validate_diagram_source,
)
from diagram_io import (  # noqa: E402
    PngIntegrityError,
    SvgPortabilityError,
    XML_PROLOG,
    atomic_write_dual_outputs,
    build_sanitized_svg_wrapper_html,
    ensure_svg_xml_prolog,
    inline_and_namespace_svg_slot,
    normalize_png_bytes,
    verify_png_bytes,
    verify_standalone_svg,
)
import importlib.util  # noqa: E402


def _make_valid_png_bytes(width: int = 32, height: int = 24) -> bytes:
    buf = BytesIO()
    img = Image.new("RGBA", (width, height), (15, 118, 110, 255))
    img.save(buf, format="PNG")
    return buf.getvalue()


class TestAzureDiagramContract(unittest.TestCase):
    """Contract and negative validation matrix for declarative Azure diagrams."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.configs = load_skill_configs()

    def test_t01_app_service_fixture_contract(self) -> None:
        """T01: Validate App Service internal baseline fixture and thin adapter."""
        idx = validate_diagram_index(APP_SERVICE_INDEX, configs=self.configs)
        self.assertEqual(idx["workload_id"], "app-service-internal-baseline")
        self.assertEqual([v["diagram_id"] for v in idx["views"]], ["azure-webapp-lld", "azure-webapp-ops"])

        lld_doc = idx["views"][0]["document"]
        ops_doc = idx["views"][1]["document"]

        self.assertEqual(lld_doc["alz_context"]["applicability"], "not-applicable")
        nodes_by_id = {n["id"]: n for n in lld_doc["nodes"]}
        containers_by_id = {c["id"]: c for c in lld_doc["containers"]}

        # Frontend and backend App Services reside in rg_workload outside VNet
        self.assertEqual(nodes_by_id["app_frontend"]["container_id"], "rg_workload")
        self.assertEqual(nodes_by_id["app_backend"]["container_id"], "rg_workload")

        # Only backend has an integration attachment in delegated snet_integration
        int_nodes = [n for n in lld_doc["nodes"] if n["role"] == "integration_attachment"]
        self.assertEqual(len(int_nodes), 1)
        self.assertEqual(int_nodes[0]["id"], "vnet_int_backend")
        self.assertEqual(int_nodes[0]["integration_service_id"], "app_backend")
        self.assertEqual(int_nodes[0]["container_id"], "snet_integration")
        self.assertEqual(containers_by_id["snet_integration"]["delegated_to"], "Microsoft.Web/serverFarms")

        # SQL, Storage, Key Vault PEs are in snet_private_endpoints while targets are outside VNet
        for pe_id, target_id in (
            ("pe_sql", "sql_db"),
            ("pe_storage", "storage_acct"),
            ("pe_kv", "key_vault"),
        ):
            self.assertEqual(nodes_by_id[pe_id]["container_id"], "snet_private_endpoints")
            self.assertEqual(nodes_by_id[pe_id]["private_endpoint_target_id"], target_id)
            self.assertEqual(nodes_by_id[target_id]["container_id"], "rg_workload")

        # Upstream ingress is explicitly unresolved and uses generic.client (not Application Gateway)
        self.assertEqual(nodes_by_id["ingress_caller"]["state"], "unresolved")
        self.assertEqual(nodes_by_id["ingress_caller"]["icon_id"], "generic.client")
        self.assertEqual(len(lld_doc["associations"]), 1)
        self.assertEqual(lld_doc["associations"][0]["id"], "assoc_ingress_auth_unresolved")
        self.assertEqual(lld_doc["associations"][0]["state"], "unresolved")
        self.assertFalse(lld_doc["associations"][0]["render_in_view"])
        self.assertEqual(ops_doc["associations"], [])
        self.assertEqual(len(ops_doc["edges"]), 5)
        self.assertEqual(nodes_by_id["vnet_int_backend"]["icon_id"], "generic.integration_attachment")
        self.assertTrue(is_generic_icon_id("generic.client", self.configs))
        self.assertTrue(is_generic_icon_id("generic.integration_attachment", self.configs))
        self.assertFalse(is_generic_icon_id("azure.compute.app_service", self.configs))
        self.assertTrue(is_known_icon_id("generic.client", self.configs))
        self.assertTrue(is_known_icon_id("azure.compute.app_service", self.configs))
        self.assertNotIn("generic.client", idx["views"][0]["required_icons"])
        self.assertNotIn("generic.integration_attachment", idx["views"][0]["required_icons"])
        self.assertIn("azure.compute.app_service", idx["views"][0]["required_icons"])
        self.assertEqual(containers_by_id["boundary_ingress"]["state"], "unresolved")
        self.assertIn("legend", lld_doc)
        self.assertIn("legend", ops_doc)

        # No observability node or telemetry edge in LLD view; isolated in operations view
        self.assertTrue(all(n["role"] != "observability" for n in lld_doc["nodes"]))
        self.assertTrue(all(e["flow_kind"] != "telemetry" for e in lld_doc["edges"]))
        self.assertTrue(any(n["role"] == "observability" for n in ops_doc["nodes"]))
        self.assertTrue(all(e["flow_kind"] == "telemetry" for e in ops_doc["edges"]))

        # Normal structural check without --allow-missing-outputs rejects missing committed outputs/receipts
        with self.assertRaises(DiagramCliError) as missing_ctx:
            check_diagram_target(
                index_arg=str(APP_SERVICE_INDEX),
                structural_only=True,
                allow_missing_outputs=False,
            )
        self.assertEqual(missing_ctx.exception.exit_code, EXIT_MISSING_OUTPUT)

        # Verify thin adapter has zero topology definitions and runs structural check on source-only template
        adapter_path = SKILL_ROOT / "templates" / "azure-webapp-lld.py"
        spec = importlib.util.spec_from_file_location("azure_webapp_lld_adapter", adapter_path)
        self.assertIsNotNone(spec)
        module = importlib.util.module_from_spec(spec)  # type: ignore[arg-type]
        assert spec and spec.loader
        spec.loader.exec_module(module)
        self.assertEqual(
            module.main(["check", "--index", str(APP_SERVICE_INDEX), "--structural-only", "--allow-missing-outputs"]),
            EXIT_OK,
        )

    def test_t02_shared_alz_fixture_contract(self) -> None:
        """T02: Validate shared Azure Landing Zone multi-view fixture."""
        res = check_diagram_target(
            index_arg=str(SHARED_ALZ_INDEX),
            structural_only=True,
            allow_missing_outputs=True,
        )
        self.assertEqual(res["status"], "OK")
        self.assertEqual(res["checked_view_count"], 3)

        idx = validate_diagram_index(SHARED_ALZ_INDEX, configs=self.configs)
        ctx_doc = idx["views"][0]["document"]
        wkld_doc = idx["views"][1]["document"]
        ops_doc = idx["views"][2]["document"]

        self.assertEqual(ctx_doc["alz_context"]["applicability"], "applies")
        ctx_containers = {c["id"]: c for c in ctx_doc["containers"]}
        self.assertEqual(ctx_containers["sub_platform_connectivity"]["owner"], "platform")
        self.assertEqual(ctx_containers["sub_workload_app"]["owner"], "workload")

        # Explicit Private DNS association, no fabricated hub/firewall/peering/resolver/policy/MI, generic attachment used
        self.assertTrue(any(a["association_kind"] == "dns_resolution" for a in ctx_doc["associations"]))
        self.assertEqual(wkld_doc["associations"], [])
        self.assertEqual(len(ops_doc["associations"]), 1)
        self.assertEqual(ops_doc["associations"][0]["id"], "assoc_diag_workspace_sink")
        self.assertEqual(ops_doc["associations"][0]["association_kind"], "diagnostic_settings")
        wkld_nodes = {n["id"]: n for n in wkld_doc["nodes"]}
        self.assertEqual(wkld_nodes["vnet_int_api"]["icon_id"], "generic.integration_attachment")
        for doc in (ctx_doc, wkld_doc, ops_doc):
            self.assertIn("legend", doc)
            for node in doc["nodes"]:
                self.assertNotIn("firewall", node["icon_id"])
                self.assertNotIn("private_dns_resolver", node["icon_id"])
            for edge in doc["edges"]:
                self.assertNotEqual(edge["flow_kind"], "peering")

    def test_t03_illegal_containment_and_placement_matrix(self) -> None:
        """T03: Reject illegal VNet/subnet containment and invalid PE/integration placement."""
        base_doc = load_json_no_duplicates(
            SKILL_ROOT / "templates" / "app-service" / "views" / "azure-webapp-lld.diagram.json"
        )
        workload_root = SKILL_ROOT / "templates" / "app-service"

        cases: list[tuple[str, Any, str]] = [
            (
                "app_service_inside_subnet",
                lambda d: d["nodes"][1].__setitem__("container_id", "snet_integration"),
                "ILLEGAL_VNET_CONTAINMENT",
            ),
            (
                "sql_database_inside_vnet",
                lambda d: d["nodes"][7].__setitem__("container_id", "vnet_workload"),
                "ILLEGAL_VNET_CONTAINMENT",
            ),
            (
                "private_endpoint_outside_subnet",
                lambda d: d["nodes"][4].__setitem__("container_id", "rg_workload"),
                "PRIVATE_ENDPOINT_SUBNET_REQUIRED",
            ),
            (
                "private_endpoint_in_delegated_subnet",
                lambda d: d["nodes"][4].__setitem__("container_id", "snet_integration"),
                "PRIVATE_ENDPOINT_IN_DELEGATED_SUBNET",
            ),
            (
                "integration_attachment_in_undelegated_subnet",
                lambda d: d["containers"][4].pop("delegated_to", None),
                "INTEGRATION_SUBNET_DELEGATION_REQUIRED",
            ),
            (
                "subscription_nested_inside_vnet",
                lambda d: d["containers"][1].__setitem__("parent_id", "vnet_workload"),
                "ILLEGAL_CONTAINER_NESTING",
            ),
        ]

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            (tmp_dir / "workload-evidence.md").write_text(
                (workload_root / "workload-evidence.md").read_text(encoding="utf-8"),
                encoding="utf-8",
            )
            for name, mutator, expected_status in cases:
                with self.subTest(case=name):
                    mutated = copy.deepcopy(base_doc)
                    mutator(mutated)
                    candidate = tmp_dir / f"{name}.diagram.json"
                    candidate.write_text(json.dumps(mutated), encoding="utf-8")
                    with self.assertRaises(DiagramCliError) as ctx:
                        validate_diagram_source(
                            candidate,
                            workload_root=tmp_dir,
                            configs=self.configs,
                        )
                    self.assertEqual(ctx.exception.exit_code, EXIT_SEMANTIC)
                    self.assertEqual(ctx.exception.status, expected_status)

    def test_t04_edge_association_and_alz_honesty_matrix(self) -> None:
        """T04: Reject control-plane tokens on transport edges, primary-view telemetry, and ALZ fabrication."""
        base_doc = load_json_no_duplicates(
            SKILL_ROOT / "templates" / "app-service" / "views" / "azure-webapp-lld.diagram.json"
        )
        workload_root = SKILL_ROOT / "templates" / "app-service"

        def _add_telemetry_edge(d: dict[str, Any]) -> None:
            d["edges"][0]["flow_kind"] = "telemetry"

        def _enable_diag_in_lld(d: dict[str, Any]) -> None:
            d["associations"][0]["association_kind"] = "diagnostic_settings"
            d["associations"][0]["render_in_view"] = True

        def _fabricate_platform_owner(d: dict[str, Any]) -> None:
            d["containers"][1]["owner"] = "platform"

        def _case_insensitive_duplicate_id(d: dict[str, Any]) -> None:
            d["nodes"][2]["id"] = "APP_FRONTEND"

        cases: list[tuple[str, Any, int, str]] = [
            (
                "managed_identity_on_transport_edge",
                lambda d: d["edges"][1].__setitem__("label", "Managed Identity token"),
                EXIT_SEMANTIC,
                "AUTH_OR_CONTROL_PLANE_ON_TRANSPORT_EDGE",
            ),
            (
                "private_dns_on_transport_edge",
                lambda d: d["edges"][1].__setitem__("protocol", "Private DNS lookup"),
                EXIT_SEMANTIC,
                "AUTH_OR_CONTROL_PLANE_ON_TRANSPORT_EDGE",
            ),
            (
                "telemetry_edge_on_lld_view",
                _add_telemetry_edge,
                EXIT_SEMANTIC,
                "TELEMETRY_FAN_IN_ON_PRIMARY_VIEW",
            ),
            (
                "diagnostic_assoc_rendered_on_lld_view",
                _enable_diag_in_lld,
                EXIT_SEMANTIC,
                "DIAGNOSTIC_ASSOCIATION_RENDERED_IN_PRIMARY_VIEW",
            ),
            (
                "fabricated_platform_owner_when_alz_not_applicable",
                _fabricate_platform_owner,
                EXIT_SEMANTIC,
                "FABRICATED_ALZ_CONTEXT",
            ),
            (
                "case_insensitive_duplicate_id",
                _case_insensitive_duplicate_id,
                EXIT_SEMANTIC,
                "DUPLICATE_ELEMENT_ID",
            ),
            (
                "boundary_crossing_unrelated_container",
                lambda d: d["edges"][0].__setitem__(
                    "boundary_crossings",
                    ["boundary_ingress", "rg_workload", "snet_private_endpoints"],
                ),
                EXIT_SEMANTIC,
                "INVALID_BOUNDARY_CROSSING",
            ),
            (
                "boundary_crossing_common_ancestor_not_crossed",
                lambda d: d["edges"][1].__setitem__("boundary_crossings", ["sub_workload"]),
                EXIT_SEMANTIC,
                "INVALID_BOUNDARY_CROSSING",
            ),
            (
                "boundary_crossing_missing_crossed_container",
                lambda d: d["edges"][2].__setitem__("boundary_crossings", ["vnet_workload"]),
                EXIT_SEMANTIC,
                "INVALID_BOUNDARY_CROSSING",
            ),
            (
                "private_link_edge_wrong_target_resource",
                lambda d: d["edges"][4].__setitem__("to_id", "storage_acct"),
                EXIT_SEMANTIC,
                "INVALID_PRIVATE_LINK_EDGE",
            ),
            (
                "private_link_edge_between_two_private_endpoints",
                lambda d: d["edges"][4].__setitem__("to_id", "pe_storage"),
                EXIT_SEMANTIC,
                "INVALID_PRIVATE_LINK_EDGE",
            ),
            (
                "outbound_integration_edge_wrong_service",
                lambda d: d["edges"][2].__setitem__("from_id", "app_frontend"),
                EXIT_SEMANTIC,
                "INVALID_OUTBOUND_INTEGRATION_EDGE",
            ),
            (
                "boundary_crossings_omitted_when_nonempty",
                lambda d: d["edges"][0].pop("boundary_crossings", None),
                EXIT_SEMANTIC,
                "INVALID_BOUNDARY_CROSSING",
            ),
            (
                "boundary_crossings_empty_when_nonempty",
                lambda d: d["edges"][0].__setitem__("boundary_crossings", []),
                EXIT_SEMANTIC,
                "INVALID_BOUNDARY_CROSSING",
            ),
            (
                "boundary_crossings_partial_subset",
                lambda d: d["edges"][0].__setitem__("boundary_crossings", ["boundary_ingress", "sub_workload"]),
                EXIT_SEMANTIC,
                "INVALID_BOUNDARY_CROSSING",
            ),
            (
                "boundary_crossings_duplicate_entries",
                lambda d: d["edges"][0].__setitem__(
                    "boundary_crossings",
                    ["boundary_ingress", "sub_workload", "rg_workload", "rg_workload"],
                ),
                EXIT_SCHEMA,
                "DIAGRAM_SCHEMA_INVALID",
            ),
            (
                "private_link_reversed_role_orientation",
                lambda d: (
                    d["edges"][4].__setitem__("from_id", "sql_db"),
                    d["edges"][4].__setitem__("to_id", "pe_sql"),
                ),
                EXIT_SEMANTIC,
                "INVALID_PRIVATE_LINK_EDGE",
            ),
            (
                "outbound_integration_reversed_role_orientation",
                lambda d: (
                    d["edges"][2].__setitem__("from_id", "vnet_int_backend"),
                    d["edges"][2].__setitem__("to_id", "app_backend"),
                ),
                EXIT_SEMANTIC,
                "INVALID_OUTBOUND_INTEGRATION_EDGE",
            ),
            (
                "private_link_bidirectional_rejected",
                lambda d: d["edges"][4].__setitem__("direction", "bidirectional"),
                EXIT_SEMANTIC,
                "INVALID_PRIVATE_LINK_EDGE",
            ),
            (
                "outbound_integration_bidirectional_rejected",
                lambda d: d["edges"][2].__setitem__("direction", "bidirectional"),
                EXIT_SEMANTIC,
                "INVALID_OUTBOUND_INTEGRATION_EDGE",
            ),
        ]

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            (tmp_dir / "workload-evidence.md").write_text(
                (workload_root / "workload-evidence.md").read_text(encoding="utf-8"),
                encoding="utf-8",
            )
            for name, mutator, expected_exit, expected_status in cases:
                with self.subTest(case=name):
                    mutated = copy.deepcopy(base_doc)
                    mutator(mutated)
                    candidate = tmp_dir / f"{name}.diagram.json"
                    candidate.write_text(json.dumps(mutated), encoding="utf-8")
                    with self.assertRaises(DiagramCliError) as ctx:
                        validate_diagram_source(
                            candidate,
                            workload_root=tmp_dir,
                            configs=self.configs,
                        )
                    self.assertEqual(ctx.exception.exit_code, expected_exit)
                    self.assertEqual(ctx.exception.status, expected_status)

            with self.subTest(case="duplicate_json_key_rejected"):
                dup_file = tmp_dir / "dup-key.diagram.json"
                dup_file.write_text('{"schema_version": "1.0.0", "schema_version": "1.0.0"}', encoding="utf-8")
                with self.assertRaises(DiagramCliError) as ctx:
                    load_json_no_duplicates(dup_file)
                self.assertEqual(ctx.exception.exit_code, EXIT_SCHEMA)

    def test_t05_path_escape_and_single_source_matrix(self) -> None:
        """T05: Reject path traversal, missing anchors, unknown icons, and topology in sibling .py files."""
        base_doc = load_json_no_duplicates(
            SKILL_ROOT / "templates" / "app-service" / "views" / "azure-webapp-lld.diagram.json"
        )
        workload_root = SKILL_ROOT / "templates" / "app-service"

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            (tmp_dir / "workload-evidence.md").write_text(
                (workload_root / "workload-evidence.md").read_text(encoding="utf-8"),
                encoding="utf-8",
            )

            path_cases: list[tuple[str, str, int, str]] = [
                ("dotdot_escape", "../secret.md", EXIT_PATH_ESCAPE, "DIAGRAM_PATH_ESCAPE"),
                ("url_escape", "https://example.com/evidence.md", EXIT_PATH_ESCAPE, "DIAGRAM_PATH_ESCAPE"),
                ("missing_file", "nonexistent.md", EXIT_SEMANTIC, "EVIDENCE_REF_MISSING"),
                (
                    "missing_anchor",
                    "workload-evidence.md#missing-section-heading",
                    EXIT_SEMANTIC,
                    "EVIDENCE_ANCHOR_MISSING",
                ),
            ]
            for name, bad_ref, expected_exit, expected_status in path_cases:
                with self.subTest(case=name):
                    mutated = copy.deepcopy(base_doc)
                    mutated["evidence_refs"] = [bad_ref]
                    candidate = tmp_dir / f"{name}.diagram.json"
                    candidate.write_text(json.dumps(mutated), encoding="utf-8")
                    # Bypass schema regex when testing semantic path escape verifier directly
                    if name in {"dotdot_escape", "url_escape"}:
                        with self.assertRaises(DiagramCliError) as ctx:
                            validate_diagram_source(candidate, workload_root=tmp_dir, configs=self.configs)
                        self.assertIn(ctx.exception.exit_code, {EXIT_SCHEMA, EXIT_PATH_ESCAPE})
                    else:
                        with self.assertRaises(DiagramCliError) as ctx:
                            validate_diagram_source(candidate, workload_root=tmp_dir, configs=self.configs)
                        self.assertEqual(ctx.exception.exit_code, expected_exit)
                        self.assertEqual(ctx.exception.status, expected_status)

            with self.subTest(case="unknown_icon_id"):
                mutated = copy.deepcopy(base_doc)
                mutated["nodes"][0]["icon_id"] = "azure.compute.nonexistent_service"
                candidate = tmp_dir / "unknown-icon.diagram.json"
                candidate.write_text(json.dumps(mutated), encoding="utf-8")
                with self.assertRaises(DiagramCliError) as ctx:
                    validate_diagram_source(candidate, workload_root=tmp_dir, configs=self.configs)
                self.assertEqual(ctx.exception.exit_code, EXIT_SEMANTIC)
                self.assertEqual(ctx.exception.status, "UNKNOWN_ICON_ID")

            with self.subTest(case="duplicate_authoritative_py_source"):
                candidate = tmp_dir / "dup-source.diagram.json"
                candidate.write_text(json.dumps(base_doc), encoding="utf-8")
                sibling_py = tmp_dir / "dup-source.py"
                sibling_py.write_text(
                    "from diagrams import Diagram, Cluster\nwith Diagram('x'):\n    pass\n",
                    encoding="utf-8",
                )
                with self.assertRaises(DiagramCliError) as ctx:
                    validate_diagram_source(candidate, workload_root=tmp_dir, configs=self.configs)
                self.assertEqual(ctx.exception.exit_code, EXIT_DUPLICATE_SOURCE)
                self.assertEqual(ctx.exception.status, "DUPLICATE_AUTHORITATIVE_SOURCE")

            with self.subTest(case="source_outside_explicit_workload_root"):
                outside_root = tmp_dir / "separate-workload-root"
                outside_root.mkdir(exist_ok=True)
                candidate = tmp_dir / "outside.diagram.json"
                candidate.write_text(json.dumps(base_doc), encoding="utf-8")
                with self.assertRaises(DiagramCliError) as out_ctx:
                    validate_diagram_source(candidate, workload_root=outside_root, configs=self.configs)
                self.assertEqual(out_ctx.exception.exit_code, EXIT_PATH_ESCAPE)
                self.assertEqual(out_ctx.exception.status, "DIAGRAM_PATH_ESCAPE")

            with self.subTest(case="direct_source_output_symlink_escape"):
                direct_root = tmp_dir / "direct-src-workload"
                direct_views = direct_root / "views"
                direct_views.mkdir(parents=True, exist_ok=True)
                (direct_root / "workload-evidence.md").write_text(
                    (workload_root / "workload-evidence.md").read_text(encoding="utf-8"),
                    encoding="utf-8",
                )
                direct_src = direct_views / "azure-webapp-lld.diagram.json"
                direct_src.write_text(json.dumps(base_doc), encoding="utf-8")
                symlink_svg = direct_views / "azure-webapp-lld.svg"

                orig_is_symlink = Path.is_symlink

                def _mock_output_symlink(p: Path) -> bool:
                    if p.name == "azure-webapp-lld.svg":
                        return True
                    return orig_is_symlink(p)

                with mock.patch.object(Path, "is_symlink", autospec=True, side_effect=_mock_output_symlink):
                    with self.assertRaises(DiagramCliError) as sym_ctx:
                        check_diagram_target(
                            source_arg=str(direct_src),
                            workload_root_arg=str(direct_root),
                            structural_only=True,
                            allow_missing_outputs=True,
                        )
                    self.assertEqual(sym_ctx.exception.exit_code, EXIT_PATH_ESCAPE)
                    self.assertEqual(sym_ctx.exception.status, "DIAGRAM_PATH_ESCAPE")
                    self.assertFalse(symlink_svg.exists())

    def test_t05b_index_path_ownership_suffix_and_stem_matrix(self) -> None:
        """Reject index path collisions, case-fold collisions, wrong suffixes, and mismatched stems/parents."""
        workload_root = SKILL_ROOT / "templates" / "app-service"
        base_index = load_json_no_duplicates(APP_SERVICE_INDEX)
        lld_text = (workload_root / "views" / "azure-webapp-lld.diagram.json").read_text(encoding="utf-8")
        ops_text = (workload_root / "views" / "azure-webapp-ops.diagram.json").read_text(encoding="utf-8")
        evidence_text = (workload_root / "workload-evidence.md").read_text(encoding="utf-8")

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            views_dir = tmp_dir / "views"
            views_dir.mkdir(parents=True, exist_ok=True)
            (tmp_dir / "workload-evidence.md").write_text(evidence_text, encoding="utf-8")
            (views_dir / "azure-webapp-lld.diagram.json").write_text(lld_text, encoding="utf-8")
            (views_dir / "azure-webapp-ops.diagram.json").write_text(ops_text, encoding="utf-8")
            (views_dir / "shared-adapter.py").write_text("# thin non-topology adapter\n", encoding="utf-8")
            idx_path = tmp_dir / "diagram-index.json"

            collision_and_contract_cases: list[tuple[str, Any, int, str]] = [
                (
                    "svg_collides_with_source",
                    lambda d: d["views"][0].__setitem__("svg", "views/azure-webapp-lld.diagram.json"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "receipt_collides_with_svg",
                    lambda d: d["views"][0].__setitem__("receipt", "views/azure-webapp-lld.svg"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "svg_collides_with_evidence_doc",
                    lambda d: d["views"][0].__setitem__("svg", "workload-evidence.md"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "svg_collides_with_index_self",
                    lambda d: d["views"][0].__setitem__("svg", "diagram-index.json"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "cross_view_case_fold_svg_collision",
                    lambda d: d["views"][1].__setitem__("svg", "views/AZURE-WEBAPP-LLD.SVG"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "cross_view_case_fold_receipt_collision",
                    lambda d: d["views"][1].__setitem__("receipt", "views/Azure-Webapp-Lld.render.json"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "legacy_adapter_collides_with_svg_output",
                    lambda d: d["views"][0].__setitem__("legacy_adapter", "views/azure-webapp-lld.svg"),
                    EXIT_DUPLICATE_SOURCE,
                    "DUPLICATE_AUTHORITATIVE_SOURCE",
                ),
                (
                    "wrong_source_suffix",
                    lambda d: d["views"][0].__setitem__("source", "views/azure-webapp-lld.json"),
                    EXIT_SCHEMA,
                    "DIAGRAM_SCHEMA_INVALID",
                ),
                (
                    "wrong_svg_suffix",
                    lambda d: d["views"][0].__setitem__("svg", "views/azure-webapp-lld.xml"),
                    EXIT_SCHEMA,
                    "DIAGRAM_SCHEMA_INVALID",
                ),
                (
                    "wrong_png_suffix",
                    lambda d: d["views"][0].__setitem__("png", "views/azure-webapp-lld.jpg"),
                    EXIT_SCHEMA,
                    "DIAGRAM_SCHEMA_INVALID",
                ),
                (
                    "wrong_receipt_suffix",
                    lambda d: d["views"][0].__setitem__("receipt", "views/azure-webapp-lld.json"),
                    EXIT_SCHEMA,
                    "DIAGRAM_SCHEMA_INVALID",
                ),
                (
                    "wrong_legacy_adapter_suffix",
                    lambda d: d["views"][0].__setitem__("legacy_adapter", "views/shared-adapter.txt"),
                    EXIT_SCHEMA,
                    "DIAGRAM_SCHEMA_INVALID",
                ),
                (
                    "different_svg_stem",
                    lambda d: d["views"][0].__setitem__("svg", "views/mismatched-stem.svg"),
                    EXIT_SEMANTIC,
                    "INDEX_VIEW_MISMATCH",
                ),
                (
                    "different_receipt_stem",
                    lambda d: d["views"][0].__setitem__("receipt", "views/mismatched-stem.render.json"),
                    EXIT_SEMANTIC,
                    "INDEX_VIEW_MISMATCH",
                ),
                (
                    "different_parent_directory",
                    lambda d: d["views"][0].__setitem__("svg", "azure-webapp-lld.svg"),
                    EXIT_SEMANTIC,
                    "INDEX_VIEW_MISMATCH",
                ),
            ]

            for case_name, mutator, expected_exit, expected_status in collision_and_contract_cases:
                with self.subTest(case=case_name):
                    mutated = copy.deepcopy(base_index)
                    mutator(mutated)
                    idx_path.write_text(json.dumps(mutated), encoding="utf-8")
                    with self.assertRaises(DiagramCliError) as ctx:
                        validate_diagram_index(idx_path, workload_root=tmp_dir, configs=self.configs)
                    self.assertEqual(ctx.exception.exit_code, expected_exit)
                    self.assertEqual(ctx.exception.status, expected_status)

            with self.subTest(case="shared_legacy_adapter_allowed_without_collision"):
                shared_idx = copy.deepcopy(base_index)
                shared_idx["views"][0]["legacy_adapter"] = "views/shared-adapter.py"
                shared_idx["views"][1]["legacy_adapter"] = "views/shared-adapter.py"
                idx_path.write_text(json.dumps(shared_idx), encoding="utf-8")
                validated = validate_diagram_index(idx_path, workload_root=tmp_dir, configs=self.configs)
                self.assertEqual(len(validated["views"]), 2)

            with self.subTest(case="index_outside_explicit_workload_root"):
                outside_root = tmp_dir / "other-root"
                outside_root.mkdir(exist_ok=True)
                idx_path.write_text(json.dumps(base_index), encoding="utf-8")
                with self.assertRaises(DiagramCliError) as out_ctx:
                    validate_diagram_index(idx_path, workload_root=outside_root, configs=self.configs)
                self.assertEqual(out_ctx.exception.exit_code, EXIT_PATH_ESCAPE)
                self.assertEqual(out_ctx.exception.status, "DIAGRAM_PATH_ESCAPE")

    def test_t06_svg_sanitization_and_id_namespacing(self) -> None:
        """T06: Inline visible node icons at slot coordinates, render legend/owner cues, and reject unsafe SVG."""
        icon_svg = (
            '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 18 18">'
            "<defs>"
            '<linearGradient id="grad_a"><stop offset="0%" stop-color="#0078d4"/></linearGradient>'
            '<clipPath id="clip_b"><rect id="rect_c" width="18" height="18"/></clipPath>'
            "</defs>"
            '<g clip-path="url(#clip_b)">'
            '<use xlink:href="#rect_c" fill="url(#grad_a)" style="fill:url(\'#grad_a\')"/>'
            "</g>"
            "</svg>"
        )

        g1 = inline_and_namespace_svg_slot(icon_svg, "icon_app_frontend", x=24.0, y=-60.0, width=28.0, height=28.0)
        g2 = inline_and_namespace_svg_slot(icon_svg, "icon_app_backend", x=120.0, y=-60.0, width=28.0, height=28.0)
        self.assertEqual(g1.attrib["id"], "icon_app_frontend__root")
        self.assertEqual(g2.attrib["id"], "icon_app_backend__root")
        self.assertIn("translate(24", g1.attrib["transform"])
        self.assertIn("scale(", g1.attrib["transform"])

        with self.subTest(case="xml_prolog_and_sanitized_wrapper_html"):
            prolog_svg = ensure_svg_xml_prolog('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18"><rect id="r1" width="18" height="18"/></svg>')
            self.assertTrue(prolog_svg.startswith(XML_PROLOG.strip() + "\n<svg"))
            self.assertEqual(ensure_svg_xml_prolog(prolog_svg), prolog_svg)
            wrapper_html = build_sanitized_svg_wrapper_html(prolog_svg, width=64, height=64)
            self.assertIn("data:image/svg+xml;base64,", wrapper_html)
            self.assertIn("width: 64px; height: 64px;", wrapper_html)
            with self.assertRaises(SvgPortabilityError):
                ensure_svg_xml_prolog('<svg xmlns="http://www.w3.org/2000/svg"><script>evil()</script></svg>')

        base_doc = load_json_no_duplicates(
            SKILL_ROOT / "templates" / "app-service" / "views" / "azure-webapp-lld.diagram.json"
        )
        official_nodes = [
            node for node in base_doc["nodes"] if not is_generic_icon_id(str(node["icon_id"]), self.configs["icons"])
        ]
        icon_paths = {
            str(node["icon_id"]): f"/tmp/icons/{node['icon_id']}.svg"
            for node in official_nodes
        }
        png_icon_paths = {
            str(node["icon_id"]): f"/tmp/icons-png/{node['icon_id']}.png"
            for node in official_nodes
        }
        dot_text = build_deterministic_dot(base_doc, icon_paths_by_id=icon_paths)
        dot_png_text = build_deterministic_dot(base_doc, icon_paths_by_id=png_icon_paths)
        _assert_dot_icon_slots(dot_text, base_doc, expected_ext=".svg", icon_lock=self.configs["icons"])
        _assert_dot_icon_slots(dot_png_text, base_doc, expected_ext=".png", icon_lock=self.configs["icons"])
        with self.assertRaises(DiagramCliError) as dot_mismatch_ctx:
            _assert_dot_icon_slots(dot_text, base_doc, expected_ext=".png", icon_lock=self.configs["icons"])
        self.assertEqual(dot_mismatch_ctx.exception.exit_code, EXIT_SVG_PORTABILITY)
        self.assertEqual(dot_mismatch_ctx.exception.status, "SVG_ICON_SLOT_MISMATCH")
        self.assertIn("digraph AzureArchitecture", dot_text)
        self.assertIn("compound=true", dot_text)
        self.assertIn("cluster_diagram_legend", dot_text)
        self.assertIn("owner: workload", dot_text)
        self.assertIn("state: unresolved", dot_text)
        self.assertIn('shape="octagon"', dot_text)
        self.assertIn('shape="diamond"', dot_text)
        self.assertNotIn('image="', dot_text)
        self.assertNotIn('image="', dot_png_text)
        for node in official_nodes:
            self.assertIn("<TABLE ", dot_text)
            self.assertIn(f'<IMG SRC="/tmp/icons/{node["icon_id"]}.svg" SCALE="TRUE"/>', dot_text)
            self.assertIn(f'<IMG SRC="/tmp/icons-png/{node["icon_id"]}.png" SCALE="TRUE"/>', dot_png_text)
        for node in base_doc["nodes"]:
            if is_generic_icon_id(str(node["icon_id"]), self.configs["icons"]):
                node_id = node["id"]
                matching_lines = [ln for ln in dot_text.splitlines() if f'[id="node_{node_id}"' in ln]
                self.assertEqual(len(matching_lines), 1)
                self.assertNotIn("<TABLE", matching_lines[0])
                self.assertNotIn("<IMG", matching_lines[0])

        with self.subTest(case="compound_cluster_associations_without_standalone_container_nodes"):
            ops_doc = load_json_no_duplicates(
                SKILL_ROOT / "templates" / "app-service" / "views" / "azure-webapp-ops.diagram.json"
            )
            ops_dot = build_deterministic_dot(ops_doc)
            self.assertIn("compound=true", ops_dot)
            self.assertEqual(ops_doc["associations"], [])
            self.assertNotIn("assoc_diag_retention", ops_dot)
            self.assertNotIn('-> "rg_workload"', ops_dot)
            self.assertNotIn('"rg_workload" ->', ops_dot)

            alz_ops_doc = load_json_no_duplicates(
                REPO_ROOT / "tests" / "fixtures" / "azure-diagrams" / "shared-alz" / "views" / "shared-alz-ops.diagram.json"
            )
            alz_ops_dot = build_deterministic_dot(alz_ops_doc)
            self.assertIn('"__cluster_anchor_sub_workload_app__" [id="anchor_sub_workload_app"', alz_ops_dot)
            self.assertIn(
                '"__assoc_label_assoc_diag_workspace_sink__" [id="assoc_label_assoc_diag_workspace_sink"',
                alz_ops_dot,
            )
            self.assertIn(
                '"__cluster_anchor_sub_workload_app__" -> "__assoc_label_assoc_diag_workspace_sink__" [id="assoc_src_assoc_diag_workspace_sink", style="dotted", color="#6B7280", arrowhead="none", minlen="2", ltail="cluster_sub_workload_app"',
                alz_ops_dot,
            )
            self.assertIn(
                '"__assoc_label_assoc_diag_workspace_sink__" -> "law_platform" [id="assoc_assoc_diag_workspace_sink", style="dotted", color="#6B7280", arrowhead="open", minlen="2"]',
                alz_ops_dot,
            )

            alz_ctx_doc = load_json_no_duplicates(
                REPO_ROOT / "tests" / "fixtures" / "azure-diagrams" / "shared-alz" / "views" / "shared-alz-context.diagram.json"
            )
            alz_ctx_dot = build_deterministic_dot(alz_ctx_doc)
            self.assertIn('"__cluster_anchor_vnet_spoke_app__" [id="anchor_vnet_spoke_app"', alz_ctx_dot)
            self.assertIn(
                '"__assoc_label_assoc_vnet_dns_link__" [id="assoc_label_assoc_vnet_dns_link"',
                alz_ctx_dot,
            )
            self.assertIn(
                '"__cluster_anchor_vnet_spoke_app__" -> "__assoc_label_assoc_vnet_dns_link__" [id="assoc_src_assoc_vnet_dns_link", style="dotted", color="#6B7280", arrowhead="none", minlen="2", ltail="cluster_vnet_spoke_app"',
                alz_ctx_dot,
            )
            self.assertIn(
                '"__assoc_label_assoc_vnet_dns_link__" -> "dns_sql_private" [id="assoc_assoc_vnet_dns_link", style="dotted", color="#6B7280", arrowhead="open", minlen="2"]',
                alz_ctx_dot,
            )
            self.assertNotIn('"vnet_spoke_app" ->', alz_ctx_dot)
            self.assertNotIn('-> "vnet_spoke_app"', alz_ctx_dot)

        with self.subTest(case="dot_label_wrapping_and_96dpi_profile_contract"):
            self.assertEqual(self.configs["ci_profile"]["determinism"]["png_dpi"], 96)
            self.assertEqual(self.configs["windows_profile"]["determinism"]["png_dpi"], 96)
            self.assertNotIn("\\\\n", dot_text)
            self.assertIn("fontsize=10", dot_text)
            self.assertIn("fontsize=9", dot_text)
            self.assertIn('SKU: Basic<BR ALIGN="LEFT"/>[owner: workload | state: existing]<BR ALIGN="LEFT"/>', dot_text)

            validated_lld = validate_diagram_source(
                SKILL_ROOT / "templates" / "app-service" / "views" / "azure-webapp-lld.diagram.json",
                configs=self.configs,
            )
            source_resource_types = {
                n["id"]: n["resource_type"] for n in validated_lld["document"]["nodes"]
            }
            self.assertEqual(source_resource_types["app_frontend"], "Microsoft.Web/sites")
            self.assertEqual(source_resource_types["sql_db"], "Microsoft.Sql/servers/databases")

            node_lines_by_id: dict[str, str] = {}
            for raw_line in dot_text.splitlines():
                if '[id="node_' in raw_line:
                    nid = raw_line.split('[id="node_', 1)[1].split('"', 1)[0]
                    node_lines_by_id[nid] = raw_line

            for node in base_doc["nodes"]:
                nid = node["id"]
                node_dot_line = node_lines_by_id[nid]
                self.assertNotIn(node["resource_type"], node_dot_line)
                self.assertIn(f"[owner: {node['owner']} | state: {node['state']}]", node_dot_line)

            legend_dot_line = node_lines_by_id["diagram_legend"]
            legend_label_val = legend_dot_line.split('label="', 1)[1].split('", style=', 1)[0]
            legend_wrapped_lines = legend_label_val.split("\\n")
            self.assertGreater(len(legend_wrapped_lines), 6)
            for l_line in legend_wrapped_lines:
                self.assertLessEqual(len(l_line), 68)
            rejoined_legend = " ".join(legend_wrapped_lines)
            for key_phrase in (
                "Primary flow:",
                "Private Link / Integration:",
                "Governance / Association:",
                "Ownership:",
                "Lifecycle state:",
                base_doc["legend"]["primary_flow"],
                base_doc["legend"]["private_link_or_integration"],
                base_doc["legend"]["governance_or_association"],
                base_doc["legend"]["ownership_badges"],
                base_doc["legend"]["lifecycle_states"],
            ):
                self.assertIn(key_phrase, rejoined_legend)

            # Verify protocol and delegation tokens remain intact across wrapped lines
            self.assertIn("Regional VNet Integration", dot_text)
            self.assertIn("Azure Private Link", dot_text)
            self.assertIn("delegated: Microsoft.Web/serverFarms", dot_text)
            self.assertEqual(
                dot_text,
                build_deterministic_dot(base_doc, icon_paths_by_id=icon_paths),
            )

        image_elements = "".join(
            f'<g id="node_{node["id"]}" class="node"><title>{node["id"]}</title>'
            f'<image xlink:href="/tmp/icons/{node["icon_id"]}.svg" width="28px" height="28px" '
            f'preserveAspectRatio="xMinYMin meet" x="{20 + idx * 40}" y="-80"/></g>'
            for idx, node in enumerate(official_nodes)
        )
        generic_elements = "".join(
            f'<g id="node_{node["id"]}" class="node"><title>{node["id"]}</title><polygon points="0,0 10,0 10,10"/></g>'
            for node in base_doc["nodes"]
            if is_generic_icon_id(str(node["icon_id"]), self.configs)
        )
        raw_graphviz_svg = (
            '<?xml version="1.0" encoding="UTF-8" standalone="no"?>\n'
            "<!-- Generated by graphviz version 2.43.0 (0) -->\n"
            '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
            'width="400pt" height="200pt" viewBox="0 0 400 200">'
            f'<g id="graph0" class="graph"><title>G</title>{image_elements}{generic_elements}</g>'
            "</svg>"
        )
        icon_map = {str(node["icon_id"]): icon_svg for node in official_nodes}
        final_svg = postprocess_rendered_svg(raw_graphviz_svg, base_doc, icon_map)
        stats = verify_standalone_svg(final_svg)
        self.assertGreater(stats["id_count"], 20)
        self.assertIn("icon_app_frontend__grad_a", final_svg)
        self.assertIn("icon_app_backend__grad_a", final_svg)
        self.assertNotIn("<image", final_svg)
        self.assertNotIn('display="none"', final_svg)
        self.assertNotIn("Generated by graphviz", final_svg)

        # Reject missing or extra <image> slots during postprocessing
        with self.subTest(case="missing_icon_slot_rejected"):
            incomplete_svg = (
                '<svg xmlns="http://www.w3.org/2000/svg">'
                '<g id="graph0"><g id="node_app_frontend" class="node"><title>app_frontend</title></g></g></svg>'
            )
            with self.assertRaises(DiagramCliError) as slot_ctx:
                postprocess_rendered_svg(incomplete_svg, base_doc, icon_map)
            self.assertEqual(slot_ctx.exception.status, "SVG_ICON_SLOT_MISMATCH")

        with self.subTest(case="unmapped_icon_slot_rejected"):
            unmapped_svg = raw_graphviz_svg.replace(
                "</g></svg>",
                '<g id="node_unknown" class="node"><title>unknown_node</title><image href="x.svg" x="0" y="0" width="10" height="10"/></g></g></svg>',
            )
            with self.assertRaises(DiagramCliError) as extra_ctx:
                postprocess_rendered_svg(unmapped_svg, base_doc, icon_map)
            self.assertEqual(extra_ctx.exception.status, "SVG_ICON_SLOT_MISMATCH")

        unsafe_svg_cases: list[tuple[str, str, str]] = [
            (
                "script_tag",
                '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
                "SVG_FORBIDDEN_ELEMENT",
            ),
            (
                "style_element_tag",
                '<svg xmlns="http://www.w3.org/2000/svg"><style>.cls { fill: red; }</style></svg>',
                "SVG_FORBIDDEN_ELEMENT",
            ),
            (
                "style_element_with_import",
                '<svg xmlns="http://www.w3.org/2000/svg"><style>@import url("https://evil.example/a.css");</style></svg>',
                "SVG_FORBIDDEN_ELEMENT",
            ),
            (
                "style_attribute_css_import",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="@import \'https://evil.example/a.css\'; fill:red"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "foreign_object",
                '<svg xmlns="http://www.w3.org/2000/svg"><foreignObject/></svg>',
                "SVG_FORBIDDEN_ELEMENT",
            ),
            (
                "external_image_tag",
                '<svg xmlns="http://www.w3.org/2000/svg"><image href="icon.svg"/></svg>',
                "SVG_EXTERNAL_IMAGE_ELEMENT_FORBIDDEN",
            ),
            (
                "onclick_event",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect id="r1" onclick="evil()"/></svg>',
                "SVG_EVENT_ATTRIBUTE_FORBIDDEN",
            ),
            (
                "external_href",
                '<svg xmlns="http://www.w3.org/2000/svg"><use href="https://evil.example/a.svg#x"/></svg>',
                "SVG_EXTERNAL_REFERENCE_FORBIDDEN",
            ),
            (
                "external_style_url",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:url(https://evil.example/x)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "escaped_css_url_hex_72",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:u\\72l(https://evil.example/x)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "escaped_css_url_six_digit_hex_space",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:u\\000072 l(https://evil.example/x)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "escaped_css_scheme_inside_url",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:url(https\\3a //evil.example/x)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "escaped_css_import_in_style",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="@\\69mport \'https://evil.example/a.css\'"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "duplicate_id",
                '<svg xmlns="http://www.w3.org/2000/svg"><g id="dup"/><g id="dup"/></svg>',
                "DUPLICATE_SVG_ID",
            ),
            (
                "broken_fragment_ref",
                '<svg xmlns="http://www.w3.org/2000/svg"><use href="#missing_id"/></svg>',
                "SVG_BROKEN_FRAGMENT_REFERENCE",
            ),
        ]
        for case_name, bad_svg, expected_code in unsafe_svg_cases:
            with self.subTest(case=case_name):
                with self.assertRaises(SvgPortabilityError) as ctx:
                    verify_standalone_svg(bad_svg)
                self.assertEqual(ctx.exception.code, expected_code)

        for icon_case, bad_icon_svg, expected_icon_code in (
            (
                "icon_style_tag_import",
                '<svg xmlns="http://www.w3.org/2000/svg"><style>@import url("https://evil.example/x.css");</style></svg>',
                "SVG_FORBIDDEN_ELEMENT",
            ),
            (
                "icon_external_url_in_style",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:url(https://evil.example/p)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "icon_escaped_css_url_in_style",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:u\\72l(https://evil.example/p)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "icon_escaped_css_url_in_fill_attr",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect fill="u\\000072 l(https://evil.example/p)"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
            (
                "icon_escaped_css_import_in_style",
                '<svg xmlns="http://www.w3.org/2000/svg"><rect style="@\\69mport \'https://evil.example/p.css\'"/></svg>',
                "SVG_EXTERNAL_URL_FORBIDDEN",
            ),
        ):
            with self.subTest(case=icon_case):
                with self.assertRaises(SvgPortabilityError) as icon_ctx:
                    inline_and_namespace_svg_slot(bad_icon_svg, "icon_test", x=0.0, y=0.0, width=18.0, height=18.0)
                self.assertEqual(icon_ctx.exception.code, expected_icon_code)

    def test_t07_atomic_dual_output_and_png_normalization(self) -> None:
        """T07: Strip non-deterministic PNG chunks and roll back all 3 targets if atomic publication fails."""
        raw_png = _make_valid_png_bytes(48, 32)
        # Inject a synthetic tEXt chunk before IEND
        iend_offset = len(raw_png) - 12
        text_data = b"Creation Time\x002026-12-08T00:00:00Z"
        text_chunk = (
            struct.pack(">I", len(text_data))
            + b"tEXt"
            + text_data
            + struct.pack(">I", zlib.crc32(b"tEXt" + text_data) & 0xFFFFFFFF)
        )
        png_with_text = raw_png[:iend_offset] + text_chunk + raw_png[iend_offset:]

        normalized = normalize_png_bytes(png_with_text)
        self.assertNotIn(b"tEXt", normalized)
        self.assertEqual(verify_png_bytes(normalized), (48, 32))

        with self.subTest(case="invalid_chunk_crc_rejected"):
            # Mutate the 4-byte CRC of the IHDR chunk (bytes 29..33) without recomputing CRC
            bad_crc_png = bytearray(normalized)
            bad_crc_png[32] ^= 0xFF
            with self.assertRaises(PngIntegrityError) as crc_ctx:
                normalize_png_bytes(bytes(bad_crc_png))
            self.assertEqual(crc_ctx.exception.code, "PNG_CRC_MISMATCH")
            with self.assertRaises(PngIntegrityError) as verify_crc_ctx:
                verify_png_bytes(bytes(bad_crc_png))
            self.assertEqual(verify_crc_ctx.exception.code, "PNG_CRC_MISMATCH")

        with self.subTest(case="crc_valid_corrupted_idat_rejected"):
            ihdr_end = 8 + 25  # 8-byte PNG signature + 25-byte IHDR chunk
            ihdr_part = normalized[:ihdr_end]
            iend_part = normalized[-12:]
            bad_idat_payload = b"not-valid-zlib-deflate-stream"
            bad_idat_chunk = (
                struct.pack(">I", len(bad_idat_payload))
                + b"IDAT"
                + bad_idat_payload
                + struct.pack(">I", zlib.crc32(b"IDAT" + bad_idat_payload) & 0xFFFFFFFF)
            )
            crc_valid_bad_idat_png = ihdr_part + bad_idat_chunk + iend_part
            with self.assertRaises(PngIntegrityError) as idat_ctx:
                verify_png_bytes(crc_valid_bad_idat_png)
            self.assertEqual(idat_ctx.exception.code, "PNG_DECODE_FAILED")

        valid_svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect id="r1" width="10" height="10"/></svg>'
        new_svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect id="r2" width="20" height="20"/></svg>'
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            target_svg = tmp_dir / "out.svg"
            target_png = tmp_dir / "out.png"
            target_receipt = tmp_dir / "out.render.json"

            # Corrupt PNG must fail before creating any target
            with self.assertRaises(PngIntegrityError):
                atomic_write_dual_outputs(
                    svg_text=valid_svg,
                    png_bytes=b"not-a-valid-png",
                    target_svg=target_svg,
                    target_png=target_png,
                    receipt_text='{"schema_version":"1.0.0"}',
                    target_receipt=target_receipt,
                )
            self.assertFalse(target_svg.exists())
            self.assertFalse(target_png.exists())
            self.assertFalse(target_receipt.exists())

            # Successful 3-file atomic publish
            atomic_write_dual_outputs(
                svg_text=valid_svg,
                png_bytes=normalized,
                target_svg=target_svg,
                target_png=target_png,
                receipt_text='{"v":1}',
                target_receipt=target_receipt,
            )
            orig_svg_bytes = target_svg.read_bytes()
            orig_png_bytes = target_png.read_bytes()
            orig_receipt_bytes = target_receipt.read_bytes()

            # Simulate os.replace failure on the 3rd file (receipt) and verify full rollback
            real_os_replace = os.replace

            def _failing_third_replace(src_path: str, dst_path: str) -> None:
                if Path(dst_path) == target_receipt.resolve() and not Path(src_path).name.startswith(".bak-"):
                    raise OSError("Simulated receipt replacement failure")
                real_os_replace(src_path, dst_path)

            with mock.patch("diagram_io.os.replace", side_effect=_failing_third_replace):
                with self.assertRaises(OSError):
                    atomic_write_dual_outputs(
                        svg_text=new_svg,
                        png_bytes=_make_valid_png_bytes(64, 64),
                        target_svg=target_svg,
                        target_png=target_png,
                        receipt_text='{"v":2}',
                        target_receipt=target_receipt,
                    )

            self.assertEqual(target_svg.read_bytes(), orig_svg_bytes)
            self.assertEqual(target_png.read_bytes(), orig_png_bytes)
            self.assertEqual(target_receipt.read_bytes(), orig_receipt_bytes)

            # Valid pair publishes both atomically
            res = atomic_write_dual_outputs(
                svg_text=valid_svg,
                png_bytes=png_with_text,
                target_svg=target_svg,
                target_png=target_png,
            )
            self.assertTrue(target_svg.is_file())
            self.assertTrue(target_png.is_file())
            self.assertEqual(res["png_dimensions"], {"width": 48, "height": 32})

            # Reject symlink target in atomic_write_dual_outputs before resolve() or replace
            orig_is_symlink = Path.is_symlink

            def _symlink_on_svg(p: Path) -> bool:
                if p.name == "out.svg":
                    return True
                return orig_is_symlink(p)

            with mock.patch.object(Path, "is_symlink", autospec=True, side_effect=_symlink_on_svg):
                with self.assertRaises(SvgPortabilityError) as sym_err:
                    atomic_write_dual_outputs(
                        svg_text=new_svg,
                        png_bytes=normalized,
                        target_svg=target_svg,
                        target_png=target_png,
                    )
                self.assertEqual(sym_err.exception.code, "DIAGRAM_PATH_ESCAPE")
            self.assertEqual(target_svg.read_bytes(), orig_svg_bytes)


if __name__ == "__main__":
    unittest.main()
