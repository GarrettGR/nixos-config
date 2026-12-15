"""Prometheus exporter for a Baytech RPC3-NC, over telnet.

The unit's SNMP agent only refreshes its power reading when someone runs
`status` on the telnet console, so this runs `status` itself on every
scrape: log in, read the status screen, log out. Read-only: it never sends
anything else. The RPC allows one console session at a time; a scrape that
finds it in use fails (baytech_up 0) rather than waiting.

Usage: baytech-exporter --listen ADDR:PORT --target HOST [--user NAME]
A password, if the unit has one, comes from $BAYTECH_PASSWORD.
"""

import argparse
import os
import re
import socket
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240

# Scrapes come every 15s; Prometheus gives up after 10s. A session at
# 10 Mbps half-duplex takes ~1-3s.
DEADLINE = 8.0

READINGS = [
    # (metric, help, regex on the status screen)
    ("baytech_power_watts",
     "Average real power through the whole unit, in 1 W steps.",
     r"Average Power:\s*([\d.]+)\s*Watts"),
    ("baytech_voltage_volts",
     "True RMS voltage.",
     r"True RMS Voltage:\s*([\d.]+)\s*Volts"),
    ("baytech_current_amperes",
     "True RMS current through the whole unit, in 0.1 A steps.",
     r"True RMS Current:\s*([\d.]+)\s*Amps"),
    ("baytech_current_max_amperes",
     "Highest current detected since the unit's maximum was last cleared.",
     r"Maximum Detected:\s*([\d.]+)\s*Amps"),
    ("baytech_temperature_celsius",
     "Internal temperature.",
     r"Internal Temperature:\s*([\d.]+)\s*C"),
]
BREAKER = re.compile(r"Circuit Breaker:\s*(\w+)")
OUTLET = re.compile(r"^\s*(\d+)\)\.\.\.(.*?)\s*:\s*(On|Off)\b", re.M)
PROMPT = re.compile(rb"\n[^\r\n>]*>\s*$")


class Session:
    """One telnet session, refusing every option the unit proposes."""

    def __init__(self, host, deadline):
        self.deadline = deadline
        self.sock = socket.create_connection(
            (host, 23), timeout=self.remaining())
        self.text = bytearray()

    def remaining(self):
        left = self.deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError("deadline passed")
        return left

    def _feed(self, data):
        i = 0
        while i < len(data):
            b = data[i]
            if b != IAC:
                self.text.append(b)
                i += 1
                continue
            cmd = data[i + 1] if i + 1 < len(data) else None
            if cmd in (DO, DONT, WILL, WONT):
                if i + 2 < len(data):
                    opt = data[i + 2]
                    if cmd == DO:
                        self.sock.sendall(bytes([IAC, WONT, opt]))
                    elif cmd == WILL:
                        self.sock.sendall(bytes([IAC, DONT, opt]))
                i += 3
            elif cmd == SB:
                end = data.find(bytes([IAC, SE]), i)
                i = end + 2 if end >= 0 else len(data)
            elif cmd == IAC:
                self.text.append(IAC)
                i += 2
            else:
                i += 2

    def expect(self, pattern):
        """Read until the text received so far ends matching pattern."""
        while not pattern.search(self.text):
            self.sock.settimeout(self.remaining())
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("connection closed by the unit")
            self._feed(chunk)
        text = self.text.decode("latin-1")
        self.text.clear()
        return text

    def send(self, line):
        self.sock.sendall(line.encode("latin-1") + b"\r\n")

    def close(self):
        self.sock.close()


LOGIN = re.compile(rb"(user name:|Password:|Enter request:)\s*$", re.I)


def read_status(host, user, password):
    s = Session(host, time.monotonic() + DEADLINE)
    try:
        text = s.expect(LOGIN)
        if "Enter request:" in text:
            # The access menu: the RPC is held by another session.
            s.send("X")
            raise RuntimeError("RPC in use by another session")
        s.send(user)
        text = s.expect(re.compile(PROMPT.pattern + rb"|Password:\s*$"))
        if text.rstrip().endswith("Password:"):
            if password is None:
                raise RuntimeError("unit asks for a password; "
                                   "set BAYTECH_PASSWORD")
            s.send(password)
            text = s.expect(re.compile(PROMPT.pattern + rb"|name:\s*$"))
            if text.rstrip().endswith("name:"):
                raise RuntimeError("login refused")
        s.send("status")
        status = s.expect(PROMPT)
        s.send("logout")
        return status
    finally:
        s.close()


def parse(status):
    """Status screen -> list of (metric, help, labels, value)."""
    out = []
    for name, help_, pattern in READINGS:
        m = re.search(pattern, status)
        if m is None:
            raise ValueError(f"no {name} in the status screen")
        out.append((name, help_, {}, float(m.group(1))))
    m = BREAKER.search(status)
    if m is None:
        raise ValueError("no circuit breaker state in the status screen")
    out.append(("baytech_breaker_good",
                "1 if the unit reports its circuit breaker as Good.",
                {}, 1.0 if m.group(1).lower() in ("good", "on") else 0.0))
    outlets = OUTLET.findall(status)
    if not outlets:
        raise ValueError("no outlets in the status screen")
    for number, oname, state in outlets:
        out.append(("baytech_outlet_on", "1 if the outlet is switched on.",
                    {"outlet": number, "name": oname.strip()},
                    1.0 if state == "On" else 0.0))
    return out


def escape(value):
    return (value.replace("\\", "\\\\").replace("\n", "\\n")
            .replace('"', '\\"'))


def render(samples):
    lines, seen = [], set()
    for name, help_, labels, value in samples:
        if name not in seen:
            seen.add(name)
            lines.append(f"# HELP {name} {help_}")
            lines.append(f"# TYPE {name} gauge")
        lbl = ",".join(f'{k}="{escape(v)}"' for k, v in labels.items())
        lines.append(f"{name}{{{lbl}}} {value:g}" if lbl
                     else f"{name} {value:g}")
    return "\n".join(lines) + "\n"


def scrape(args):
    start = time.monotonic()
    error = None
    try:
        samples = parse(read_status(args.target, args.user,
                                    os.environ.get("BAYTECH_PASSWORD")))
        up = 1.0
    except Exception as e:  # any failure is a failed scrape, not a crash
        samples, up, error = [], 0.0, f"{type(e).__name__}: {e}"
    samples += [
        ("baytech_up", "1 if the unit's status screen was read and parsed.",
         {}, up),
        ("baytech_scrape_duration_seconds",
         "Time taken to read the status screen.", {},
         time.monotonic() - start),
    ]
    return render(samples), error


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--listen", required=True, help="ADDR:PORT")
    p.add_argument("--target", required=True, help="the unit's address")
    p.add_argument("--user", default="admin")
    args = p.parse_args()
    addr, port = args.listen.rsplit(":", 1)

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/metrics":
                self.send_error(404, "metrics are at /metrics")
                return
            body, error = scrape(args)
            if error:
                self.log_message("scrape of %s failed: %s",
                                 args.target, error)
            data = body.encode()
            self.send_response(200)
            self.send_header("Content-Type",
                             "text/plain; version=0.0.4; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_request(self, code="-", size="-"):
            pass  # one line per scrape every 15s is noise; errors still log

    # Single-threaded on purpose: scrapes never overlap, so the exporter
    # never competes with itself for the RPC's one console session.
    HTTPServer((addr, int(port)), Handler).serve_forever()


if __name__ == "__main__":
    main()
