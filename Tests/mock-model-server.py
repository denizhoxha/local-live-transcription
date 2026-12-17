"""A stand-in for an OpenAI-compatible model server, for the test plan.
Listens on 127.0.0.1:8765 only and prints what it is asked."""
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, obj):
        b = json.dumps(obj).encode(); self.send_response(200); self.send_header("Content-Type","application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        print("GET", self.path, flush=True); self.out({"data":[{"id":"mock-b"},{"id":"mock-a"}]})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        print("POST", self.path, "model", body["model"], "auth", self.headers.get("Authorization"), "user message:", repr(body["messages"][1]["content"][:200]), flush=True)
        self.out({"choices":[{"message":{"role":"assistant","content":"<think>let me think</think>\n\n**Title: \"Mock Named Call.\"**"}}]})
HTTPServer(("127.0.0.1", 8765), H).serve_forever()
