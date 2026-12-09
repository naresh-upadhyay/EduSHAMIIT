import http.server
import os
import socketserver
import subprocess

PORT = int(os.environ.get("PORT", "8080"))


def _is_egress_alive() -> bool:
    """Verify the LiveKit egress worker process is running inside the container."""
    try:
        res = subprocess.run(
            ["pgrep", "-f", "egress"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=2,
        )
        return res.returncode == 0
    except Exception:
        return False


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if _is_egress_alive():
            self.send_response(200)
            self.send_header("Content-type", "text/plain")
            self.end_headers()
            self.wfile.write(b"OK")
        else:
            self.send_response(503)
            self.send_header("Content-type", "text/plain")
            self.end_headers()
            self.wfile.write(b"UNHEALTHY: egress process not running")


with socketserver.TCPServer(("", PORT), Handler) as httpd:
    print(f"Health server listening on port {PORT}")
    httpd.serve_forever()
