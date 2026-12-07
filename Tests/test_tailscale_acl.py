"""Tailscale 面板 Logs 页的 ACL 回归防护。

报错：PermissionError: access to command denied by ACL。

根因链：
  log.js 先 fs.stat('/sbin/logread') 探测路径 → rpcd 的 file.stat 返回的是
  软链解析后的真实路径 /usr/libexec/logread-ubox → 视图拿这个路径去 fs.exec_direct
  → 包自带 ACL 只授权了 "/sbin/logread -e tailscale"，命令串对不上，必被拒。

实测（同一 LuCI 会话）：
  file.exec /sbin/logread              → 0
  file.exec /usr/libexec/logread-ubox  → 6 (PermissionError)

修法：整份 ACL 走 Files 覆盖层，同时授权软链路径和真实路径。
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ACL = ROOT / "Files/usr/share/rpcd/acl.d/luci-app-tailscale.json"
DEFAULTS = ROOT / "Files/etc/uci-defaults/96-tailscale-panel-fix.sh"


class TailscaleAclTest(unittest.TestCase):
    def test_overlay_acl_valid(self):
        data = json.loads(ACL.read_text(encoding="utf-8"))
        self.assertIn("luci-app-tailscale", data)

    def test_logread_paths_authorized(self):
        files = json.loads(ACL.read_text(encoding="utf-8"))[
            "luci-app-tailscale"]["read"]["file"]
        for key in (
            "/sbin/logread",
            "/sbin/logread -e *",
            "/usr/libexec/logread-ubox -e tailscale",
            "/usr/libexec/logread-ubox -e *",
        ):
            with self.subTest(key=key):
                self.assertTrue(files.get(key), "缺少授权: %s" % key)

    def test_acl_ships_via_overlay_not_runtime_sed(self):
        text = DEFAULTS.read_text(encoding="utf-8")
        # 覆盖层文件存在时，首启脚本不该再去 sed 改 JSON（曾经改坏过）
        self.assertIn("Files/usr/share/rpcd/acl.d/luci-app-tailscale.json", text)
        self.assertNotIn("sed -i 's#^", text)


if __name__ == "__main__":
    unittest.main()
