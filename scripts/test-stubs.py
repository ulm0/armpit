# Throwaway test stubs for ArmpitTests: :4561 audio (BackgroundDownloadE2ETests), :4562 OpenSubsonic apiKey (ApiKeyStubTests).
import json, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

FLAC = b"fLaC" + b"\x00" * 4096

class Audio(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Type", "audio/flac")
        self.send_header("Content-Length", str(len(FLAC))); self.end_headers(); self.wfile.write(FLAC)
    def log_message(self, f, *a): print("4561", self.path.split("?")[0])

def env(body):
    return {"subsonic-response": {"status": "ok", "version": "1.16.1", "openSubsonic": True, **body}}

def fail(code, msg):
    return {"subsonic-response": {"status": "failed", "version": "1.16.1", "error": {"code": code, "message": msg}}}

class OSS(BaseHTTPRequestHandler):
    def do_GET(self):
        u = urlparse(self.path); q = parse_qs(u.query); ep = u.path.rsplit("/", 1)[-1]
        key = q.get("apiKey", [None])[0]; uts = any(k in q for k in ("u", "t", "s", "p"))
        if ep == "getOpenSubsonicExtensions":
            r = env({"openSubsonicExtensions": [{"name": "apiKeyAuthentication", "versions": [1]}]})
        elif key and uts:
            r = fail(43, "multiple conflicting authentication mechanisms")
        elif key:
            r = env({}) if key == "GOOD" else fail(44, "invalid API key")
        else:
            r = env({})
        b = json.dumps(r).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, f, *a): print("4562", self.path.split("?")[0], "key" if "apiKey=" in self.path else "uts")

for port, h in ((4561, Audio), (4562, OSS)):
    threading.Thread(target=ThreadingHTTPServer(("127.0.0.1", port), h).serve_forever, daemon=True).start()
print("stubs up", flush=True)
threading.Event().wait()
