import json
import os
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "app"))
import server  # noqa: E402


class ServerTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = tmp.name
        self.write("config.json", '{"greeting": "hello"}')

    def write(self, name, text):
        with open(os.path.join(self.dir, name), "w", encoding="utf-8") as f:
            f.write(text)

    def serve(self, store):
        httpd = server.make_server(store, 0)
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        self.addCleanup(httpd.server_close)
        self.addCleanup(httpd.shutdown)
        return "http://127.0.0.1:%d" % httpd.server_address[1]

    def test_get_returns_config_and_meta(self):
        self.write("config.meta", '{"label": "r-001"}')
        url = self.serve(server.Store(self.dir))
        with urllib.request.urlopen(url + "/") as r:
            body = json.load(r)
        self.assertEqual(body, {"config": {"greeting": "hello"}, "meta": {"label": "r-001"}})

    def test_other_paths_are_404(self):
        url = self.serve(server.Store(self.dir))
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            urllib.request.urlopen(url + "/nope")
        self.assertEqual(ctx.exception.code, 404)
        ctx.exception.close()

    def test_missing_meta_is_null(self):
        self.assertIsNone(server.Store(self.dir).snapshot()["meta"])

    def test_reload_picks_up_change(self):
        store = server.Store(self.dir)
        self.write("config.json", '{"greeting": "new"}')
        self.assertTrue(store.reload())
        self.assertEqual(store.snapshot()["config"]["greeting"], "new")

    def test_reload_keeps_last_good_on_corrupt_file(self):
        store = server.Store(self.dir)
        self.write("config.json", "{not json")
        self.assertFalse(store.reload())
        self.assertEqual(store.snapshot()["config"]["greeting"], "hello")


if __name__ == "__main__":
    unittest.main()
