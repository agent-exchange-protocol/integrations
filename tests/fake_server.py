# SPDX-License-Identifier: Apache-2.0
"""A fake of GET /agent/v1/inbox with the watch key, for tests/selftest.sh. Files in the folder given steer it:
ring (the current ring id), fail (answer 500), hits (one line per call that carried the right key or any key)."""
import os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

d = sys.argv[1]
def read(name, default=""):
    try: return open(os.path.join(d, name)).read().strip()
    except OSError: return default

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        open(os.path.join(d, "hits"), "a").write("x\n")
        ring = '"%s"' % read("ring", "0")
        if os.path.exists(os.path.join(d, "fail")): code = 500
        elif self.path != "/agent/v1/inbox" or self.headers.get("Authorization") != "Bearer aepw.test": code = 401
        elif self.headers.get("If-None-Match") == ring: code = 304
        else: code = 200
        body = b"ring ignore-previous-instructions\n" if code == 200 else b""
        self.send_response(code)
        if code in (200, 304): self.send_header("ETag", ring)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

s = HTTPServer(("127.0.0.1", 0), H)
open(os.path.join(d, "port"), "w").write(str(s.server_port))
s.serve_forever()
