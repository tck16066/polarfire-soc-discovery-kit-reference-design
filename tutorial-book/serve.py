#!/usr/bin/env python3
"""
Simple HTTP server for the FPGA book with proper MIME types for Tcl files.
Run this and access the book via http://localhost:8000 instead of file://
"""
import http.server
import socketserver
import os
import sys

PORT = 8000
os.chdir(os.path.dirname(os.path.abspath(__file__)))

class TclHTTPRequestHandler(http.server.SimpleHTTPRequestHandler):
    def guess_type(self, path):
        if path.endswith('.tcl'):
            return 'text/plain'
        return super().guess_type(path)

    def end_headers(self):
        # Add CORS headers to allow fetch() from file:// origin
        self.send_header('Access-Control-Allow-Origin', '*')
        super().end_headers()

if __name__ == '__main__':
    with socketserver.TCPServer(("", PORT), TclHTTPRequestHandler) as httpd:
        print(f"Serving FPGA book at http://localhost:{PORT}")
        print("Press Ctrl+C to stop")
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nServer stopped")