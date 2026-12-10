# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.
"""Shared dual-output, SVG sanitization, and atomic file helpers for python-diagrams.

Every diagram generator and the declarative ``diagram.py`` CLI share this module so
all rendered artifacts follow the same dual-output contract: each diagram view is
validated and written atomically as a paired PNG and standalone SVG sibling.
"""

from __future__ import annotations

import base64
import os
import re
import struct
import tempfile
import zlib
from pathlib import Path
from typing import Any
from xml.etree import ElementTree as StdET

from defusedxml import ElementTree as DefusedET
from PIL import Image

# Formats every generator emits, in render order.
DUAL_OUTPUT_FORMATS: list[str] = ["png", "svg"]

SVG_NS = "http://www.w3.org/2000/svg"
XLINK_NS = "http://www.w3.org/1999/xlink"
XML_NS = "http://www.w3.org/XML/1998/namespace"
XML_PROLOG = '<?xml version="1.0" encoding="UTF-8"?>\n'

StdET.register_namespace("", SVG_NS)
StdET.register_namespace("xlink", XLINK_NS)

_URL_FUNC_RE = re.compile(r"url\(\s*(['\"]?)(.*?)\1\s*\)", re.IGNORECASE | re.DOTALL)
_CSS_IMPORT_RE = re.compile(r"@import\b", re.IGNORECASE)
_CSS_COMMENT_RE = re.compile(r"/\*.*?\*/", re.DOTALL)
_CSS_HEX_ESCAPE_RE = re.compile(r"\\([0-9a-fA-F]{1,6})(?:\r\n|[ \t\r\n\f])?")
_CSS_CHAR_ESCAPE_RE = re.compile(r"\\([^\r\n\f0-9a-fA-F])")
_DISALLOWED_TAGS = {"script", "style", "foreignobject", "iframe", "object", "embed", "audio", "video"}
_PRESENTATION_URL_ATTRS = {
    "fill",
    "stroke",
    "filter",
    "clip-path",
    "mask",
    "marker-start",
    "marker-mid",
    "marker-end",
}
_PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
_NON_DETERMINISTIC_PNG_CHUNKS = {b"tIME", b"tEXt", b"zTXt", b"iTXt"}


class SvgPortabilityError(ValueError):
    """Raised when an SVG violates standalone portability or sanitization rules."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class PngIntegrityError(ValueError):
    """Raised when a PNG fails signature, decode, or dimension verification."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def diagram_kwargs(
    base_name: str,
    *,
    direction: str = "LR",
    outdir: str | Path = ".",
    show: bool = False,
) -> dict[str, Any]:
    """Build keyword arguments for :class:`diagrams.Diagram`."""
    out = Path(outdir)
    out.mkdir(parents=True, exist_ok=True)
    return {
        "filename": str(out / base_name),
        "outformat": list(DUAL_OUTPUT_FORMATS),
        "show": show,
        "direction": direction,
    }


def _local_name(tag: str) -> str:
    if "}" in tag:
        return tag.split("}", 1)[1].lower()
    return tag.lower()


def _attr_local_name(attr_name: str) -> str:
    if "}" in attr_name:
        return attr_name.split("}", 1)[1].lower()
    if ":" in attr_name:
        return attr_name.split(":", 1)[1].lower()
    return attr_name.lower()


def _decode_css_escapes(value: str) -> str:
    """Decode CSS backslash escapes and strip CSS comments for security inspection."""
    no_comments = _CSS_COMMENT_RE.sub("", value)

    def _replace_hex(match: re.Match[str]) -> str:
        codepoint = int(match.group(1), 16)
        if codepoint == 0 or codepoint > 0x10FFFF or (0xD800 <= codepoint <= 0xDFFF):
            return "\uFFFD"
        return chr(codepoint)

    decoded_hex = _CSS_HEX_ESCAPE_RE.sub(_replace_hex, no_comments)
    return _CSS_CHAR_ESCAPE_RE.sub(r"\1", decoded_hex)


def _validate_and_extract_css_urls(raw_value: str, *, context_label: str) -> list[str]:
    """Reject CSS escapes/comments hiding URLs or imports and return validated local fragment IDs."""
    if "/*" in raw_value or "*/" in raw_value:
        raise SvgPortabilityError(
            "SVG_EXTERNAL_URL_FORBIDDEN",
            f"{context_label} contains forbidden CSS comments.",
        )

    decoded = _decode_css_escapes(raw_value)
    for candidate in (raw_value, decoded):
        if _CSS_IMPORT_RE.search(candidate):
            raise SvgPortabilityError(
                "SVG_EXTERNAL_URL_FORBIDDEN",
                f"{context_label} contains forbidden CSS '@import' rule.",
            )
        if re.search(
            r"\b(?:https?|file|data|javascript|vbscript)\s*:",
            candidate,
            re.IGNORECASE,
        ) or "//" in candidate:
            raise SvgPortabilityError(
                "SVG_EXTERNAL_URL_FORBIDDEN",
                f"{context_label} contains forbidden non-local URI scheme.",
            )

    if "\\" in raw_value:
        raise SvgPortabilityError(
            "SVG_EXTERNAL_URL_FORBIDDEN",
            f"{context_label} contains forbidden CSS escape sequences.",
        )

    raw_matches = list(_URL_FUNC_RE.finditer(raw_value))
    decoded_matches = list(_URL_FUNC_RE.finditer(decoded))
    if len(raw_matches) != len(decoded_matches):
        raise SvgPortabilityError(
            "SVG_EXTERNAL_URL_FORBIDDEN",
            f"{context_label} contains obfuscated or escaped CSS 'url(...)' reference.",
        )

    fragment_ids: list[str] = []
    for match in decoded_matches:
        target = match.group(2).strip()
        if not target.startswith("#") or len(target) < 2 or any(ch.isspace() for ch in target):
            raise SvgPortabilityError(
                "SVG_EXTERNAL_URL_FORBIDDEN",
                f"{context_label} contains non-local url('{target}') reference.",
            )
        fragment_ids.append(target[1:])
    return fragment_ids


def _rewrite_url_references(value: str, id_map: dict[str, str]) -> str:
    _validate_and_extract_css_urls(value, context_label="Icon SVG")

    def _replace(match: re.Match[str]) -> str:
        quote = match.group(1)
        target = match.group(2).strip()
        if not target.startswith("#") or len(target) < 2:
            raise SvgPortabilityError(
                "SVG_EXTERNAL_URL_FORBIDDEN",
                f"Icon SVG contains non-local url('{target}') reference.",
            )
        old_id = target[1:]
        new_id = id_map.get(old_id, old_id)
        return f"url({quote}#{new_id}{quote})"

    return _URL_FUNC_RE.sub(_replace, value)


def _parse_svg_length(raw: str | None, default: float = 0.0) -> float:
    if raw is None:
        return default
    cleaned = re.sub(r"[A-Za-z%]+$", "", raw.strip())
    if not cleaned:
        return default
    return float(cleaned)


def _parse_viewbox_dimensions(viewbox: str | None) -> tuple[float, float, float, float]:
    if not viewbox:
        return (0.0, 0.0, 18.0, 18.0)
    parts = [p for p in re.split(r"[\s,]+", viewbox.strip()) if p]
    if len(parts) != 4:
        raise SvgPortabilityError(
            "SVG_VIEWBOX_INVALID",
            f"Icon SVG viewBox '{viewbox}' must have 4 numeric components.",
        )
    min_x, min_y, vb_w, vb_h = (float(p) for p in parts)
    if vb_w <= 0 or vb_h <= 0:
        raise SvgPortabilityError(
            "SVG_VIEWBOX_INVALID",
            f"Icon SVG viewBox '{viewbox}' must have positive width and height.",
        )
    return (min_x, min_y, vb_w, vb_h)


def ensure_svg_xml_prolog(svg_text: str) -> str:
    """Validate an icon SVG and prepend a standard UTF-8 XML prolog if absent for Graphviz SVG detection."""
    inline_and_namespace_svg_slot(svg_text, "probe_xml_prolog")
    cleaned = svg_text.lstrip("\ufeff").replace("\r\n", "\n").replace("\r", "\n").lstrip()
    if cleaned.startswith("<?xml"):
        return cleaned if cleaned.endswith("\n") else (cleaned + "\n")
    body = cleaned if cleaned.endswith("\n") else (cleaned + "\n")
    return XML_PROLOG + body


def build_sanitized_svg_wrapper_html(
    svg_text: str,
    *,
    width: int = 64,
    height: int = 64,
) -> str:
    """Build a self-contained offline HTML wrapper embedding a sanitized SVG via data URI."""
    if width <= 0 or height <= 0:
        raise SvgPortabilityError(
            "SVG_ICON_DIMENSIONS_INVALID",
            f"Icon rasterizer dimensions must be positive ({width}x{height}).",
        )
    normalized_svg = ensure_svg_xml_prolog(svg_text)
    b64_payload = base64.b64encode(normalized_svg.encode("utf-8")).decode("ascii")
    return (
        "<!doctype html>\n"
        "<html>\n"
        "<head>\n"
        '<meta charset="utf-8">\n'
        "<style>\n"
        f"html, body {{ margin: 0; padding: 0; width: {width}px; height: {height}px; overflow: hidden; background: transparent; }}\n"
        f"img {{ display: block; width: {width}px; height: {height}px; }}\n"
        "</style>\n"
        "</head>\n"
        f'<body><img src="data:image/svg+xml;base64,{b64_payload}" alt=""/></body>\n'
        "</html>\n"
    )


def inline_and_namespace_svg_slot(
    slot_svg_text: str,
    instance_prefix: str,
    *,
    x: float | str | None = None,
    y: float | str | None = None,
    width: float | str | None = None,
    height: float | str | None = None,
) -> StdET.Element:
    """Parse an icon SVG, verify safety, and namespace all internal IDs and #fragment refs."""
    if not re.match(r"^[A-Za-z_][A-Za-z0-9_.-]*$", instance_prefix):
        raise SvgPortabilityError(
            "INVALID_INSTANCE_PREFIX",
            f"Invalid SVG instance prefix '{instance_prefix}'.",
        )

    if "<!DOCTYPE" in slot_svg_text.upper() or "<!ENTITY" in slot_svg_text.upper():
        raise SvgPortabilityError(
            "SVG_DOCTYPE_OR_ENTITY_FORBIDDEN",
            "Icon SVG must not contain DOCTYPE or ENTITY declarations.",
        )

    try:
        root = DefusedET.fromstring(slot_svg_text)
    except Exception as exc:  # noqa: BLE001
        raise SvgPortabilityError(
            "SVG_XML_INVALID",
            f"Failed to parse icon SVG XML safely: {exc}",
        ) from exc

    id_map: dict[str, str] = {}
    for elem in root.iter():
        tag_name = _local_name(elem.tag)
        if tag_name in _DISALLOWED_TAGS:
            raise SvgPortabilityError(
                "SVG_FORBIDDEN_ELEMENT",
                f"Disallowed SVG element '<{tag_name}>' inside icon slot.",
            )
        raw_id = elem.attrib.get("id")
        if raw_id:
            if raw_id in id_map:
                raise SvgPortabilityError(
                    "DUPLICATE_SVG_ID",
                    f"Duplicate id '{raw_id}' inside icon SVG before namespacing.",
                )
            id_map[raw_id] = f"{instance_prefix}__{raw_id}"

    for elem in root.iter():
        updated_attrib: dict[str, str] = {}
        for attr_key, attr_val in list(elem.attrib.items()):
            local_attr = _attr_local_name(attr_key)
            if local_attr.startswith("on"):
                raise SvgPortabilityError(
                    "SVG_EVENT_ATTRIBUTE_FORBIDDEN",
                    f"Disallowed inline event attribute '{attr_key}' in icon SVG.",
                )
            if attr_key == "id" and attr_val in id_map:
                updated_attrib[attr_key] = id_map[attr_val]
                continue
            if local_attr in {"href", "src"}:
                stripped = _decode_css_escapes(attr_val).strip()
                if "\\" in attr_val or not stripped.startswith("#") or len(stripped) < 2:
                    raise SvgPortabilityError(
                        "SVG_EXTERNAL_REFERENCE_FORBIDDEN",
                        f"External or non-fragment reference '{attr_val.strip()}' is forbidden in icon SVG.",
                    )
                old_target = stripped[1:]
                updated_attrib[attr_key] = f"#{id_map.get(old_target, old_target)}"
                continue
            if local_attr == "style" or local_attr in _PRESENTATION_URL_ATTRS:
                updated_attrib[attr_key] = _rewrite_url_references(attr_val, id_map)
                continue
            updated_attrib[attr_key] = attr_val
        elem.attrib.clear()
        elem.attrib.update(updated_attrib)

    group = StdET.Element(f"{{{SVG_NS}}}g", {"id": f"{instance_prefix}__root"})
    view_box = root.attrib.get("viewBox")
    if view_box:
        group.set("data-icon-viewbox", view_box)
    if x is not None and y is not None and width is not None and height is not None:
        pos_x = _parse_svg_length(str(x))
        pos_y = _parse_svg_length(str(y))
        slot_w = _parse_svg_length(str(width), default=18.0)
        slot_h = _parse_svg_length(str(height), default=18.0)
        if slot_w <= 0 or slot_h <= 0:
            raise SvgPortabilityError(
                "SVG_ICON_DIMENSIONS_INVALID",
                f"Icon slot for '{instance_prefix}' has non-positive dimensions ({slot_w}x{slot_h}).",
            )
        min_x, min_y, vb_w, vb_h = _parse_viewbox_dimensions(view_box)
        scale_x = round(slot_w / vb_w, 6)
        scale_y = round(slot_h / vb_h, 6)
        trans_x = round(pos_x - (min_x * scale_x), 4)
        trans_y = round(pos_y - (min_y * scale_y), 4)
        group.set("transform", f"translate({trans_x},{trans_y}) scale({scale_x},{scale_y})")
        group.set("data-slot-x", f"{round(pos_x, 4)}")
        group.set("data-slot-y", f"{round(pos_y, 4)}")
        group.set("data-slot-width", f"{round(slot_w, 4)}")
        group.set("data-slot-height", f"{round(slot_h, 4)}")
    for child in list(root):
        group.append(child)
    return group


def verify_standalone_svg(svg_text: str) -> dict[str, Any]:
    """Validate that an SVG is standalone, sanitized, and free of duplicate IDs or external refs."""
    upper_head = svg_text[:4096].upper()
    if "<!DOCTYPE" in upper_head or "<!ENTITY" in upper_head:
        raise SvgPortabilityError(
            "SVG_DOCTYPE_OR_ENTITY_FORBIDDEN",
            "Standalone SVG must not contain DOCTYPE or ENTITY declarations.",
        )

    try:
        root = DefusedET.fromstring(svg_text)
    except Exception as exc:  # noqa: BLE001
        raise SvgPortabilityError(
            "SVG_XML_INVALID",
            f"Standalone SVG is not well-formed XML: {exc}",
        ) from exc

    if _local_name(root.tag) != "svg":
        raise SvgPortabilityError(
            "SVG_ROOT_INVALID",
            f"Expected '<svg>' root element, found '{root.tag}'.",
        )

    seen_ids: set[str] = set()
    referenced_ids: list[str] = []
    element_count = 0

    for elem in root.iter():
        element_count += 1
        tag_name = _local_name(elem.tag)
        if tag_name in _DISALLOWED_TAGS:
            raise SvgPortabilityError(
                "SVG_FORBIDDEN_ELEMENT",
                f"Standalone SVG contains forbidden element '<{tag_name}>'.",
            )
        if tag_name == "image":
            raise SvgPortabilityError(
                "SVG_EXTERNAL_IMAGE_ELEMENT_FORBIDDEN",
                "Standalone SVG must inline vector icons instead of using '<image>' elements.",
            )

        elem_id = elem.attrib.get("id")
        if elem_id is not None:
            if not elem_id.strip():
                raise SvgPortabilityError("SVG_EMPTY_ID", "SVG element has an empty id attribute.")
            if elem_id in seen_ids:
                raise SvgPortabilityError(
                    "DUPLICATE_SVG_ID",
                    f"Standalone SVG contains duplicate id '{elem_id}'.",
                )
            seen_ids.add(elem_id)

        for attr_key, attr_val in elem.attrib.items():
            local_attr = _attr_local_name(attr_key)
            if local_attr.startswith("on"):
                raise SvgPortabilityError(
                    "SVG_EVENT_ATTRIBUTE_FORBIDDEN",
                    f"Standalone SVG contains forbidden event handler attribute '{attr_key}'.",
                )
            if local_attr in {"href", "src"}:
                target = _decode_css_escapes(attr_val).strip()
                if "\\" in attr_val or not target.startswith("#") or len(target) < 2:
                    raise SvgPortabilityError(
                        "SVG_EXTERNAL_REFERENCE_FORBIDDEN",
                        f"Standalone SVG contains non-local reference '{attr_val.strip()}' in '{attr_key}'.",
                    )
                referenced_ids.append(target[1:])
            if local_attr == "style" or local_attr in _PRESENTATION_URL_ATTRS:
                fragment_refs = _validate_and_extract_css_urls(
                    attr_val,
                    context_label=f"Standalone SVG attribute '{attr_key}'",
                )
                referenced_ids.extend(fragment_refs)

    missing_targets = sorted({ref for ref in referenced_ids if ref not in seen_ids})
    if missing_targets:
        raise SvgPortabilityError(
            "SVG_BROKEN_FRAGMENT_REFERENCE",
            f"Standalone SVG references missing fragment IDs: {', '.join(missing_targets)}.",
        )

    return {
        "element_count": element_count,
        "id_count": len(seen_ids),
        "fragment_reference_count": len(referenced_ids),
    }


def normalize_png_bytes(png_bytes: bytes) -> bytes:
    """Strip non-deterministic metadata chunks (tIME, tEXt, zTXt, iTXt) from a PNG byte stream."""
    if not png_bytes.startswith(_PNG_SIGNATURE):
        raise PngIntegrityError("PNG_SIGNATURE_INVALID", "Byte stream does not start with PNG signature.")

    out = bytearray(_PNG_SIGNATURE)
    offset = len(_PNG_SIGNATURE)
    total_len = len(png_bytes)

    while offset + 8 <= total_len:
        length = struct.unpack(">I", png_bytes[offset : offset + 4])[0]
        chunk_type = png_bytes[offset + 4 : offset + 8]
        chunk_end = offset + 8 + length + 4
        if chunk_end > total_len:
            raise PngIntegrityError("PNG_CHUNK_TRUNCATED", "PNG chunk extends past end of file.")
        chunk_data = png_bytes[offset + 8 : offset + 8 + length]
        expected_crc = struct.unpack(">I", png_bytes[offset + 8 + length : chunk_end])[0]
        actual_crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
        if expected_crc != actual_crc:
            raise PngIntegrityError(
                "PNG_CRC_MISMATCH",
                f"PNG chunk '{chunk_type.decode('ascii', errors='replace')}' failed CRC verification.",
            )
        if chunk_type not in _NON_DETERMINISTIC_PNG_CHUNKS:
            out.extend(png_bytes[offset:chunk_end])
        offset = chunk_end
        if chunk_type == b"IEND":
            break

    return bytes(out)


def verify_png_bytes(png_bytes: bytes) -> tuple[int, int]:
    """Verify that PNG bytes pass chunk CRC integrity, decode cleanly, and have positive dimensions."""
    if not png_bytes.startswith(_PNG_SIGNATURE):
        raise PngIntegrityError("PNG_SIGNATURE_INVALID", "PNG file is missing the standard 8-byte PNG header.")

    normalize_png_bytes(png_bytes)

    try:
        from io import BytesIO

        with Image.open(BytesIO(png_bytes)) as img:
            img.verify()
        with Image.open(BytesIO(png_bytes)) as img2:
            img2.load()
            width, height = img2.size
    except Exception as exc:  # noqa: BLE001
        raise PngIntegrityError("PNG_DECODE_FAILED", f"Failed to decode PNG image: {exc}") from exc

    if width <= 0 or height <= 0:
        raise PngIntegrityError(
            "PNG_DIMENSIONS_INVALID",
            f"PNG image has non-positive dimensions ({width}x{height}).",
        )
    return width, height


def _reject_symlink_path(path: Path, label: str) -> Path:
    """Reject any path whose target or parent directory chain contains a symlink before resolving."""
    raw = Path(os.path.abspath(str(path)))
    for candidate in reversed([raw, *raw.parents]):
        try:
            if candidate.is_symlink():
                raise SvgPortabilityError(
                    "DIAGRAM_PATH_ESCAPE",
                    f"Refusing to access {label} '{path}': path or parent component '{candidate}' is a symlink.",
                )
        except OSError as exc:
            raise SvgPortabilityError(
                "DIAGRAM_PATH_ESCAPE",
                f"Unable to inspect path component '{candidate}' for symlinks: {exc}",
            ) from exc
    return raw.resolve()


def atomic_write_dual_outputs(
    *,
    svg_text: str,
    png_bytes: bytes,
    target_svg: Path,
    target_png: Path,
    receipt_text: str | None = None,
    target_receipt: Path | None = None,
    scratch_dir: Path | None = None,
) -> dict[str, Any]:
    """Validate SVG, PNG, and optional receipt in target-filesystem staging and atomically publish all targets with full rollback."""
    target_svg = _reject_symlink_path(target_svg, "target_svg")
    target_png = _reject_symlink_path(target_png, "target_png")
    if target_receipt is not None:
        target_receipt = _reject_symlink_path(target_receipt, "target_receipt")
    if scratch_dir is not None:
        scratch_dir = _reject_symlink_path(scratch_dir, "scratch_dir")

    normalized_svg = svg_text.replace("\r\n", "\n").replace("\r", "\n")
    if not normalized_svg.endswith("\n"):
        normalized_svg += "\n"
    svg_stats = verify_standalone_svg(normalized_svg)
    normalized_png = normalize_png_bytes(png_bytes)
    width, height = verify_png_bytes(normalized_png)

    if (receipt_text is None) != (target_receipt is None):
        raise ValueError("receipt_text and target_receipt must both be provided or both omitted.")

    normalized_receipt_bytes: bytes | None = None
    if receipt_text is not None:
        normalized_receipt = receipt_text.replace("\r\n", "\n").replace("\r", "\n")
        if not normalized_receipt.endswith("\n"):
            normalized_receipt += "\n"
        normalized_receipt_bytes = normalized_receipt.encode("utf-8")

    target_svg.parent.mkdir(parents=True, exist_ok=True)
    target_png.parent.mkdir(parents=True, exist_ok=True)

    publication_plan: list[tuple[Path, bytes, str]] = [
        (target_svg, normalized_svg.encode("utf-8"), ".svg"),
        (target_png, normalized_png, ".png"),
    ]
    if target_receipt is not None and normalized_receipt_bytes is not None:
        target_receipt.parent.mkdir(parents=True, exist_ok=True)
        publication_plan.append((target_receipt, normalized_receipt_bytes, ".render.json"))

    if scratch_dir is not None:
        scratch_dir.mkdir(parents=True, exist_ok=True)

    staged_files: list[tuple[Path, Path, Path | None, bytes | None]] = []
    published_entries: list[tuple[Path, Path | None, bytes | None]] = []

    try:
        for target_path, payload, suffix in publication_plan:
            if target_path.is_symlink():
                raise SvgPortabilityError(
                    "DIAGRAM_PATH_ESCAPE",
                    f"Refusing to overwrite symlink target '{target_path}'.",
                )
            # Stage on the target's parent directory to guarantee same-filesystem atomic os.replace
            stage_dir = target_path.parent
            tmp_fd, tmp_name = tempfile.mkstemp(prefix=".tmp-diagram-", suffix=suffix, dir=str(stage_dir))
            tmp_path = Path(tmp_name)
            with os.fdopen(tmp_fd, "wb") as handle:
                handle.write(payload)

            prior_bytes: bytes | None = None
            backup_path: Path | None = None
            if target_path.exists():
                if target_path.is_symlink():
                    raise SvgPortabilityError(
                        "DIAGRAM_PATH_ESCAPE",
                        f"Refusing to back up or overwrite symlink target '{target_path}'.",
                    )
                prior_bytes = target_path.read_bytes()
                bak_fd, bak_name = tempfile.mkstemp(prefix=".bak-diagram-", suffix=suffix, dir=str(stage_dir))
                backup_path = Path(bak_name)
                with os.fdopen(bak_fd, "wb") as bak_handle:
                    bak_handle.write(prior_bytes)

            staged_files.append((tmp_path, target_path, backup_path, prior_bytes))

        for tmp_path, target_path, backup_path, prior_bytes in staged_files:
            if target_path.is_symlink():
                raise SvgPortabilityError(
                    "DIAGRAM_PATH_ESCAPE",
                    f"Refusing to replace symlink target '{target_path}'.",
                )
            os.replace(str(tmp_path), str(target_path))
            published_entries.append((target_path, backup_path, prior_bytes))
    except Exception:
        for target_path, backup_path, prior_bytes in reversed(published_entries):
            try:
                if backup_path is not None and backup_path.exists():
                    os.replace(str(backup_path), str(target_path))
                elif prior_bytes is not None:
                    target_path.write_bytes(prior_bytes)
                elif target_path.exists():
                    target_path.unlink(missing_ok=True)
            except Exception:  # noqa: BLE001
                pass
        for tmp_path, _target_path, backup_path, _prior_bytes in staged_files:
            if tmp_path.exists():
                tmp_path.unlink(missing_ok=True)
            if backup_path is not None and backup_path.exists():
                backup_path.unlink(missing_ok=True)
        raise
    else:
        for _tmp_path, _target_path, backup_path, _prior_bytes in staged_files:
            if backup_path is not None and backup_path.exists():
                backup_path.unlink(missing_ok=True)

    result: dict[str, Any] = {
        "svg_path": str(target_svg),
        "png_path": str(target_png),
        "svg_bytes": len(normalized_svg.encode("utf-8")),
        "png_bytes": len(normalized_png),
        "png_dimensions": {"width": width, "height": height},
        "svg_stats": svg_stats,
    }
    if target_receipt is not None and normalized_receipt_bytes is not None:
        result["receipt_path"] = str(target_receipt)
        result["receipt_bytes"] = len(normalized_receipt_bytes)
    return result
