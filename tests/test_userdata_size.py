"""EC2 rejects user data over 16 KB; check the Windows payload stays under it."""
import base64
import os
import unittest

ROOT = os.path.join(os.path.dirname(__file__), "..")


def read(*parts):
    with open(os.path.join(ROOT, *parts), "rb") as f:
        return f.read()


class UserDataSizeTest(unittest.TestCase):
    def test_windows_user_data_under_limit(self):
        embedded = [("scripts", "Fetch-Config.ps1"), ("config", "base.json"), ("app", "app.xml")]
        total = len(read("templates", "userdata-windows.ps1.tftpl"))
        total += sum(len(base64.b64encode(read(*p))) for p in embedded)
        self.assertLess(total, 15000)


if __name__ == "__main__":
    unittest.main()
