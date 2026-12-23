"""回归：Settings.sh 的残留占位符检查不能把预置的第三方运行资产误判为占位符。

26.12.22 云编译失败：Handles.sh 预置 files/etc/nikki/run（Geo 数据库 + Zashboard 前端），
其中二进制字节与 Zashboard JS 里的 `@@iterator` 命中 `grep -rl "@@"`，构建在
Settings.sh 尾部报「仍有未替换的占位符残留」而中止。

护栏：
1) files/etc/nikki/run/ 下的资产（含 @@ 的 JS / 二进制）不得触发失败；
2) 其它位置的文本文件里残留 @@（未替换的 @@NAME@@ 或裸 @@）仍必须失败。
"""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SETTINGS = ROOT / "Scripts" / "Settings.sh"


def residual_check_block() -> str:
    text = SETTINGS.read_text(encoding="utf-8")
    marker = "#残留占位符检查"
    idx = text.index(marker)
    return text[idx:]


class PlaceholderResidualCheckTest(unittest.TestCase):
    def _run(self, files: dict) -> subprocess.CompletedProcess:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            (base / "files").mkdir()
            for rel, content in files.items():
                p = base / "files" / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                if isinstance(content, bytes):
                    p.write_bytes(content)
                else:
                    p.write_text(content, encoding="utf-8")
            return subprocess.run(
                ["sh", "-c", residual_check_block()],
                cwd=base, capture_output=True, text=True,
            )

    def test_nikki_preset_assets_do_not_fail(self):
        res = self._run({
            "etc/nikki/run/GeoIP.dat": b"\x00\x01@\x02@\xffbinary",
            "etc/nikki/run/Country.mmdb": b"mmdb@@bytes",
            "etc/nikki/run/ui/assets/index-CfkHQRBC.js": "r[Symbol['@@iterator']]()",
        })
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)

    def test_binary_outside_nikki_is_ignored(self):
        res = self._run({"usr/share/buffy/blob.bin": b"\x00@@\x01"})
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)

    def test_unreplaced_placeholder_still_fails(self):
        res = self._run({"etc/config/tailscale": "option authkey '@@TAILSCALE_AUTHKEY@@'\n"})
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("etc/config/tailscale", res.stdout)

    def test_stray_double_at_in_text_still_fails(self):
        res = self._run({"etc/config/foo": "# 这里是 @@ 占位符注释\n"})
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("etc/config/foo", res.stdout)


if __name__ == "__main__":
    unittest.main()
