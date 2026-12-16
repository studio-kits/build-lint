"""python -m unittest discover tests      (no Roblox account, key or internet needed)"""
import io
import json
import sys
import tempfile
import threading
import unittest
import xml.etree.ElementTree as ET
from contextlib import redirect_stderr, redirect_stdout
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "cli"), str(ROOT / "scripts")]
import build_plugin  # noqa: E402
import rbx_upload  # noqa: E402


class FakeRoblox(BaseHTTPRequestHandler):
    seen = []
    final = {}
    status = 200

    def _answer(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        FakeRoblox.seen.append((self.command, self.path, self.headers.get("x-api-key"), body))
        reply = {"operationId": "op1"} if self.command != "GET" else {"operationId": "op1", "done": True, **self.final}
        self.send_response(self.status)
        self.end_headers()
        self.wfile.write(json.dumps(reply).encode())

    do_GET = do_POST = do_PATCH = _answer

    def log_message(self, *args):
        pass


class UploadTests(unittest.TestCase):
    def setUp(self):
        FakeRoblox.seen, FakeRoblox.status = [], 200
        FakeRoblox.final = {"response": {"assetId": "42"}}
        self.server = HTTPServer(("127.0.0.1", 0), FakeRoblox)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.api = f"http://127.0.0.1:{self.server.server_port}"
        self.folder = tempfile.TemporaryDirectory()
        self.fbx = Path(self.folder.name) / "secret_folder_name.fbx"
        self.fbx.write_bytes(b"\x00\xffmesh\r\n")

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.folder.cleanup()

    def upload(self, **options):
        return rbx_upload.upload(self.fbx, "test-key", api=self.api, wait=0, **options)

    def test_new_asset(self):
        self.assertEqual(self.upload(user_id=7, name="Chair")["assetId"], "42")
        method, path, key, body = FakeRoblox.seen[0]
        self.assertEqual((method, path, key), ("POST", "/assets", "test-key"))
        self.assertIn(b'"displayName": "Chair"', body)
        self.assertIn(b"\x00\xffmesh\r\n", body)
        self.assertNotIn(b"secret_folder_name", body)
        self.assertEqual(FakeRoblox.seen[1][:2], ("GET", "/operations/op1"))

    def test_update(self):
        self.upload(update=99)
        self.assertEqual(FakeRoblox.seen[0][:2], ("PATCH", "/assets/99"))

    def test_rejected_by_roblox(self):
        FakeRoblox.final = {"error": {"message": "bad mesh"}}
        with self.assertRaisesRegex(rbx_upload.UploadError, "bad mesh"):
            self.upload(user_id=7)

    def test_http_error(self):
        FakeRoblox.status = 403
        with self.assertRaisesRegex(rbx_upload.UploadError, "403"):
            self.upload(user_id=7)

    def test_bad_input(self):
        for path, options in (("a.txt", {"user_id": 1}), ("a.fbx", {}), ("a.fbx", {"user_id": 1, "group_id": 2}),
                              ("a.wav", {"update": 5})):
            with self.subTest(path=path, options=options), self.assertRaises(rbx_upload.UploadError):
                rbx_upload.make_request(path, **options)

    def test_command_line(self):
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.dict("os.environ", clear=True), redirect_stdout(out), redirect_stderr(err):
            self.assertEqual(rbx_upload.main([str(self.fbx), "--user-id", "7", "--dry-run"]), 0)
            self.assertEqual(rbx_upload.main([str(self.fbx), "--user-id", "7"]), 1)
            self.assertEqual(rbx_upload.main(["missing.fbx", "--user-id", "7"]), 1)
        self.assertIn('"assetType": "Model"', out.getvalue())
        self.assertIn("ROBLOX_API_KEY", err.getvalue())
        self.assertEqual(FakeRoblox.seen, [])


class PluginTests(unittest.TestCase):
    def test_every_source_is_packed_unchanged(self):
        script = ET.fromstring(build_plugin.build()).find("Item")
        packed = {}
        for item in [script, *script.findall("Item")]:
            packed[item.find("Properties/string").text] = item.find("Properties/ProtectedString").text
        expected = {"BuildLint": "Plugin.server.luau", **{m: f"{m}.luau" for m in build_plugin.MODULES}}
        self.assertEqual(set(packed), set(expected))
        for name, file in expected.items():
            self.assertEqual(packed[name], (ROOT / "src" / file).read_text(encoding="utf-8"))

    def test_cdata_end_marker_survives(self):
        element = ET.fromstring("<a>" + build_plugin._cdata("x[y[1]]>2") + "</a>")
        self.assertEqual(element.text, "x[y[1]]>2")


if __name__ == "__main__":
    unittest.main()
