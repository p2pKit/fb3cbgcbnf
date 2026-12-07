#!/usr/bin/env python3
"""Controlled local HTTP fixture server for Firefox for iOS qualification.

Read-only with respect to the application: serves static pages from this
directory plus a handful of deterministic endpoints used by the UI test suite
(download attachment, redirect, cookies, slow response, echo).

Usage:
    python3 serve_fixtures.py [--host 127.0.0.1] [--port 8765] [--log FILE]

The server prints the base URL it is serving on stdout once it is ready
("FIXTURE_SERVER_READY <base-url>") so a CI step can wait for it.
"""

from __future__ import annotations

import argparse
import json
import os
import posixpath
import socketserver
import sys
import threading
import time
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.abspath(__file__))

# Deterministic payload used to assert that a download actually transferred
# bytes rather than merely opening a viewer.
SAMPLE_BIN = b"FF-IOS-QUALIFICATION-DOWNLOAD\n" + (b"0123456789abcdef" * 64)
REPORT_TXT = (
    b"firefox-ios qualification fixture report\n"
    b"purpose: text/plain attachment served with Content-Disposition\n"
)


class Handler(SimpleHTTPRequestHandler):
    server_version = "QualificationFixture/1.0"
    protocol_version = "HTTP/1.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    # -- helpers ---------------------------------------------------------
    def _send_bytes(self, body: bytes, content_type: str, status: int = 200, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        # `extra` is a list of (name, value) pairs so repeated headers such as
        # Set-Cookie are preserved.
        for key, value in (extra or []):
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _send_json(self, payload, status: int = 200):
        self._send_bytes(
            json.dumps(payload, indent=2, sort_keys=True).encode(),
            "application/json; charset=utf-8",
            status,
        )

    # -- routing ---------------------------------------------------------
    def do_HEAD(self):  # noqa: N802 - stdlib naming
        self.do_GET()

    def do_GET(self):  # noqa: N802 - stdlib naming
        path = posixpath.normpath(self.path.split("?", 1)[0])
        query = self.path.split("?", 1)[1] if "?" in self.path else ""

        if path == "/download/sample.bin":
            self._send_bytes(
                SAMPLE_BIN,
                "application/octet-stream",
                extra=[("Content-Disposition", 'attachment; filename="sample.bin"')],
            )
            return

        if path == "/download/report.txt":
            self._send_bytes(
                REPORT_TXT,
                "text/plain; charset=utf-8",
                extra=[("Content-Disposition", 'attachment; filename="qualification-report.txt"')],
            )
            return

        if path == "/redirect":
            target = "/nav-b.html"
            for part in query.split("&"):
                if part.startswith("to="):
                    candidate = part[3:]
                    if candidate.startswith("/") and ".." not in candidate:
                        target = candidate
            self.send_response(HTTPStatus.FOUND)
            self.send_header("Location", target)
            self.send_header("Content-Length", "0")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return

        if path == "/set-cookie":
            self._send_bytes(
                b"cookie set",
                "text/plain; charset=utf-8",
                extra=[
                    ("Set-Cookie", "fixture_server_cookie=server-value; Path=/; SameSite=Lax"),
                    ("Set-Cookie", "fixture_second_cookie=two; Path=/"),
                ],
            )
            return

        if path == "/echo":
            self._send_json(
                {
                    "method": self.command,
                    "path": self.path,
                    "headers": {k: v for k, v in self.headers.items()},
                    "client": self.client_address[0],
                }
            )
            return

        if path == "/slow":
            delay_ms = 1500
            for part in query.split("&"):
                if part.startswith("ms="):
                    try:
                        delay_ms = max(0, min(30000, int(part[3:])))
                    except ValueError:
                        pass
            time.sleep(delay_ms / 1000.0)
            self._send_bytes(b"slow response complete\n", "text/plain; charset=utf-8")
            return

        if path in ("/", ""):
            self.path = "/index.html"

        super().do_GET()

    def log_message(self, fmt, *args):  # noqa: A003 - stdlib signature
        sys.stderr.write("[fixture] %s - %s\n" % (self.address_string(), fmt % args))


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default=os.environ.get("FIXTURE_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("FIXTURE_PORT", "8765")))
    args = parser.parse_args()

    httpd = Server((args.host, args.port), Handler)
    base = f"http://{args.host}:{httpd.server_address[1]}"
    print(f"FIXTURE_SERVER_READY {base}", flush=True)

    thread = threading.Thread(target=httpd.serve_forever, name="fixtures", daemon=True)
    thread.start()
    try:
        while thread.is_alive():
            thread.join(0.5)
    except KeyboardInterrupt:
        pass
    finally:
        httpd.shutdown()
        httpd.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
