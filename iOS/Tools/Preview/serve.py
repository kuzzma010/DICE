"""Local, temporary offline preview. Never serves files from the repository."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory
import ipaddress
import secrets
import sys
import time

root = Path(__file__).resolve().parent
host = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
if not ipaddress.IPv4Address(host).is_private or host == "0.0.0.0":
    raise SystemExit("Use the LAN address of this Mac.")
token = secrets.token_urlsafe(24)
page = (root / "index.html").read_bytes()


class Preview(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, content, kind="text/plain"):
        self.send_response(status)
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'")
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def do_GET(self):
        if self.path == "/" and self.headers.get("Host") == address:
            return self.reply(200, page, "text/html")
        self.reply(404, b"")

    def do_POST(self):
        if (self.path != "/play" or self.headers.get("Host") != address or
                self.headers.get("Origin") != "http://" + address or
                not secrets.compare_digest(self.headers.get("Authorization", "").encode(), ("Bearer " + token).encode())):
            return self.reply(403, b"")
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 16384:
                raise ValueError()
            result = run([binary], input=self.rfile.read(size), capture_output=True, timeout=3)
            if result.returncode or not result.stdout:
                raise ValueError()
            self.reply(200, result.stdout, "application/json")
        except Exception:
            self.reply(400, b"")


class Server(HTTPServer):
    def get_request(self):
        sock, addr = super().get_request()
        sock.settimeout(4)
        return sock, addr


with TemporaryDirectory() as tmp:
    binary = str(Path(tmp) / "dice")
    run(["swiftc", str(root.parents[1] / "DICE/Core/Game.swift"), str(root / "Preview.swift"), "-o", binary], check=True)
    with Server((host, 0), Preview) as server:
        address = f"{host}:{server.server_port}"
        print(f"http://{address}/#{token}", flush=True)
        server.timeout = 3
        expiry = time.time() + 86400
        while time.time() < expiry:
            server.handle_request()
