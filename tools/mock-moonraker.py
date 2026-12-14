#!/usr/bin/env python3
# A tiny stand-in for Moonraker, to try the widget without a Klipper printer:
#   tools/mock-moonraker.py some.gcode [seconds per loop]
# then set "moonrakerUrl": "http://127.0.0.1:7125" for the widget. It serves one file printing in a loop.
import json, sys, time, re, os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs, unquote

GCODE = sys.argv[1]
NAME = "parts/duschhallare.gcode"
DATA = open(GCODE, "rb").read()
SIZE = len(DATA)
ZS = []  # (byte offset, z) at each ;Z: marker
off = 0
for line in DATA.split(b"\n"):
    if line.startswith(b";Z:"):
        ZS.append((off, float(line[3:])))
    off += len(line) + 1
T0 = time.time()
LOOP = int(sys.argv[2]) if len(sys.argv) > 2 else 120

def status():
    p = ((time.time() - T0) % LOOP) / LOOP
    pos = int(p * SIZE)
    z = 0.0
    for o, zz in ZS:
        if o > pos: break
        z = zz
    return {"result": {"eventtime": time.time(), "status": {
        "print_stats": {"state": "printing", "filename": NAME, "print_duration": p * 3000, "info": {"total_layer": None, "current_layer": None}, "message": ""},
        "virtual_sdcard": {"progress": p, "file_position": pos, "is_active": True},
        "extruder": {"temperature": 249.6, "target": 250.0},
        "heater_bed": {"temperature": 69.8, "target": 70.0},
        "toolhead": {"position": [120.0, 118.0, z, 1000.0]},
        "display_status": {"progress": p}}}}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body, ctype="application/json"):
        self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        u = urlparse(self.path)
        if u.path == "/printer/objects/query":
            return self.send(200, json.dumps(status()).encode())
        if u.path == "/server/files/metadata":
            if parse_qs(u.query).get("filename", [""])[0] != NAME: return self.send(404, b'{"error":"no file"}')
            return self.send(200, json.dumps({"result": {"filename": NAME, "size": SIZE, "estimated_time": 3198, "layer_height": 0.2, "first_layer_height": 0.2, "object_height": 41.0, "layer_count": 205}}).encode())
        if u.path == "/server/files/gcodes/" + "/".join(NAME.split("/")) or unquote(u.path) == "/server/files/gcodes/" + NAME:
            return self.send(200, DATA, "text/plain")
        self.send(404, b'{"error":"not found"}')

ThreadingHTTPServer(("127.0.0.1", 7125), H).serve_forever()
