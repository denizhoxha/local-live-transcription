"""A stand-in for an OpenAI-compatible model server, for the test plan.
Listens on 127.0.0.1:8765 only and prints what it is asked."""
import json, os, sys
import socketserver
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, obj):
        b = json.dumps(obj).encode(); self.send_response(200); self.send_header("Content-Type","application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def refused(self):
        # MOCK_TOKEN=x makes the server demand "Authorization: Bearer x".
        want = os.environ.get("MOCK_TOKEN")
        if want and self.headers.get("Authorization") != "Bearer " + want:
            print("401 for", self.headers.get("Authorization"), flush=True)
            self.send_response(401); self.send_header("Content-Length", "0"); self.end_headers()
            return True
        return False
    def do_GET(self):
        if self.refused(): return
        print("GET", self.path, flush=True); self.out({"data":[{"id":"mock-b"},{"id":"mock-a"}]})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.refused(): return
        print("POST", self.path, "model", body["model"], "auth", self.headers.get("Authorization"), "user message:", repr(body["messages"][1]["content"][:200]), flush=True)
        system = body["messages"][0]["content"]
        if "summarize" in system:
            # Echo the parts asked for, so the test can see the profile was used.
            parts = [l[3:] for l in system.splitlines() if l.startswith("## ")]
            text = "<think>let me think</think>\nHere is the summary:\n" + "\n".join(
                "## %s\n- [00:00:01] Mock point about %s\n- [ ] Mock task for %s (Me)" % (p, p.lower(), p.lower()) for p in parts)
            print("summary asked with parts:", parts, flush=True)
            self.out({"choices":[{"message":{"role":"assistant","content":text}}]}); return
        self.out({"choices":[{"message":{"role":"assistant","content":"<think>let me think</think>\n\n**Title: \"Mock Named Call.\"**"}}]})
class Server(HTTPServer):
    def server_bind(self):
        # HTTPServer looks its own host name up here, which can hang when DNS
        # is slow. The name is not needed.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", self.server_address[1]
Server(("127.0.0.1", 8765), H).serve_forever()
