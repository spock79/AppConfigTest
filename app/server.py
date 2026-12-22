"""Minimal service that shows the current config over HTTP."""
import json
import os
import signal
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def _read_json(path):
    with open(path, encoding="utf-8-sig") as f:
        return json.load(f)


class Store:
    def __init__(self, app_dir):
        self.app_dir = app_dir
        self._data = {"config": {}, "meta": None}
        self.reload()

    def reload(self):
        """Re-read the files. On a bad config, keep the last good values."""
        try:
            config = _read_json(os.path.join(self.app_dir, "config.json"))
            try:
                meta = _read_json(os.path.join(self.app_dir, "config.meta"))
            except FileNotFoundError:
                meta = None
        except (OSError, ValueError) as err:
            print("reload failed: %s" % err, file=sys.stderr, flush=True)
            return False
        self._data = {"config": config, "meta": meta}
        return True

    def snapshot(self):
        return self._data


def make_server(store, port):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/":
                self.send_error(404)
                return
            body = json.dumps(store.snapshot()).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass  # a Windows service may have no console to log to

    return ThreadingHTTPServer(("0.0.0.0", port), Handler)


def main():
    store = Store(os.environ["POC_APP_DIR"])
    if hasattr(signal, "SIGHUP"):
        signal.signal(signal.SIGHUP, lambda *_: store.reload())
    make_server(store, int(os.environ.get("POC_APP_PORT", "8080"))).serve_forever()


if __name__ == "__main__":
    main()
