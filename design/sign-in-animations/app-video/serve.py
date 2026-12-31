"""Serves a folder and saves the frames the export page sends back.   python3 serve.py folder port"""
import http.server, os, re, sys
os.chdir(sys.argv[1]); os.makedirs('frame', exist_ok=True)
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_POST(self):
        name = self.path.lstrip('/')
        if not re.fullmatch(r'frame/\d{4}\.jpg', name): return self.send_error(400)
        data = self.rfile.read(int(self.headers['Content-Length']))
        with open(name, 'wb') as f: f.write(data)
        self.send_response(204); self.end_headers()
    def log_message(self, *_): pass
http.server.ThreadingHTTPServer.request_queue_size = 64
http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[2])), Handler).serve_forever()
