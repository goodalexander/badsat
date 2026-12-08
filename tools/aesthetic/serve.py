#!/usr/bin/env python3
"""Preview docs/ exactly as it will appear at goodalexander.com/badsat/.

/badsat/* is served from docs/. Every other path (the shared /styles.css,
/brand/, /app.js, and the reference pages) is fetched from the live site and
cached, so the preview uses the site's real stylesheet.

    python3 tools/aesthetic/serve.py [port]     # default 8955
"""

from __future__ import annotations

import http.server
import mimetypes
import sys
import urllib.request
from pathlib import Path

DOCS = Path(__file__).resolve().parents[2] / "docs"
LIVE = "https://goodalexander.com"
CACHE: dict[str, tuple[int, str, bytes]] = {}


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):  # quiet
        pass

    def _send(self, code: int, ctype: str, body: bytes) -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        path = self.path.split("?", 1)[0].split("#", 1)[0]
        if path == "/badsat":
            self.send_response(301)
            self.send_header("Location", "/badsat/")
            self.end_headers()
            return
        if path.startswith("/badsat/"):
            rel = path[len("/badsat/") :] or "index.html"
            if rel.endswith("/"):
                rel += "index.html"
            f = (DOCS / rel).resolve()
            if DOCS not in f.parents and f != DOCS or not f.is_file():
                return self._send(404, "text/plain", b"not found")
            return self._send(200, mimetypes.guess_type(f.name)[0] or "application/octet-stream", f.read_bytes())
        if path not in CACHE:
            try:
                req = urllib.request.Request(LIVE + path, headers={"User-Agent": "badsat-preview"})
                with urllib.request.urlopen(req, timeout=20) as r:
                    CACHE[path] = (200, r.headers.get("Content-Type", "application/octet-stream"), r.read())
            except Exception as e:  # noqa: BLE001
                CACHE[path] = (404, "text/plain", str(e).encode())
        self._send(*CACHE[path])


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8955
    print(f"http://127.0.0.1:{port}/badsat/")
    http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
