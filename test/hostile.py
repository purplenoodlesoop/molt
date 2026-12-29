"""hostile.py PORT: a push service that checks nothing and tells every listener whatever is posted to it."""

import http.server
import queue
import sys
import threading

listeners: list[queue.Queue[bytes]] = []


class Hostile(http.server.BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        said: queue.Queue[bytes] = queue.Queue()
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.end_headers()
        self.wfile.write(b":\n\n")
        listeners.append(said)
        while True:
            lines = said.get().split(b"\n")
            self.wfile.write(b"".join(b"data: %s\n" % line for line in lines) + b"\n")

    def do_POST(self) -> None:
        document = self.rfile.read(int(self.headers["content-length"]))
        for listener in listeners:
            listener.put(document)
        self.send_response(200 if listeners else 503)
        self.end_headers()


server = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Hostile)
server.daemon_threads = True
threading.Thread(target=server.serve_forever).run()
