from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from typing import Any

import requests

from figma_handoff_exporter import FigmaAPIError, FigmaClient


class FakeCookies:
    def __init__(self) -> None:
        self.clear_count = 0

    def clear(self) -> None:
        self.clear_count += 1


class FakeResponse:
    def __init__(
        self,
        *,
        status_code: int = 200,
        headers: dict[str, str] | None = None,
        payload: dict[str, Any] | None = None,
        body: bytes = b"",
        text: str = "",
    ) -> None:
        self.status_code = status_code
        self.headers = headers or {}
        self._payload = payload or {}
        self._body = body
        self.text = text

    def json(self) -> dict[str, Any]:
        return self._payload

    def iter_content(self, chunk_size: int):
        del chunk_size
        yield self._body

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback) -> bool:
        return False


class FakeSession:
    def __init__(self, responses: list[FakeResponse]) -> None:
        self.responses = list(responses)
        self.calls: list[tuple[str, str, dict[str, Any]]] = []
        self.headers: dict[str, str] = {}
        self.cookies = FakeCookies()

    def request(self, method: str, url: str, **kwargs: Any) -> FakeResponse:
        self.calls.append((method, url, kwargs))
        return self.responses.pop(0)

    def get(self, url: str, **kwargs: Any) -> FakeResponse:
        self.calls.append(("GET", url, kwargs))
        return self.responses.pop(0)


class FigmaClientSecurityTests(unittest.TestCase):
    def test_api_auth_is_sent_only_to_exact_figma_origin(self) -> None:
        client = FigmaClient("super-secret", max_retries=1)
        api = FakeSession([
            FakeResponse(
                headers={"content-type": "application/json"},
                payload={"ok": True},
            )
        ])
        client.api_session = api

        self.assertEqual(client.request_json("GET", "/files/key"), {"ok": True})
        _, url, options = api.calls[0]
        self.assertEqual(url, "https://api.figma.com/v1/files/key")
        self.assertEqual(options["headers"], {"X-Figma-Token": "super-secret"})
        self.assertFalse(options["allow_redirects"])

        with self.assertRaises(FigmaAPIError):
            client.request_json("GET", "https://api.figma.com.evil.test/v1/files/key")
        self.assertEqual(len(api.calls), 1)

    def test_api_redirect_is_refused_without_forwarding_auth(self) -> None:
        client = FigmaClient("super-secret", max_retries=1)
        api = FakeSession([
            FakeResponse(
                status_code=302,
                headers={"Location": "https://evil.test/steal"},
            )
        ])
        client.api_session = api

        with self.assertRaisesRegex(FigmaAPIError, "redirect refused"):
            client.request_json("GET", "/files/key")
        self.assertEqual(len(api.calls), 1)

    def test_oauth_uses_the_same_exact_origin_boundary(self) -> None:
        client = FigmaClient("oauth-secret", auth_mode="oauth", max_retries=1)
        api = FakeSession([
            FakeResponse(
                headers={"content-type": "application/json"},
                payload={"ok": True},
            )
        ])
        client.api_session = api

        client.request_json("GET", "https://api.figma.com:443/v1/files/key")
        _, _, options = api.calls[0]
        self.assertEqual(
            options["headers"],
            {"Authorization": "Bearer oauth-secret"},
        )

    def test_api_errors_redact_query_and_response_body(self) -> None:
        client = FigmaClient("super-secret", max_retries=1)
        api = FakeSession([
            FakeResponse(
                status_code=403,
                headers={"content-type": "application/json"},
                text="server-body-secret",
            )
        ])
        client.api_session = api

        with self.assertRaises(FigmaAPIError) as raised:
            client.request_json(
                "GET",
                "https://api.figma.com/v1/files/key?sig=query-secret",
            )
        diagnostic = str(raised.exception)
        self.assertNotIn("query-secret", diagnostic)
        self.assertNotIn("server-body-secret", diagnostic)

    def test_download_session_has_no_auth_and_writes_valid_png(self) -> None:
        png = b"\x89PNG\r\n\x1a\n" + b"safe-image"
        client = FigmaClient("super-secret", max_retries=1)
        prepared = client.download_session.prepare_request(
            requests.Request(
                "GET",
                "https://s3-alpha-sig.figma.com/img/a.png",
                headers={
                    "Authorization": "Bearer must-not-survive",
                    "X-Figma-Token": "must-not-survive",
                    "Cookie": "session=must-not-survive",
                },
            )
        )
        self.assertNotIn("Authorization", prepared.headers)
        self.assertNotIn("X-Figma-Token", prepared.headers)
        self.assertNotIn("Cookie", prepared.headers)

        downloads = FakeSession([
            FakeResponse(
                headers={
                    "content-type": "image/png",
                    "content-length": str(len(png)),
                },
                body=png,
            )
        ])
        client.download_session = downloads

        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory) / "image.png"
            client.download(
                "https://s3-alpha-sig.figma.com/img/a.png?token=signed-secret",
                destination,
            )
            self.assertEqual(destination.read_bytes(), png)

        _, _, options = downloads.calls[0]
        self.assertNotIn("Authorization", options["headers"])
        self.assertNotIn("X-Figma-Token", options["headers"])
        self.assertFalse(options["allow_redirects"])
        self.assertGreaterEqual(downloads.cookies.clear_count, 2)

    def test_download_revalidates_redirect_and_redacts_signed_url(self) -> None:
        client = FigmaClient("super-secret", max_retries=1)
        downloads = FakeSession([
            FakeResponse(
                status_code=302,
                headers={"Location": "https://evil.test/asset?sig=redirect-secret"},
            )
        ])
        client.download_session = downloads

        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory) / "image.png"
            with self.assertRaises(FigmaAPIError) as raised:
                client.download(
                    "https://s3-alpha-sig.figma.com/img/a.png?sig=source-secret",
                    destination,
                )
            self.assertFalse(destination.exists())
            self.assertFalse(destination.with_suffix(".png.part").exists())

        diagnostic = str(raised.exception)
        self.assertNotIn("source-secret", diagnostic)
        self.assertNotIn("redirect-secret", diagnostic)
        self.assertEqual(len(downloads.calls), 1)

    def test_download_enforces_size_type_and_signature(self) -> None:
        cases = [
            FakeResponse(
                headers={
                    "content-type": "image/png",
                    "content-length": "9",
                },
                body=b"\x89PNG\r\n\x1a\nX",
            ),
            FakeResponse(
                headers={"content-type": "text/html"},
                body=b"<html>not an image</html>",
            ),
            FakeResponse(
                headers={"content-type": "image/png"},
                body=b"bad",
            ),
        ]
        client = FigmaClient(
            "super-secret",
            max_retries=1,
            max_download_bytes=8,
        )
        client.download_session = FakeSession(cases)

        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory) / "image.png"
            with self.assertRaisesRegex(FigmaAPIError, "size limit"):
                client.download("https://s3-alpha.figma.com/a.png", destination)
            with self.assertRaisesRegex(FigmaAPIError, "content type"):
                client.download("https://s3-alpha.figma.com/a.png", destination)
            with self.assertRaisesRegex(FigmaAPIError, "does not match"):
                client.download("https://s3-alpha.figma.com/a.png", destination)
            self.assertFalse(destination.exists())


if __name__ == "__main__":
    unittest.main()
