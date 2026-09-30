#!/usr/bin/env python3
"""
Nexus Figma Handoff Exporter

Creates a portable design-reference package for Codex or another coding agent:
- full Figma document JSON
- flattened node index
- page/section/frame/component manifests
- high-resolution screenshots of screen-like frames
- optional SVG/PDF exports of components and screens
- image-fill assets
- styles, components and component sets
- variables when the account/plan permits
- README and a Codex master prompt
- final ZIP archive

Authentication:
  Personal access token:
      export FIGMA_ACCESS_TOKEN="..."
      python3 figma_handoff_exporter.py --file-url "https://www.figma.com/design/..." --output ./NexusFigmaHandoff

  OAuth token:
      export FIGMA_OAUTH_TOKEN="..."
      python3 figma_handoff_exporter.py --auth-mode oauth ...

Do not pass tokens as command-line arguments: shell history may retain them.
"""

from __future__ import annotations

import argparse
import dataclasses
import hashlib
import json
import os
import re
import shutil
import sys
import time
import urllib.parse
import zipfile
from collections import defaultdict
from pathlib import Path
from typing import Any, Iterable, Iterator, Sequence

try:
    import requests
except ImportError:
    print("Missing dependency: requests. Run: python3 -m pip install requests", file=sys.stderr)
    raise SystemExit(2)


API_ROOT = "https://api.figma.com/v1"
API_HOST = "api.figma.com"
DEFAULT_BATCH_SIZE = 28
DEFAULT_MAX_DOWNLOAD_BYTES = 128 * 1024 * 1024
MAX_DOWNLOAD_REDIRECTS = 5
RETRYABLE_STATUS = {408, 429, 500, 502, 503, 504}
REDIRECT_STATUS = {301, 302, 303, 307, 308}
SUPPORTED_DOWNLOAD_CONTENT_TYPES = {
    "image/gif",
    "image/jpeg",
    "image/png",
    "image/svg+xml",
    "image/webp",
    "application/pdf",
}
SCREEN_NAME_HINTS = (
    "screen", "chat", "chats", "profile", "settings", "story", "stories",
    "contacts", "calls", "channel", "group", "search", "browser", "document",
    "privacy", "notification", "media", "viewer", "editor", "compose",
    "write bar", "sheet", "modal", "menu", "picker", "downloads", "login",
    "onboarding", "account", "devices", "appearance", "folders", "archive",
)


@dataclasses.dataclass(frozen=True)
class ExportNode:
    id: str
    name: str
    type: str
    page_id: str | None
    page_name: str | None
    parent_id: str | None
    depth: int
    width: float | None
    height: float | None
    visible: bool
    absolute_bounds: dict[str, Any] | None
    export_settings: list[dict[str, Any]]
    component_id: str | None
    is_screen_candidate: bool


class FigmaAPIError(RuntimeError):
    pass


def _redacted_url(value: str) -> str:
    """Return an origin-only diagnostic that never exposes signed URL data."""
    try:
        parsed = urllib.parse.urlsplit(value)
        host = (parsed.hostname or "invalid-host").lower()
        port = parsed.port
    except (TypeError, ValueError):
        return "<redacted-url>"
    suffix = f":{port}" if port not in (None, 443) else ""
    return f"{parsed.scheme.lower()}://{host}{suffix}/<redacted>"


def _validated_api_url(path: str) -> str:
    if path.startswith("/"):
        value = f"{API_ROOT}{path}"
    else:
        value = path

    try:
        parsed = urllib.parse.urlsplit(value)
        port = parsed.port
    except (TypeError, ValueError):
        raise FigmaAPIError("Refused malformed Figma API URL") from None

    if (
        parsed.scheme.lower() != "https"
        or (parsed.hostname or "").lower() != API_HOST
        or port not in (None, 443)
        or parsed.username is not None
        or parsed.password is not None
        or parsed.fragment
        or not (parsed.path == "/v1" or parsed.path.startswith("/v1/"))
    ):
        raise FigmaAPIError(
            "Refused Figma API request outside exact https://api.figma.com/v1"
        )
    return urllib.parse.urlunsplit(parsed)


def _is_allowed_asset_host(host: str) -> bool:
    normalized = host.lower().rstrip(".")
    if normalized == "figma.com" or normalized.endswith(".figma.com"):
        return True
    if (
        normalized == "figmausercontent.com"
        or normalized.endswith(".figmausercontent.com")
    ):
        return True
    # Figma's rendered-image endpoint also uses this dedicated AWS bucket.
    return bool(
        re.fullmatch(
            r"figma-alpha-api\.s3(?:[.-][a-z0-9-]+)?\.amazonaws\.com",
            normalized,
        )
    )


def _validated_asset_url(value: str) -> str:
    try:
        parsed = urllib.parse.urlsplit(value)
        port = parsed.port
    except (TypeError, ValueError):
        raise FigmaAPIError("Refused malformed Figma asset URL") from None

    host = (parsed.hostname or "").lower().rstrip(".")
    if (
        parsed.scheme.lower() != "https"
        or not host
        or port not in (None, 443)
        or parsed.username is not None
        or parsed.password is not None
        or parsed.fragment
        or not _is_allowed_asset_host(host)
    ):
        raise FigmaAPIError(
            "Refused asset URL outside the approved HTTPS Figma delivery hosts"
        )
    return urllib.parse.urlunsplit(parsed)


def _normalized_content_type(value: str | None) -> str:
    return (value or "").split(";", 1)[0].strip().lower()


def _allowed_content_types_for(destination: Path) -> set[str]:
    suffix = destination.suffix.lower()
    expected = {
        ".gif": {"image/gif"},
        ".jpg": {"image/jpeg"},
        ".jpeg": {"image/jpeg"},
        ".png": {"image/png"},
        ".svg": {"image/svg+xml"},
        ".webp": {"image/webp"},
        ".pdf": {"application/pdf"},
        ".bin": SUPPORTED_DOWNLOAD_CONTENT_TYPES,
    }
    return expected.get(suffix, set())


def _content_has_expected_signature(
    prefix: bytes,
    content_type: str,
) -> bool:
    if content_type == "image/png":
        return prefix.startswith(b"\x89PNG\r\n\x1a\n")
    if content_type == "image/jpeg":
        return prefix.startswith(b"\xff\xd8\xff")
    if content_type == "image/gif":
        return prefix.startswith((b"GIF87a", b"GIF89a"))
    if content_type == "image/webp":
        return (
            len(prefix) >= 12
            and prefix.startswith(b"RIFF")
            and prefix[8:12] == b"WEBP"
        )
    if content_type == "application/pdf":
        return prefix.startswith(b"%PDF-")
    if content_type == "image/svg+xml":
        normalized = prefix.lstrip(b"\xef\xbb\xbf\x00\t\r\n ").lower()
        return b"<svg" in normalized[:1024]
    return False


class _NoAmbientAuthentication(requests.auth.AuthBase):
    """Disable requests' implicit netrc authentication for an isolated session."""

    def __call__(
        self,
        request: requests.PreparedRequest,
    ) -> requests.PreparedRequest:
        return request


class _StripAuthentication(requests.auth.AuthBase):
    """Make the asset session credential-free even if callers mutate headers."""

    def __call__(
        self,
        request: requests.PreparedRequest,
    ) -> requests.PreparedRequest:
        request.headers.pop("Authorization", None)
        request.headers.pop("X-Figma-Token", None)
        request.headers.pop("Cookie", None)
        return request


class FigmaClient:
    def __init__(
        self,
        token: str,
        auth_mode: str = "pat",
        timeout: int = 90,
        max_retries: int = 7,
        max_download_bytes: int = DEFAULT_MAX_DOWNLOAD_BYTES,
    ) -> None:
        self.api_session = requests.Session()
        self.download_session = requests.Session()
        self.timeout = timeout
        self.max_retries = max_retries
        self.max_download_bytes = max(1, max_download_bytes)

        if auth_mode == "oauth":
            self._api_auth_headers = {"Authorization": f"Bearer {token}"}
        else:
            self._api_auth_headers = {"X-Figma-Token": token}

        self.api_session.headers.update(
            {
                "User-Agent": "Nexus-Figma-Handoff-Exporter/1.0",
                "Accept": "application/json",
            }
        )
        self.download_session.headers.update(
            {
                "User-Agent": "Nexus-Figma-Handoff-Exporter/1.0",
            }
        )
        # Truthy explicit auth objects keep requests from consulting ~/.netrc.
        # The API token is still supplied only by request_json after exact-origin
        # validation; the download auth object strips any accidental credential.
        self.api_session.auth = _NoAmbientAuthentication()
        self.download_session.auth = _StripAuthentication()

    def request_json(
        self,
        method: str,
        path: str,
        *,
        params: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        url = _validated_api_url(path)
        diagnostic_url = _redacted_url(url)
        backoff = 1.0

        for attempt in range(1, self.max_retries + 1):
            try:
                self.api_session.cookies.clear()
                response = self.api_session.request(
                    method,
                    url,
                    params=params,
                    timeout=self.timeout,
                    headers=self._api_auth_headers,
                    allow_redirects=False,
                )
            except requests.RequestException as exc:
                if attempt < self.max_retries:
                    print(
                        f"[retry {attempt}/{self.max_retries}] "
                        f"{type(exc).__name__} {diagnostic_url}; "
                        f"sleeping {backoff:.1f}s",
                        file=sys.stderr,
                    )
                    time.sleep(backoff)
                    backoff = min(backoff * 2, 45)
                    continue
                raise FigmaAPIError(
                    "Figma request timed out after "
                    f"{self.max_retries} attempts for {diagnostic_url}"
                ) from None
            finally:
                self.api_session.cookies.clear()

            if response.status_code in REDIRECT_STATUS:
                raise FigmaAPIError(
                    "Figma API redirect refused so authentication cannot cross origins"
                )

            if response.status_code < 400:
                content_type = _normalized_content_type(
                    response.headers.get("content-type")
                )
                if not (
                    content_type == "application/json"
                    or content_type.endswith("+json")
                ):
                    raise FigmaAPIError(
                        "Expected JSON from Figma API; received an unsupported "
                        f"content type for {diagnostic_url}"
                    )
                try:
                    return response.json()
                except ValueError:
                    raise FigmaAPIError(
                        f"Figma API returned malformed JSON for {diagnostic_url}"
                    ) from None

            if response.status_code in RETRYABLE_STATUS and attempt < self.max_retries:
                retry_after = response.headers.get("Retry-After")
                if retry_after:
                    try:
                        requested_retry_after = float(retry_after)
                    except ValueError:
                        requested_retry_after = backoff
                else:
                    requested_retry_after = backoff

                if response.status_code == 429 and requested_retry_after > 45:
                    raise FigmaAPIError(
                        "Figma rate limit window is not suitable for an inline retry; "
                        f"Retry-After={requested_retry_after:.0f}s for {diagnostic_url}"
                    )

                sleep_for = min(45, max(backoff, requested_retry_after))

                print(
                    f"[retry {attempt}/{self.max_retries}] "
                    f"{response.status_code} {diagnostic_url}; "
                    f"sleeping {sleep_for:.1f}s",
                    file=sys.stderr,
                )
                time.sleep(sleep_for)
                backoff = min(backoff * 2, 45)
                continue

            is_render_timeout = "render timeout" in response.text[:2048].lower()
            reason = " (Render timeout reported by Figma)" if is_render_timeout else ""
            raise FigmaAPIError(
                f"Figma API error {response.status_code} for {diagnostic_url}{reason}"
            )

        raise FigmaAPIError(f"Request failed after retries: {diagnostic_url}")

    def download(self, url: str, destination: Path) -> None:
        current_url = _validated_asset_url(url)
        destination.parent.mkdir(parents=True, exist_ok=True)
        temp = destination.with_suffix(destination.suffix + ".part")
        backoff = 1.0
        diagnostic_url = _redacted_url(current_url)

        for attempt in range(1, self.max_retries + 1):
            redirected_url = current_url
            retry_request = False
            try:
                for redirect_index in range(MAX_DOWNLOAD_REDIRECTS + 1):
                    redirected_url = _validated_asset_url(redirected_url)
                    self.download_session.cookies.clear()
                    with self.download_session.get(
                        redirected_url,
                        stream=True,
                        timeout=self.timeout,
                        allow_redirects=False,
                        headers={"Accept": ", ".join(
                            sorted(_allowed_content_types_for(destination))
                        )},
                    ) as response:
                        self.download_session.cookies.clear()
                        if response.status_code in REDIRECT_STATUS:
                            location = response.headers.get("Location")
                            if not location:
                                raise FigmaAPIError(
                                    "Figma asset redirect omitted its destination"
                                )
                            if redirect_index >= MAX_DOWNLOAD_REDIRECTS:
                                raise FigmaAPIError(
                                    "Figma asset exceeded the redirect limit"
                                )
                            redirected_url = urllib.parse.urljoin(
                                redirected_url,
                                location,
                            )
                            _validated_asset_url(redirected_url)
                            continue

                        if (
                            response.status_code in RETRYABLE_STATUS
                            and attempt < self.max_retries
                        ):
                            retry_request = True
                            break

                        if response.status_code >= 400:
                            raise FigmaAPIError(
                                f"Download error {response.status_code} for "
                                f"{diagnostic_url}"
                            )

                        content_type = _normalized_content_type(
                            response.headers.get("content-type")
                        )
                        allowed_types = _allowed_content_types_for(destination)
                        if content_type not in allowed_types:
                            raise FigmaAPIError(
                                "Figma asset returned an unsupported content type"
                            )

                        content_length = response.headers.get("content-length")
                        if content_length:
                            try:
                                declared_size = int(content_length)
                            except ValueError:
                                declared_size = -1
                            if declared_size > self.max_download_bytes:
                                raise FigmaAPIError(
                                    "Figma asset exceeds the configured size limit"
                                )

                        received = 0
                        prefix = bytearray()
                        with temp.open("wb") as output:
                            for chunk in response.iter_content(
                                chunk_size=1024 * 1024
                            ):
                                if not chunk:
                                    continue
                                received += len(chunk)
                                if received > self.max_download_bytes:
                                    raise FigmaAPIError(
                                        "Figma asset exceeds the configured size limit"
                                    )
                                if len(prefix) < 1024:
                                    prefix.extend(chunk[: 1024 - len(prefix)])
                                output.write(chunk)

                        if not _content_has_expected_signature(
                            bytes(prefix),
                            content_type,
                        ):
                            raise FigmaAPIError(
                                "Figma asset content does not match its declared type"
                            )
                        temp.replace(destination)
                        return

                if retry_request:
                    time.sleep(backoff)
                    backoff = min(backoff * 2, 45)
                    continue
            except requests.RequestException as exc:
                if attempt < self.max_retries:
                    print(
                        f"[retry {attempt}/{self.max_retries}] "
                        f"{type(exc).__name__} {diagnostic_url}; "
                        f"sleeping {backoff:.1f}s",
                        file=sys.stderr,
                    )
                    time.sleep(backoff)
                    backoff = min(backoff * 2, 45)
                    continue
                raise FigmaAPIError(
                    "Figma asset request failed after "
                    f"{self.max_retries} attempts for {diagnostic_url}"
                ) from None
            finally:
                self.download_session.cookies.clear()
                if temp.exists():
                    temp.unlink()

        raise FigmaAPIError(
            f"Download failed after retries: {diagnostic_url}"
        )


def parse_file_key(value: str) -> str:
    if re.fullmatch(r"[A-Za-z0-9_-]+", value) and "/" not in value:
        return value

    parsed = urllib.parse.urlparse(value)
    match = re.search(r"/(?:design|file)/([^/]+)/", parsed.path)
    if not match:
        raise ValueError(
            "Could not parse Figma file key. Pass a design URL or a raw file key."
        )
    return match.group(1)


def slugify(value: str, *, fallback: str = "unnamed", limit: int = 110) -> str:
    value = value.strip().replace(":", "-")
    value = re.sub(r"[^\w\-. ()\[\]]+", "_", value, flags=re.UNICODE)
    value = re.sub(r"\s+", " ", value).strip(" ._")
    if not value:
        value = fallback
    return value[:limit]


def write_json(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(value, ensure_ascii=False, indent=2, sort_keys=False),
        encoding="utf-8",
    )


def chunks(items: Sequence[str], size: int) -> Iterator[list[str]]:
    for index in range(0, len(items), size):
        yield list(items[index : index + size])


def node_dimensions(node: dict[str, Any]) -> tuple[float | None, float | None]:
    box = node.get("absoluteBoundingBox") or node.get("absoluteRenderBounds")
    if not isinstance(box, dict):
        return None, None
    width = box.get("width")
    height = box.get("height")
    return (
        float(width) if isinstance(width, (int, float)) else None,
        float(height) if isinstance(height, (int, float)) else None,
    )


def looks_like_screen(
    node: dict[str, Any],
    *,
    depth: int,
    min_width: float,
    min_height: float,
    max_depth: int,
) -> bool:
    if node.get("type") != "FRAME":
        return False
    if node.get("visible") is False:
        return False

    width, height = node_dimensions(node)
    if width is None or height is None:
        return False

    name = str(node.get("name", "")).lower()
    size_match = width >= min_width and height >= min_height
    hinted = any(hint in name for hint in SCREEN_NAME_HINTS)

    # Large phone/tablet frames and top-level product frames.
    return (size_match and depth <= max_depth) or (
        hinted and width >= min_width * 0.75 and height >= min_height * 0.70
    )


def flatten_document(
    document: dict[str, Any],
    *,
    min_screen_width: float,
    min_screen_height: float,
    screen_max_depth: int,
) -> tuple[list[ExportNode], list[dict[str, Any]], dict[str, list[str]]]:
    nodes: list[ExportNode] = []
    pages: list[dict[str, Any]] = []
    children_by_parent: dict[str, list[str]] = defaultdict(list)

    def visit(
        node: dict[str, Any],
        *,
        page_id: str | None,
        page_name: str | None,
        parent_id: str | None,
        depth: int,
    ) -> None:
        current_page_id = page_id
        current_page_name = page_name

        if node.get("type") == "CANVAS":
            current_page_id = str(node.get("id"))
            current_page_name = str(node.get("name"))
            pages.append(
                {
                    "id": current_page_id,
                    "name": current_page_name,
                    "childCount": len(node.get("children") or []),
                }
            )

        node_id = str(node.get("id"))
        width, height = node_dimensions(node)
        candidate = looks_like_screen(
            node,
            depth=depth,
            min_width=min_screen_width,
            min_height=min_screen_height,
            max_depth=screen_max_depth,
        )

        nodes.append(
            ExportNode(
                id=node_id,
                name=str(node.get("name", "")),
                type=str(node.get("type", "")),
                page_id=current_page_id,
                page_name=current_page_name,
                parent_id=parent_id,
                depth=depth,
                width=width,
                height=height,
                visible=node.get("visible") is not False,
                absolute_bounds=node.get("absoluteBoundingBox")
                or node.get("absoluteRenderBounds"),
                export_settings=list(node.get("exportSettings") or []),
                component_id=node.get("componentId"),
                is_screen_candidate=candidate,
            )
        )

        if parent_id:
            children_by_parent[parent_id].append(node_id)

        for child in node.get("children") or []:
            if isinstance(child, dict):
                visit(
                    child,
                    page_id=current_page_id,
                    page_name=current_page_name,
                    parent_id=node_id,
                    depth=depth + 1,
                )

    visit(
        document,
        page_id=None,
        page_name=None,
        parent_id=None,
        depth=0,
    )
    return nodes, pages, dict(children_by_parent)


def node_to_dict(node: ExportNode) -> dict[str, Any]:
    return dataclasses.asdict(node)


def choose_export_nodes(
    nodes: list[ExportNode],
    *,
    export_components: bool,
    export_component_sets: bool,
    export_sections: bool,
    export_all_large_frames: bool,
) -> dict[str, list[ExportNode]]:
    result: dict[str, list[ExportNode]] = {
        "screens": [],
        "components": [],
        "component_sets": [],
        "sections": [],
    }
    seen: set[str] = set()

    for node in nodes:
        if node.is_screen_candidate:
            result["screens"].append(node)
            seen.add(node.id)

        if export_components and node.type == "COMPONENT":
            result["components"].append(node)

        if export_component_sets and node.type == "COMPONENT_SET":
            result["component_sets"].append(node)

        if export_sections and node.type == "SECTION":
            result["sections"].append(node)

        if (
            export_all_large_frames
            and node.type == "FRAME"
            and node.visible
            and node.width
            and node.height
            and node.width >= 250
            and node.height >= 250
            and node.id not in seen
        ):
            result["screens"].append(node)
            seen.add(node.id)

    for key in result:
        result[key].sort(
            key=lambda item: (
                item.page_name or "",
                item.depth,
                item.name,
                item.id,
            )
        )
    return result


def build_export_filename(node: ExportNode, extension: str) -> str:
    page = slugify(node.page_name or "No Page", fallback="No Page")
    name = slugify(node.name, fallback=node.id.replace(":", "-"))
    node_id = node.id.replace(":", "-")
    return f"{page}__{name}__{node_id}.{extension}"


def render_nodes(
    client: FigmaClient,
    *,
    file_key: str,
    nodes: list[ExportNode],
    output_dir: Path,
    image_format: str,
    scale: float,
    batch_size: int,
    pause_between_batches: float,
) -> dict[str, dict[str, Any]]:
    if not nodes:
        return {}

    node_by_id = {node.id: node for node in nodes}
    manifest: dict[str, dict[str, Any]] = {}
    ids: list[str] = []

    for node_id, node in node_by_id.items():
        filename = build_export_filename(node, image_format)
        destination = output_dir / filename
        if destination.is_file() and destination.stat().st_size > 0:
            manifest[node_id] = {
                "status": "ok",
                "name": node.name,
                "page": node.page_name,
                "type": node.type,
                "path": str(destination.relative_to(output_dir.parent.parent)),
                "width": node.width,
                "height": node.height,
                "scale": scale,
                "format": image_format,
                "reused": True,
            }
        else:
            ids.append(node_id)

    if not ids:
        return manifest

    def render_batch(node_ids: list[str]) -> None:
        try:
            payload = client.request_json(
                "GET",
                f"/images/{file_key}",
                params={
                    "ids": ",".join(node_ids),
                    "format": image_format,
                    "scale": scale,
                    "svg_outline_text": "true",
                },
            )
        except FigmaAPIError as exc:
            error = str(exc)
            if "Render timeout" not in error and "request timed out" not in error:
                raise

            if len(node_ids) > 1:
                midpoint = max(1, len(node_ids) // 2)
                print(
                    f"Render timeout for {len(node_ids)} nodes; "
                    f"splitting into {midpoint} and {len(node_ids) - midpoint}."
                )
                render_batch(node_ids[:midpoint])
                render_batch(node_ids[midpoint:])
                return

            node_id = node_ids[0]
            node = node_by_id[node_id]
            manifest[node_id] = {
                "status": "render_timeout",
                "name": node.name,
                "page": node.page_name,
                "error": "Figma could not render this node at the requested scale.",
            }
            print(f"Skipping render-timeout node {node_id}: {node.name}")
            return

        image_map = payload.get("images") or {}

        for node_id in node_ids:
            node = node_by_id[node_id]
            url = image_map.get(node_id)
            if not url:
                manifest[node_id] = {
                    "status": "render_failed",
                    "name": node.name,
                    "page": node.page_name,
                }
                continue

            filename = build_export_filename(node, image_format)
            destination = output_dir / filename
            try:
                client.download(url, destination)
            except Exception as exc:
                manifest[node_id] = {
                    "status": "download_failed",
                    "name": node.name,
                    "page": node.page_name,
                    "error": str(exc),
                }
                continue

            manifest[node_id] = {
                "status": "ok",
                "name": node.name,
                "page": node.page_name,
                "type": node.type,
                "path": str(destination.relative_to(output_dir.parent.parent)),
                "width": node.width,
                "height": node.height,
                "scale": scale,
                "format": image_format,
            }

    for batch_index, node_ids in enumerate(chunks(ids, batch_size), start=1):
        print(
            f"Rendering {image_format.upper()} batch {batch_index}: "
            f"{len(node_ids)} nodes"
        )
        render_batch(node_ids)

        if pause_between_batches > 0:
            time.sleep(pause_between_batches)

    return manifest


def download_image_fills(
    client: FigmaClient,
    *,
    file_key: str,
    output_dir: Path,
) -> dict[str, Any]:
    try:
        payload = client.request_json("GET", f"/files/{file_key}/images")
    except FigmaAPIError as exc:
        return {"status": "unavailable", "error": str(exc), "items": {}}

    image_map = payload.get("images") or {}
    result: dict[str, Any] = {}

    for index, (image_ref, url) in enumerate(image_map.items(), start=1):
        if not url:
            result[image_ref] = {"status": "missing_url"}
            continue

        parsed = urllib.parse.urlparse(url)
        suffix = Path(parsed.path).suffix.lower()
        if suffix not in {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg"}:
            suffix = ".bin"

        short_hash = hashlib.sha256(image_ref.encode("utf-8")).hexdigest()[:16]
        filename = f"{index:05d}_{short_hash}{suffix}"
        destination = output_dir / filename

        try:
            client.download(url, destination)
            result[image_ref] = {
                "status": "ok",
                "path": str(destination.relative_to(output_dir.parent.parent)),
            }
        except Exception as exc:
            result[image_ref] = {
                "status": "download_failed",
                "error": str(exc),
            }

    return {"status": "ok", "count": len(result), "items": result}


def try_export_variables(
    client: FigmaClient,
    *,
    file_key: str,
) -> dict[str, Any]:
    try:
        return client.request_json("GET", f"/files/{file_key}/variables/local")
    except FigmaAPIError as exc:
        return {
            "status": "unavailable",
            "reason": (
                "The Variables REST API may require an eligible Enterprise plan. "
                "Use Figma MCP get_variable_defs or a local Figma plugin as fallback."
            ),
            "error": str(exc),
        }


def make_readme(file_key: str, file_name: str) -> str:
    return f"""# Nexus Figma Design Handoff

Figma file: **{file_name}**  
File key: `{file_key}`

This directory is an offline reference package for Codex. It is not a replacement
for Figma MCP, but it gives the coding agent substantially more information than
a folder of screenshots.

## Contents

- `raw/file.json` — complete Figma document tree returned by the REST API.
- `raw/components.json` — component metadata.
- `raw/componentSets.json` — component-set metadata.
- `raw/styles.json` — styles referenced by the file.
- `raw/variables.json` — variables when the current account permits API access.
- `index/nodes.json` — flattened node index with page, size, parent and depth.
- `index/pages.json` — top-level Figma pages.
- `index/children-by-parent.json` — structural adjacency map.
- `index/export-groups.json` — selected screen/component nodes.
- `screens/png/` — high-resolution frame renders.
- `screens/pdf/` — PDF renders when enabled.
- `components/svg/` — component exports when enabled.
- `assets/image-fills/` — raster image fills from the document.
- `manifests/export-manifest.json` — map from node IDs to exported files.
- `CODEX_MASTER_PROMPT.md` — prompt for implementing Nexus from this package.

## Critical usage rules

1. Screenshots are visual references, not UI assets.
2. Do not place screenshots behind the app and call the result implemented.
3. Use `raw/file.json` and `index/nodes.json` for geometry and hierarchy.
4. Use stable Figma node IDs in design-to-code mappings.
5. Inspect component sets and variants before creating Swift components.
6. Treat the existing Nexus backend as the source of business truth.
7. Mark missing server capabilities explicitly; do not fabricate endpoints.
8. Generate screenshot diffs for every completed screen.
9. Replace Telegram branding with Nexus branding while preserving layout.
10. Verify the Community file and asset licenses before commercial release.

## Recommended repository location

Commit or copy the unpacked directory to:

`DesignReference/Figma/TelegramIOSUIKit/`

Do not commit the access token. This package contains no token.
"""


def make_codex_prompt(file_key: str, file_name: str) -> str:
    return f"""# MASTER PROMPT: implement Nexus from the offline Figma handoff

You are a lead iOS architect, senior Swift 6 engineer, UIKit/SwiftUI specialist,
performance engineer, design-system engineer and backend-integration engineer.

The repository contains a Figma handoff at:

`DesignReference/Figma/TelegramIOSUIKit/`

Source file name: `{file_name}`  
Figma file key: `{file_key}`

Your goal is to implement the complete Nexus iOS messenger with maximum visual
parity to the Figma reference and production-grade functionality.

## Before coding

1. Read:
   - `README.md`
   - `raw/file.json`
   - `index/pages.json`
   - `index/nodes.json`
   - `index/export-groups.json`
   - `manifests/export-manifest.json`
   - `raw/components.json`
   - `raw/componentSets.json`
   - `raw/styles.json`
   - `raw/variables.json`

2. Build:
   - `docs/figma/SCREEN_MATRIX.md`
   - `docs/figma/COMPONENT_MATRIX.md`
   - `docs/figma/DESIGN_TOKEN_MAP.md`
   - `docs/figma/FIGMA_TO_SWIFT_MAP.md`
   - `docs/backend/BACKEND_CAPABILITY_MATRIX.md`
   - `docs/backend/BACKEND_GAPS.md`

3. Do not implement an entire screen as an image.
4. Do not guess values that exist in the exported JSON.
5. Do not invent backend endpoints.
6. Replace Telegram branding with Nexus branding without changing layout geometry.
7. Use screenshots as pixel-comparison references.
8. Treat hidden Figma layers and component variants as required states, not noise.
9. If the offline pack lacks details, connect Figma MCP to inspect that node.
10. Do not claim 1:1 parity without producing reference/actual/diff artifacts.

## Swift architecture

Use Swift 6. Use SwiftUI where it is accurate and efficient. Use UIKit-backed
UICollectionView/TextKit 2 for a high-performance message timeline and rich text
when benchmarks justify it. Use AVFoundation/AVKit for media, WebKit for browser
and official embeds, PDFKit/Quick Look for documents, and Metal only for justified
GPU effects.

Separate:
- View
- presentation state
- coordinator/router
- use case
- repository protocol
- production service
- mock service
- fixtures
- tests

Shared mutable resources must have explicit actor ownership.

## Existing backend

Audit the repository before creating service contracts. For each feature classify
the backend as:

- EXISTS_AND_VERIFIED
- EXISTS_BUT_INCOMPLETE
- UNKNOWN
- MISSING
- CLIENT_ONLY
- NOT_REQUIRED

For MISSING features:
- create the full client UI;
- create a protocol;
- create a production adapter that returns a real unavailable error;
- create a debug/test mock;
- create fixtures;
- protect production behind a feature flag;
- write a complete backend specification;
- never return fake success in production.

## Visual parity loop

For every screen/state:

1. Locate its Figma node in `index/nodes.json`.
2. Find the exported reference image in `manifests/export-manifest.json`.
3. Implement using shared Swift components and design tokens.
4. Launch the matching iPhone simulator.
5. Use deterministic fixtures.
6. Capture `actual.png`.
7. Produce `diff.png` and `overlay.png`.
8. Measure bounds, spacing, color and typography deltas.
9. Fix differences.
10. Mark the screen PASS only after the visual regression check passes.

Store:
- `artifacts/visual/<screen>/<state>/reference.png`
- `artifacts/visual/<screen>/<state>/actual.png`
- `artifacts/visual/<screen>/<state>/diff.png`
- `artifacts/visual/<screen>/<state>/report.json`

## Release blockers

Do not mark complete while any of these remain:
- app does not build;
- chats do not open on tap;
- swipe actions are visible by default;
- invisible overlays block touches;
- duplicate model IDs exist;
- scrolling hangs;
- production uses mocks;
- user data migration is untested;
- P0/P1 crash or hang exists;
- critical screen lacks a visual parity report.

## Final output

Produce:
- `docs/final/FIGMA_PARITY_REPORT.md`
- `docs/final/CLIENT_COMPLETION_REPORT.md`
- `docs/final/BACKEND_INTEGRATION_REPORT.md`
- `docs/final/BACKEND_GAPS_FINAL.md`
- `docs/final/BACKEND_IMPLEMENTATION_PLAN.md`
- `docs/final/PERFORMANCE_REPORT.md`
- `docs/final/ACCESSIBILITY_REPORT.md`
- `docs/final/SECURITY_REPORT.md`
- `docs/final/TEST_REPORT.md`
- `docs/final/MIGRATION_REPORT.md`
- `docs/final/RELEASE_BLOCKERS.md`

Start by auditing the handoff package, repository and backend. Continue through
implementation, tests and visual comparison. Do not stop after scaffolding.
"""


def create_zip(source_dir: Path, zip_path: Path) -> None:
    if zip_path.exists():
        zip_path.unlink()
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in source_dir.rglob("*"):
            if path.is_file() and path != zip_path:
                archive.write(path, path.relative_to(source_dir.parent))


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Export a Figma file into a portable Codex design handoff."
    )
    parser.add_argument("--file-url", help="Figma design URL")
    parser.add_argument("--file-key", help="Raw Figma file key")
    parser.add_argument(
        "--output",
        default="./NexusFigmaHandoff",
        help="Output directory",
    )
    parser.add_argument(
        "--auth-mode",
        choices=("pat", "oauth"),
        default="pat",
        help="pat uses FIGMA_ACCESS_TOKEN; oauth uses FIGMA_OAUTH_TOKEN",
    )
    parser.add_argument("--scale", type=float, default=2.0)
    parser.add_argument("--batch-size", type=int, default=DEFAULT_BATCH_SIZE)
    parser.add_argument("--pause-between-batches", type=float, default=1.2)
    parser.add_argument("--screen-min-width", type=float, default=280)
    parser.add_argument("--screen-min-height", type=float, default=500)
    parser.add_argument("--screen-max-depth", type=int, default=5)
    parser.add_argument("--export-components", action="store_true")
    parser.add_argument("--export-component-sets", action="store_true")
    parser.add_argument("--export-sections", action="store_true")
    parser.add_argument("--export-all-large-frames", action="store_true")
    parser.add_argument(
        "--screen-formats",
        default="png,pdf",
        help="Comma-separated subset of png,pdf,svg,jpg",
    )
    parser.add_argument(
        "--component-formats",
        default="svg,png",
        help="Comma-separated subset of png,pdf,svg,jpg",
    )
    parser.add_argument("--skip-image-fills", action="store_true")
    parser.add_argument("--skip-variables", action="store_true")
    parser.add_argument("--no-zip", action="store_true")
    parser.add_argument(
        "--resume-existing",
        action="store_true",
        help="Reuse output/raw/file.json and continue rendering without another GET file request.",
    )
    parser.add_argument(
        "--geometry-paths",
        action="store_true",
        help="Request vector path geometry in full file JSON (can be very large)",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()

    if not args.file_url and not args.file_key:
        print("Pass --file-url or --file-key", file=sys.stderr)
        return 2

    file_key = parse_file_key(args.file_key or args.file_url)
    token_env = "FIGMA_OAUTH_TOKEN" if args.auth_mode == "oauth" else "FIGMA_ACCESS_TOKEN"
    token = os.environ.get(token_env)

    if not token:
        print(
            f"Missing {token_env}. Export it in the shell; do not paste it into source code.",
            file=sys.stderr,
        )
        return 2

    output = Path(args.output).expanduser().resolve()
    if output.exists() and not args.resume_existing:
        backup = output.with_name(output.name + "_previous")
        if backup.exists():
            shutil.rmtree(backup)
        output.rename(backup)

    for directory in (
        output / "raw",
        output / "index",
        output / "screens" / "png",
        output / "screens" / "pdf",
        output / "screens" / "svg",
        output / "components" / "png",
        output / "components" / "svg",
        output / "components" / "pdf",
        output / "assets" / "image-fills",
        output / "manifests",
    ):
        directory.mkdir(parents=True, exist_ok=True)

    client = FigmaClient(token=token, auth_mode=args.auth_mode)

    raw_file_path = output / "raw" / "file.json"
    if args.resume_existing:
        if not raw_file_path.is_file():
            print(
                f"Cannot resume: {raw_file_path} does not exist.",
                file=sys.stderr,
            )
            return 2
        print(f"Reusing existing Figma file JSON: {raw_file_path}")
        file_payload = json.loads(raw_file_path.read_text(encoding="utf-8"))
    else:
        print(f"Downloading Figma file JSON: {file_key}")
        params: dict[str, Any] = {}
        if args.geometry_paths:
            params["geometry"] = "paths"

        file_payload = client.request_json(
            "GET",
            f"/files/{file_key}",
            params=params or None,
        )
        write_json(raw_file_path, file_payload)

    file_name = str(file_payload.get("name") or "Unnamed Figma File")
    document = file_payload.get("document")
    if not isinstance(document, dict):
        raise FigmaAPIError("GET file response does not contain a document tree")

    write_json(output / "raw" / "components.json", file_payload.get("components") or {})
    write_json(
        output / "raw" / "componentSets.json",
        file_payload.get("componentSets") or {},
    )
    write_json(output / "raw" / "styles.json", file_payload.get("styles") or {})

    nodes, pages, children_by_parent = flatten_document(
        document,
        min_screen_width=args.screen_min_width,
        min_screen_height=args.screen_min_height,
        screen_max_depth=args.screen_max_depth,
    )
    write_json(output / "index" / "nodes.json", [node_to_dict(node) for node in nodes])
    write_json(output / "index" / "pages.json", pages)
    write_json(
        output / "index" / "children-by-parent.json",
        children_by_parent,
    )

    groups = choose_export_nodes(
        nodes,
        export_components=args.export_components,
        export_component_sets=args.export_component_sets,
        export_sections=args.export_sections,
        export_all_large_frames=args.export_all_large_frames,
    )
    write_json(
        output / "index" / "export-groups.json",
        {
            key: [node_to_dict(node) for node in value]
            for key, value in groups.items()
        },
    )

    print(
        f"Found {len(pages)} pages, {len(nodes)} nodes, "
        f"{len(groups['screens'])} screen candidates, "
        f"{len(groups['components'])} components, "
        f"{len(groups['component_sets'])} component sets."
    )

    export_manifest: dict[str, Any] = {
        "file": {
            "key": file_key,
            "name": file_name,
            "lastModified": file_payload.get("lastModified"),
            "version": file_payload.get("version"),
        },
        "screens": {},
        "components": {},
        "component_sets": {},
        "sections": {},
        "image_fills": {},
    }

    allowed_formats = {"png", "jpg", "svg", "pdf"}
    screen_formats = [
        value.strip().lower()
        for value in args.screen_formats.split(",")
        if value.strip().lower() in allowed_formats
    ]
    component_formats = [
        value.strip().lower()
        for value in args.component_formats.split(",")
        if value.strip().lower() in allowed_formats
    ]

    for image_format in screen_formats:
        target = output / "screens" / image_format
        target.mkdir(parents=True, exist_ok=True)
        export_manifest["screens"][image_format] = render_nodes(
            client,
            file_key=file_key,
            nodes=groups["screens"],
            output_dir=target,
            image_format=image_format,
            scale=args.scale,
            batch_size=args.batch_size,
            pause_between_batches=args.pause_between_batches,
        )

    component_nodes = groups["components"] + groups["component_sets"]
    component_ids_seen: set[str] = set()
    component_nodes = [
        node
        for node in component_nodes
        if not (node.id in component_ids_seen or component_ids_seen.add(node.id))
    ]

    for image_format in component_formats:
        target = output / "components" / image_format
        target.mkdir(parents=True, exist_ok=True)
        export_manifest["components"][image_format] = render_nodes(
            client,
            file_key=file_key,
            nodes=component_nodes,
            output_dir=target,
            image_format=image_format,
            scale=args.scale,
            batch_size=args.batch_size,
            pause_between_batches=args.pause_between_batches,
        )

    if not args.skip_image_fills:
        print("Downloading image-fill assets...")
        image_fills = download_image_fills(
            client,
            file_key=file_key,
            output_dir=output / "assets" / "image-fills",
        )
        write_json(output / "raw" / "image-fills.json", image_fills)
        export_manifest["image_fills"] = image_fills

    if not args.skip_variables:
        print("Trying to export variables...")
        variables = try_export_variables(client, file_key=file_key)
        write_json(output / "raw" / "variables.json", variables)

    write_json(output / "manifests" / "export-manifest.json", export_manifest)
    (output / "README.md").write_text(
        make_readme(file_key, file_name),
        encoding="utf-8",
    )
    (output / "CODEX_MASTER_PROMPT.md").write_text(
        make_codex_prompt(file_key, file_name),
        encoding="utf-8",
    )

    summary = {
        "fileKey": file_key,
        "fileName": file_name,
        "pageCount": len(pages),
        "nodeCount": len(nodes),
        "screenCandidateCount": len(groups["screens"]),
        "componentCountSelected": len(groups["components"]),
        "componentSetCountSelected": len(groups["component_sets"]),
        "output": str(output),
    }
    write_json(output / "manifests" / "summary.json", summary)

    if not args.no_zip:
        zip_path = output.with_suffix(".zip")
        print(f"Creating ZIP: {zip_path}")
        create_zip(output, zip_path)
        print(f"ZIP ready: {zip_path}")

    print(json.dumps(summary, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
