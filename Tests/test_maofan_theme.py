"""MaoFan（猫点饭）主题接线回归防护。

主题包自带的 /etc/uci-defaults/30-luci-theme-maofan 只登记 luci.themes.Maofan，
刻意不激活（上游设计），所以固件必须自己设 luci.main.mediaurlbase，否则刷完机
仍是 bootstrap。

本测试锁住四件事：
  1. Config 选了四件套（theme + app + data + stun），并保留 bootstrap 作兜底
  2. workflow 的 WRT_THEME 是 maofan（Settings.sh 靠它把 luci 集合的
     luci-theme-bootstrap 依赖改写成 luci-theme-maofan）
  3. Packages.sh 从正确仓库拉包（独立目录 ./.maofan-src 克隆并补齐 init 执行位）
  4. 首启脚本设 mediaurlbase，且带「主题文件缺失就跳过」的保护
"""
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GENERAL = ROOT / "Config/GENERAL.txt"
WORKFLOW = ROOT / ".github/workflows/QCA-ALL.yml"
PACKAGES = ROOT / "Scripts/Packages.sh"
DEFAULTS = ROOT / "Files/etc/uci-defaults/97-maofan-theme.sh"


class MaofanThemeTest(unittest.TestCase):
    def test_packages_selected(self):
        text = GENERAL.read_text(encoding="utf-8")
        for pkg in ("luci-theme-maofan", "luci-app-maofan", "maofan-data", "maofan-stun"):
            with self.subTest(pkg=pkg):
                self.assertIn("CONFIG_PACKAGE_%s=y" % pkg, text)
        # 兜底主题：主题文件异常时还能从 LuCI 切回去
        self.assertIn("CONFIG_PACKAGE_luci-theme-bootstrap=y", text)

    def test_workflow_theme(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertRegex(text, r"(?m)^\s*WRT_THEME:\s*maofan\s*$")

    def test_package_source(self):
        text = PACKAGES.read_text(encoding="utf-8")
        self.assertIn("huladabang/luci-theme-maofan.git", text)
        # 必须 clone 到独立目录：clone 目录名与主题包同名，用 UPDATE_PACKAGE 的
        # pkg 模式会被随后的 rm -rf ./luci-theme-maofan 连主题一起删掉
        self.assertIn("./.maofan-src", text)
        for pkg in ("luci-theme-maofan", "luci-app-maofan", "maofan-data", "maofan-stun"):
            with self.subTest(pkg=pkg):
                self.assertIn(pkg, text)
        self.assertNotIn('UPDATE_PACKAGE "maofan"', text)
        # init 脚本必须补执行位：上游 maofan-data 里是 0644，procd 不启动采集器
        self.assertIn("*/etc/init.d/*", text)
        self.assertIn("chmod 755", text)

    def test_first_boot_activation(self):
        text = DEFAULTS.read_text(encoding="utf-8")
        self.assertIn("luci.main.mediaurlbase='/luci-static/maofan'", text)
        # 主题文件不在时不得把界面设成空白
        self.assertIn("/www/luci-static/maofan", text)

    def test_defaults_script_executable(self):
        mode = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-s",
             "Files/etc/uci-defaults/97-maofan-theme.sh"],
            capture_output=True, text=True).stdout.split()
        self.assertTrue(mode, "脚本未被 git 跟踪")
        self.assertEqual(mode[0], "100755")


if __name__ == "__main__":
    unittest.main()
