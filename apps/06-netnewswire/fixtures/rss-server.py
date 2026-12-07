#!/usr/bin/env python3
"""Loopback HTTP origin for the NetNewsWire functional qualification.

Serves a deterministic RSS 2.0 feed, an Atom feed, and article HTML. URLs in the
feeds are absolutized from the request Host header so the simulator guest can
reach the runner over the LAN address without editing the fixture.

Usage: rss-server.py [--port 0] [--bind 0.0.0.0]
Prints `origin=http://<host>:<port>` on stdout once listening.
"""
from __future__ import annotations

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import html
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent

ARTICLES = {
    "1": {
        "title": "Local Article One",
        "body": """
        <h1>Local Article One</h1>
        <p>WebKit Rendering Sentence 42: towns of the northern plain kept their
        clocks a quarter hour ahead of the railway until 1883.</p>
        <h2>Parsing</h2>
        <p>This paragraph is long enough to require layout and text measurement
        in a real web view, not a static label. It includes <em>emphasis</em>,
        <strong>strong text</strong>, and an ordered list:</p>
        <ol><li>RSS 2.0</li><li>Atom 1.0</li><li>JSON Feed</li></ol>
        <blockquote>Reader view and theme CSS both apply to this document.</blockquote>
        <p>Unique marker: NNW-WEBKIT-OK-2026.</p>
        """,
    },
    "2": {
        "title": "Swift Concurrency Notes",
        "body": """
        <h1>Swift Concurrency Notes</h1>
        <p>Swift Concurrency Search Marker: actors serialize access to mutable
        state across the account and database layers.</p>
        """,
    },
    "3": {
        "title": "Theme and Typography",
        "body": """
        <h1>Theme and Typography</h1>
        <p>Theme Search Marker: serif stacks, measure, and line height are
        controlled by the active NetNewsWire theme bundle.</p>
        """,
    },
}


def rss(origin: str) -> bytes:
    items = []
    for article_id, article in ARTICLES.items():
        items.append(
            f"""
    <item>
      <title>{html.escape(article['title'])}</title>
      <link>{origin}/article/{article_id}</link>
      <guid isPermaLink="false">nnw-local-{article_id}</guid>
      <pubDate>Mon, 07 Dec 2026 0{article_id}:00:00 +0000</pubDate>
      <description>{html.escape(article['title'])} summary for the local feed.</description>
      <content:encoded><![CDATA[{article['body']}]]></content:encoded>
    </item>"""
        )
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">\n'
        "  <channel>\n"
        "    <title>Local HTTP Feed</title>\n"
        f"    <link>{origin}/</link>\n"
        "    <description>Deterministic local feed for Linux simulator qualification.</description>\n"
        "    <language>en-us</language>\n"
        f"{''.join(items)}\n"
        "  </channel>\n"
        "</rss>\n"
    ).encode()


def atom(origin: str) -> bytes:
    entries = []
    for article_id, article in ARTICLES.items():
        entries.append(
            f"""
  <entry>
    <title>{html.escape(article['title'])}</title>
    <id>urn:nnw:atom:{article_id}</id>
    <link href="{origin}/article/{article_id}"/>
    <updated>2026-12-07T0{article_id}:00:00Z</updated>
    <summary>{html.escape(article['title'])} Atom summary.</summary>
    <content type="html">{html.escape(article['body'])}</content>
  </entry>"""
        )
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<feed xmlns="http://www.w3.org/2005/Atom">\n'
        "  <title>Local Atom Feed</title>\n"
        f"  <id>urn:nnw:atom:local</id>\n"
        "  <updated>2026-12-07T03:00:00Z</updated>\n"
        f"  <link href=\"{origin}/atom.xml\"/>\n"
        f"{''.join(entries)}\n"
        "</feed>\n"
    ).encode()


class Handler(BaseHTTPRequestHandler):
    server_version = "NNWFixture/1.0"

    def log_message(self, fmt: str, *args) -> None:
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    def _host_origin(self) -> str:
        host = self.headers.get("Host", f"127.0.0.1:{self.server.server_port}")
        return f"http://{host}"

    def _send(self, status: int, body: bytes, content_type: str) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_HEAD(self) -> None:  # noqa: N802
        self.do_GET(head_only=True)

    def do_GET(self, head_only: bool = False) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        origin = self._host_origin()
        if path in ("/", "/health"):
            body = json.dumps({"ok": True, "origin": origin, "articles": len(ARTICLES)}).encode()
            self._send(200, body, "application/json")
        elif path == "/feed.xml":
            self._send(200, rss(origin), "application/rss+xml; charset=utf-8")
        elif path == "/atom.xml":
            self._send(200, atom(origin), "application/atom+xml; charset=utf-8")
        elif path == "/feed-with-relative-links.xml":
            body = rss(origin).replace(origin.encode(), b"")
            self._send(200, body, "application/rss+xml; charset=utf-8")
        elif path.startswith("/article/"):
            article_id = path.rsplit("/", 1)[-1]
            article = ARTICLES.get(article_id)
            if article is None:
                self._send(404, b"not found", "text/plain")
                return
            body = (
                "<!doctype html><html><head><meta charset=\"utf-8\">"
                f"<title>{html.escape(article['title'])}</title>"
                "<style>body{font:17px/1.5 -apple-system,serif;margin:24px}</style>"
                f"</head><body>{article['body']}</body></html>"
            ).encode()
            self._send(200, body, "text/html; charset=utf-8")
        elif path == "/opml":
            self._send(200, (ROOT / "subscriptions.opml").read_bytes(), "text/x-opml")
        else:
            self._send(404, b"not found", "text/plain")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--bind", default="0.0.0.0")
    args = parser.parse_args()
    server = ThreadingHTTPServer((args.bind, args.port), Handler)
    host = args.bind if args.bind != "0.0.0.0" else "127.0.0.1"
    print(f"origin=http://{host}:{server.server_port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
