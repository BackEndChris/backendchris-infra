#!/usr/bin/env python3
"""Fake HTTPS and HTTP origin for server/tests/test_owner_route_check.sh.

Serves the portfolio and legal-page contract that owner-route-check.sh verifies, with
FAKE_MODE (comma list) switching on one deliberate defect at a time. It refuses TLS
clients that send no server name, like Caddy does for requests by IP address.
Usage: fake_owner_route_server.py <cert> <key> <https-port> <http-port>
"""
import os, ssl, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CERT, KEY, HPORT, PPORT = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
MODES = set(filter(None, os.environ.get("FAKE_MODE", "").split(",")))
DOMAIN = "qual.test"
CADDY = [("Strict-Transport-Security", "max-age=31536000"), ("X-Frame-Options", "DENY"),
         ("X-Content-Type-Options", "nosniff"), ("Referrer-Policy", "strict-origin-when-cross-origin")]
APP = CADDY + [("Content-Security-Policy", "default-src 'none'; style-src 'self'"), ("Permissions-Policy", "camera=()")]


def page(body):
    return ("<!doctype html><html><body>" + body + "</body></html>").encode()


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def send(self, code, body=b"", headers=(), ctype="text/html; charset=utf-8"):
        self.send_response(code)
        for k, v in headers: self.send_header(k, v)
        if "cookie" in MODES: self.send_header("Set-Cookie", "a=b")
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body) if self.command != "HEAD" else len(body)))
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(body)

    def do_HEAD(self): self.route()
    def do_GET(self): self.route()

    def route(self):
        host = (self.headers.get("Host") or "").split(":")[0]
        path = self.path
        if host.startswith("www."):
            return self.send(301, b"", [("Location", f"https://{DOMAIN}:{HPORT}{path}")])
        app = list(APP)
        if "dup_hsts" in MODES: app.append(("Strict-Transport-Security", "max-age=1"))
        if "no_csp" in MODES: app = [h for h in app if h[0] != "Content-Security-Policy"]
        legal = list(CADDY) + ([("Strict-Transport-Security", "max-age=1")] if "dup_hsts_legal" in MODES else [])
        if path == "/":
            foot = "" if "no_footer" in MODES else '<a href="/impressum">I</a><a href="/datenschutz">D</a>'
            return self.send(200, page("[PLACEHOLDER] home " + foot), app)
        if path == "/health": return self.send(200, b'{"status":"ok"}', app, "application/json")
        if path == "/ready":
            return self.send(500 if "no_ready" in MODES else 200, b'{"status":"ready"}', app, "application/json")
        if path in ("/impressum", "/datenschutz"):
            body = "real text" if "no_marker" in MODES else "PRIVATE-TEST fictional"
            if "placeholder_legal" in MODES: body += " [PLACEHOLDER]"
            if "script_legal" in MODES: body += '<script src="x.js"></script>'
            if "third_party" in MODES: body += '<img src="https://cdn.example.net/a.png">'
            return self.send(200, page(body), legal)
        if path == "/privacy":
            if "privacy_200" in MODES: return self.send(200, page("privacy"), app)
            loc = f"https://{DOMAIN}/datenschutz" if "privacy_abs" in MODES else "/datenschutz"
            code = 301 if "privacy_301" in MODES else 308
            return self.send(code, b"", app + [("Location", loc)])
        if path == "/sitemap.xml":
            extra = "<url>/impressum</url>" if "sitemap_legal" in MODES else ""
            return self.send(200, ("<urlset><url>/</url><url>/about</url>" + extra + "</urlset>").encode(), app, "application/xml")
        if "not_404" in MODES: return self.send(200, page("anything"), app)
        return self.send(404, page("not found"), app)


class P(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        host = (self.headers.get("Host") or DOMAIN).split(":")[0]
        if "no_http_redirect" in MODES:
            self.send_response(200); self.send_header("Content-Length", "0"); self.end_headers(); return
        self.send_response(301); self.send_header("Location", f"https://{host}:{HPORT}{self.path}")
        self.send_header("Content-Length", "0"); self.end_headers()
    do_HEAD = do_GET


ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(CERT, KEY)
if "by_ip" not in MODES:
    ctx.sni_callback = lambda sock, name, c: ssl.ALERT_DESCRIPTION_HANDSHAKE_FAILURE if name is None else None
https = ThreadingHTTPServer(("127.0.0.1", HPORT), H)
https.socket = ctx.wrap_socket(https.socket, server_side=True)
http = ThreadingHTTPServer(("127.0.0.1", PPORT), P)
threading.Thread(target=http.serve_forever, daemon=True).start()
print("ready", flush=True)
https.serve_forever()
