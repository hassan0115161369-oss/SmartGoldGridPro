#!/usr/bin/env python3
"""
SmartGoldGridPro Bridge Server (Zero External Dependencies)
Connects MT5 Expert Advisor (SmartGoldGridPro_v3_1.mq5) to the Android APK / Mobile Web App.
"""
import json
import os
import time
import threading
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

HOST = os.environ.get("BRIDGE_HOST", "0.0.0.0")
PORT = int(os.environ.get("BRIDGE_PORT", "8080"))
API_KEY = os.environ.get("BRIDGE_API_KEY", "CHANGE_ME_SECRET_123")
UI_HTML_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web_ui.html")

STATE_LOCK = threading.Lock()
STATE = {
    "telemetry": {},
    "last_seen": 0.0,
    "pending_command": ""
}


class BridgeHandler(BaseHTTPRequestHandler):
    def _send_json(self, code, payload):
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-API-Key")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _check_auth(self):
        key = self.headers.get("X-API-Key", "")
        if key != API_KEY:
            self._send_json(401, {"error": "unauthorized"})
            return False
        return True

    def do_OPTIONS(self):
        self._send_json(200, {"ok": True})

    def do_GET(self):
        if self.path == "/" or self.path.startswith("/index.html"):
            try:
                with open(UI_HTML_PATH, "rb") as f:
                    html = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(html)))
                self.end_headers()
                self.wfile.write(html)
            except FileNotFoundError:
                self._send_json(404, {"error": "web_ui.html not found"})
            return

        if self.path == "/api/status":
            if not self._check_auth():
                return
            with STATE_LOCK:
                online = (time.time() - STATE["last_seen"]) <= 15.0
                resp = {
                    "ok": True,
                    "online": online,
                    "last_seen_sec_ago": round(time.time() - STATE["last_seen"], 1) if STATE["last_seen"] else None,
                    "telemetry": STATE["telemetry"]
                }
            self._send_json(200, resp)
            return

        self._send_json(404, {"error": "not_found"})

    def do_POST(self):
        if not self._check_auth():
            return

        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b"{}"
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            self._send_json(400, {"error": "invalid_json"})
            return

        if self.path == "/api/heartbeat":
            with STATE_LOCK:
                STATE["telemetry"] = body
                STATE["last_seen"] = time.time()
                cmd = STATE["pending_command"]
                STATE["pending_command"] = ""
            self._send_json(200, {"ok": True, "command": cmd})
            return

        if self.path == "/api/command":
            cmd = str(body.get("command", "")).strip().lower()
            if cmd not in ("pause", "resume", "closeall"):
                self._send_json(400, {"error": "invalid_command"})
                return
            with STATE_LOCK:
                STATE["pending_command"] = cmd
            self._send_json(200, {"ok": True, "queued": cmd})
            return

        self._send_json(404, {"error": "not_found"})

    def log_message(self, format, *args):
        print(f"[Bridge] {self.address_string()} - {format % args}")


if __name__ == "__main__":
    print(f"SmartGoldGridPro Bridge running on http://{HOST}:{PORT}")
    print(f"API Key: {API_KEY}")
    server = ThreadingHTTPServer((HOST, PORT), BridgeHandler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nBridge stopped.")
