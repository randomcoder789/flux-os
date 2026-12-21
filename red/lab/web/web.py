#!/usr/bin/env python3
"""Deliberately weak practice web app. Loopback lab only."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

USERS = {"lab": "lab", "admin": "S3cret-Lab-Flag"}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path == "/login":
            q = parse_qs(parsed.query)
            user = q.get("user", [""])[0]
            pw = q.get("pass", [""])[0]
            if USERS.get(user) == pw:
                body = f"<h1>Welcome {user}</h1><p>FLUX{{lab_web_login_{user}}}</p>"
            else:
                body = "<h1>Login failed</h1><p>Try user=lab pass=lab</p>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(body.encode())
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<h1>Flux Lab Web</h1><form action='/login'>User <input name='user'> Pass <input name='pass'> <button>Login</button></form>")

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
