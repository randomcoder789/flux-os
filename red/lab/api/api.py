#!/usr/bin/env python3
"""Deliberately weak practice API. Loopback lab only."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json

TOKEN = "lab-token"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        auth = self.headers.get("Authorization", "")
        if self.path == "/flag" and auth == f"Bearer {TOKEN}":
            body = json.dumps({"flag": "FLUX{lab_api_weak_token}", "note": "weak shared token"}).encode()
            code = 200
        elif self.path == "/debug":
            body = json.dumps({"token_hint": "lab-", "token_length": len(TOKEN)}).encode()
            code = 200
        else:
            body = json.dumps({"error": "unauthorised", "hint": "Try /debug"}).encode()
            code = 401
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8081), Handler).serve_forever()
