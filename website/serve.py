"""Serves website/dist on 127.0.0.1:8419 for local preview.

Handles the GitHub Pages base path in-process: requests under /ChoshiDesk/
are served from dist/ with the prefix stripped, and any bare-path request
( "/", "/docs/…" ) is redirected to its /ChoshiDesk/… equivalent, mirroring
how the deployed site behaves. Lives outside dist/ so a rebuild never
deletes it. Never import from build.py (module-name conflicts).
"""

import http.server
import os
import sys
import urllib.parse

DIST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dist")
BASE = "/ChoshiDesk/"
PORT = 8419


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=DIST, **kwargs)

    def log_message(self, format, *args):
        sys.stdout.write("%s - %s\n" % (self.address_string(), format % args))
        sys.stdout.flush()

    def end_headers(self):
        # Local preview only: never let the browser cache anything, so a
        # rebuild is always visible on plain reload (no hard-refresh lore).
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        if path == "/" or path == "":
            self.send_response(302)
            self.send_header("Location", BASE)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if path == BASE.rstrip("/"):
            self.path = "/index.html"
        elif path.startswith(BASE):
            self.path = self.path[len(BASE):]
            if urllib.parse.urlsplit(self.path).path in ("", "/"):
                self.path = "/index.html"
        elif path.startswith("/ChoshiDesk-"):
            pass
        else:
            # Bare path: redirect to the base-prefixed equivalent.
            self.send_response(302)
            self.send_header("Location", BASE.rstrip("/") + self.path)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        super().do_GET()


class Server(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    with Server(("127.0.0.1", PORT), Handler) as httpd:
        print(f"Serving {DIST} at http://127.0.0.1:{PORT}{BASE}", flush=True)
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            pass
