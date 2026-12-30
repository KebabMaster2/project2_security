#!/usr/bin/env python3
import http.server
import os
import re
import subprocess
import threading
import time
from pathlib import Path

STATE_FILE = Path(__file__).resolve().parent / "latest_metrics.prom"
METRICS = {
    "fiveg_probe_rtt_ms": "NaN",
    "fiveg_probe_packet_loss_pct": "100",
    "fiveg_probe_http_connect_seconds": "NaN",
    "fiveg_probe_http_response_seconds": "NaN",
    "fiveg_probe_http_up": "0",
}
LOCK = threading.Lock()


def probe_loop():
    while True:
        try:
            p = subprocess.run(
                ["docker", "exec", "scenario-b-tools", "ping", "-I", "uesimtun0", "-c", "3", "-i", "0.2", "-W", "1", "10.20.6.20"],
                capture_output=True, text=True, timeout=5
            )
            m_loss = re.search(r"(\d+(?:\.\d+)?)% packet loss", p.stdout)
            m_rtt = re.search(r"rtt min/avg/max/mdev = [\d.]+/([\d.]+)/", p.stdout)
            loss = m_loss.group(1) if m_loss else "100"
            rtt = m_rtt.group(1) if m_rtt else "NaN"

            c = subprocess.run(
                ["docker", "exec", "scenario-b-tools", "curl", "--interface", "uesimtun0", "-o", "/dev/null", "-s", "--connect-timeout", "2", "--max-time", "3", "-w", "%{http_code} %{time_connect} %{time_total}", "http://10.20.6.20:80/"],
                capture_output=True, text=True, timeout=5
            )
            parts = c.stdout.strip().split()
            if len(parts) == 3 and parts[0] == "200":
                http_up, conn_s, tot_s = "1", parts[1], parts[2]
            else:
                http_up, conn_s, tot_s = "0", "NaN", "NaN"

            with LOCK:
                METRICS["fiveg_probe_rtt_ms"] = rtt
                METRICS["fiveg_probe_packet_loss_pct"] = loss
                METRICS["fiveg_probe_http_connect_seconds"] = conn_s
                METRICS["fiveg_probe_http_response_seconds"] = tot_s
                METRICS["fiveg_probe_http_up"] = http_up
        except Exception:
            with LOCK:
                METRICS["fiveg_probe_http_up"] = "0"
        time.sleep(2)


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            self.send_response(404)
            self.end_headers()
            return
        lines = []
        with LOCK:
            for k, v in METRICS.items():
                lines.append(f"# TYPE {k} gauge")
                lines.append(f"{k} {v}")
        if STATE_FILE.exists():
            lines.append(STATE_FILE.read_text(encoding="utf-8"))
        body = ("\n".join(lines) + "\n").encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        return


if __name__ == "__main__":
    t = threading.Thread(target=probe_loop, daemon=True)
    t.start()
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 9101), Handler)
    print("[OK] 5G E2E Probe Exporter listening on :9101/metrics")
    server.serve_forever()
