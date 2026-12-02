#!/usr/bin/env python3
"""Receive installer log snapshots over the private VM bridge."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import os

folder = Path(__file__).resolve().parent.parent / 'ShareFS'
folder.mkdir(exist_ok=True)


class Receiver(BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get('Content-Length', '0'))
        if self.path != '/logs' or not 0 < length <= 32 * 1024 * 1024:
            self.send_error(400)
            return
        payload = self.rfile.read(length)
        if len(payload) != length:
            self.send_error(400)
            return
        temporary = folder / 'installer-logs.tmp'
        temporary.write_bytes(payload)
        temporary.replace(folder / 'installer-logs.tar')
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'Saved\n')


address = os.environ['DSM_SHAREFS_HOST']
print(f'Receiving at http://{address}:8765/logs -> {folder}', flush=True)
HTTPServer((address, 8765), Receiver).serve_forever()
