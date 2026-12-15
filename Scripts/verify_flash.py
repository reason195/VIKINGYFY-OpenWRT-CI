#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
#
# verify_flash.py — 校验已刷入路由器的固件与本仓库 Files/ 的一致性（含 secret 脱敏）。
#
# 用法：
#   python3 Scripts/verify_flash.py                     # 默认 192.168.1.1 root/root
#   python3 Scripts/verify_flash.py --host 10.0.0.1 --user admin --password xxxx
#   ROUTER_HOST=... ROUTER_USER=... ROUTER_PASSWORD=... python3 Scripts/verify_flash.py
#
# 依赖：pip install paramiko（仅在本地运行，不会被编译进固件）。
#
# 比对逻辑：
#   1. 固件一致性：把 Files/ 下每个文件与路由器 /rom（只读出厂层）比对。
#      - 含 @@SECRET@@ 占位符的文件做脱敏比对（占位符匹配任意值【含空注入】，并检查无占位符泄漏）；
#      - 构建期会与包默认合并/追加的文件（shadow）按「本地内容须按序出现在路由器中」比对；
#      - uci-defaults 脚本首启即被消费，跳过（改由运行时 uci 状态体现）；
#      - 其余文件逐字节比对（CRLF/LF 归一化）；
#      - git 索引为 100755 的文件额外校验路由器 /rom 侧执行位（Windows 工作区读不到真实
#        权限位，故以 git 索引为准；曾因 644 烤入固件导致 proxy_watch cron 静默失败）。
#   2. 运行时漂移：/etc 与 /rom 的差异仅作提示（openclash/apk 会改写运行时文件，属正常）。
#   3. 关键运行时状态：OpenClash 核心/规则集/DNS/防火墙等抽查。
#
# 退出码：0 = 固件一致性全部通过；1 = 存在不一致（运行时漂移不计入）。

import argparse
import errno
import os
import re
import shlex
import subprocess
import sys

try:
    import paramiko
except ImportError:
    paramiko = None

try:
    sys.stdout.reconfigure(encoding="utf-8")  # 避免 Windows GBK 控制台崩溃
except Exception:
    pass

SECRET_RE = re.compile(r"@@[A-Z0-9_]+@@")

# 首启即被 uci-defaults 消费，路由器上不存在（一致性由运行时 uci 状态体现）
SKIP_ON_ROUTER = {
    "etc/uci-defaults/90-buffy-dropbear.sh",
    "etc/uci-defaults/91-buffy-uhttpd.sh",
    "etc/uci-defaults/92-buffy-firewall.sh",
    "etc/uci-defaults/93-buffy-openclash.sh",
    "etc/uci-defaults/94-buffy-credentials.sh",
    "etc/uci-defaults/96-tailscale-panel-fix.sh",
    "etc/uci-defaults/97-maofan-theme.sh",
}

# 构建期会与软件包默认配置合并/追加的文件：路由器上可能多出重复块或追加的包用户行。
# 比对方式退化为「本地每一行须按序出现在路由器文件中」（见 line_subset）。
MERGE_FILES = {
    "etc/shadow",  # 构建时追加 avahi/ntp/dbus/dnsmasq/logd/sing-box/ubus 等包用户
    # 构建时 Scripts/openclash_sub_domains.py 从 MihomoPro.yaml 推导订阅域名后追加，
    # 路由器侧比仓库多出自动生成的尾部条目（本地行仍按序全部就位）。
    "etc/openclash/custom/openclash_custom_fake_filter.list",
    "etc/openclash/custom/openclash_custom_domain_dns_policy.list",
}

# 连接管理：全程复用一条会话，但刚刷机重启后路由器 SSH/网络可能抖动导致会话死亡，
# 此时自动重连，避免后续命令全部读到空值、把「会话断了」误报成「固件不一致」。
_SSH = {}


def ssh_cli(force=False):
    if not force:
        cli = _SSH.get("cli")
        t = cli.get_transport() if cli is not None else None
        if t is not None and t.is_active():
            return cli
    for x in (_SSH.get("sftp"), _SSH.get("cli")):
        try:
            if x is not None:
                x.close()
        except Exception:
            pass
    cli = paramiko.SSHClient()
    cli.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    cli.connect(_SSH["host"], username=_SSH["user"], password=_SSH["password"],
                timeout=10, banner_timeout=10, auth_timeout=10)
    if not force:
        print("[warn] SSH 会话失效，已自动重连")
    _SSH["cli"], _SSH["sftp"] = cli, None
    return cli


def ssh_sftp():
    if _SSH.get("sftp") is None:
        _SSH["sftp"] = ssh_cli().open_sftp()
    return _SSH["sftp"]


def norm(b: bytes) -> bytes:
    return b.replace(b"\r\n", b"\n")


def local_bytes(files_dir: str, rel: str) -> bytes:
    with open(os.path.join(files_dir, rel), "rb") as f:
        return f.read()


def router_bytes(path: str):
    for attempt in range(2):
        try:
            with ssh_sftp().open(path, "rb") as f:
                return f.read()
        except IOError as ex:
            if getattr(ex, "errno", None) == errno.ENOENT:
                return None
            # 非 ENOENT（如 SFTP 通道中断）：强制重连一次后再试
            _SSH["sftp"] = None
            if attempt == 0:
                ssh_cli(force=True)
            else:
                return None
    return None


def git_index_mode(files_dir: str, rel: str):
    """读 git 索引记录的文件模式（Windows 工作区读不到真实权限位）；不在 git 仓库或未跟踪时返回 None。"""
    try:
        out = subprocess.run(
            ["git", "-C", os.path.dirname(files_dir), "ls-files", "-s", "--", f"Files/{rel}"],
            capture_output=True, text=True, timeout=15,
        ).stdout.strip()
        return out.split()[0] if out else None
    except Exception:
        return None


def mask_root_hash(line: str) -> str:
    """把 shadow root 行的密码哈希字段替换为固定 token（两侧同步，密码由 secret 注入，不可比对）。"""
    if line.startswith("root:"):
        parts = line.split(":")
        if len(parts) > 1:
            parts[1] = "HASH"
        return ":".join(parts)
    return line


def line_subset(local_lines, router_lines) -> bool:
    """local 是否按序出现在 router 中（允许 router 多出额外行，用于合并文件比对）。"""
    it = iter(router_lines)
    return all(any(line == r for r in it) for line in local_lines)


def compare_secret(local_text: str, router_text: str):
    """脱敏比对：占位符匹配任意值（含空——可选 secret 未配置时构建期置空）；额外检查路由器侧无 @@ 残留。"""
    pat = "^" + SECRET_RE.sub(r".*?", re.escape(local_text)) + "$"
    if re.search(pat, router_text, re.DOTALL):
        return "OK" if "@@" not in router_text else "FAIL(占位符泄漏)"
    return "FAIL(结构不一致)"


def compare_file(files_dir: str, rel: str):
    lb = norm(local_bytes(files_dir, rel))
    rb = router_bytes("/rom/" + rel)
    if rb is None:
        return "SKIP(路由器无此文件)", f"路由器出厂层不存在 /rom/{rel}"
    rb = norm(rb)

    if rel in MERGE_FILES:
        lt = lb.decode("utf-8", "replace").split("\n")
        rt = rb.decode("utf-8", "replace").split("\n")
        if rel == "etc/shadow":
            lt = [mask_root_hash(x) for x in lt]
            rt = [mask_root_hash(x) for x in rt]
        if line_subset(lt, rt):
            extra = len(rt) - len(lt)
            return "OK(合并)", f"本地 {len(lt)} 行全部就位" + (f"，路由器多 {extra} 行（包默认追加）" if extra > 0 else "")
        missing = [x for x in lt if x not in rt]
        if missing:
            return "FAIL(合并)", "缺失行: " + " | ".join(x[:60] for x in missing[:5])
        return "FAIL(合并)", "行顺序不一致（所有本地行均存在但相对顺序不符）"

    lt = lb.decode("utf-8", "replace")
    rt = rb.decode("utf-8", "replace")

    if SECRET_RE.search(lt):
        status = compare_secret(lt, rt)
        return status, "secret 占位符已注入、结构一致" if status == "OK" else ""

    if lb == rb:
        return "OK", "逐字节一致"

    for i, (a, b) in enumerate(zip(lb, rb)):
        if a != b:
            return "FAIL(内容差异)", f"首个差异 @字节 {i}: 本地={lb[max(0,i-24):i+24]!r} 路由器={rb[max(0,i-24):i+24]!r}"
    return "FAIL(长度差异)", f"本地 {len(lb)} 字节 vs 路由器 {len(rb)} 字节"


def run(cmd, timeout=15):
    try:
        _, out, err = ssh_cli().exec_command(cmd, timeout=timeout)
        return out.read().decode("utf-8", "replace").strip(), err.read().decode("utf-8", "replace").strip()
    except Exception as ex:
        # 下一次调用会因 transport 失活触发重连；本次先如实报告错误
        return "", f"EXEC-ERR: {ex}"


def uci_dump(config):
    """解析 `uci show <config>` 输出为 key -> value（多值 list 项返回 list）。"""
    out, _ = run(f"uci show {config} 2>/dev/null", timeout=20)
    d = {}
    for line in out.splitlines():
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        vals = re.findall(r"'([^']*)'", v)
        d[k] = vals if len(vals) > 1 else (vals[0] if vals else v)
    return d


def find_named_section(d, type_prefix, name):
    """按 name 选项定位匿名段（如 firewall rule/zone），返回段 key（含索引）。"""
    for k, v in d.items():
        m = re.match(rf"^{re.escape(type_prefix)}\[(\d+)\]\.name$", k)
        if m and v == name:
            return f"{type_prefix}[{m.group(1)}]"
    return None


def check_dns_servers(d):
    """@dns_servers 必须恰好是 93 重建的四段（顺序、类型、分组都要对）。"""
    expected = [
        ("1", "udp", "119.29.29.29", "default"),
        ("1", "udp", "223.5.5.5", "default"),
        ("1", "https", "dns.cloudflare.com/dns-query", "nameserver"),
        ("1", "https", "dns.google/dns-query", "nameserver"),
    ]
    sections = sorted(
        (key for key in d if re.fullmatch(r"openclash\.@dns_servers\[\d+\]", key)),
        key=lambda key: int(key.split("[")[1][:-1]),
    )
    actual = [tuple(d.get(f"{key}.{opt}") for opt in ("enabled", "type", "ip", "group"))
              for key in sections]
    if actual == expected and all(d[key] == "dns_servers" for key in sections):
        return []
    return [f"dns_servers 期望 {expected} 实得 {actual}"
            "（检查 uci set 是否为单参数 key=value，且没有空段或字面引号）"]


def check_openclash_runtime():
    """读 clash 进程实际使用的运行配置（-f），校验覆写钩子与防泄漏链路是否生效。"""
    pids, error = run("pidof clash")
    if error or not re.fullmatch(r"\d+", pids):
        return False, "无法确定唯一 Clash 进程: " + (error or pids or "未运行")
    cmdline = router_bytes(f"/proc/{pids}/cmdline")
    if not cmdline:
        return False, "无法读取 Clash 进程参数"
    args = cmdline.decode("utf-8", "replace").rstrip("\0").split("\0")
    if "-f" not in args or args.index("-f") + 1 >= len(args):
        return False, "Clash 进程参数缺少 -f 配置路径"
    config_path = args[args.index("-f") + 1]
    # UCI config_path 指向订阅原稿；只有进程的 -f 才是经过覆写的运行配置。
    ruby = '''
v = YAML.load_file(ARGV[0])
def check(name, cond)
  puts(cond ? "PASS #{name}" : "FAIL #{name}")
end
providers = v['proxy-providers']
bad = providers.is_a?(Hash) ? providers.select { |_, p| p.is_a?(Hash) && p.dig('override', 'client-fingerprint') != 'chrome' }.keys : []
check('client-fingerprint', !v.key?('global-client-fingerprint') && bad.empty?)
dns = v['dns'] || {}
check('dns.cache-size', dns['cache-size'] == 4096)
check('dns.listen', dns['listen'] == '127.0.0.1:7874')
check('dns.respect-rules', dns['respect-rules'] == true)
check('dns.nameserver', Array(dns['nameserver']) == ['https://dns.cloudflare.com/dns-query', 'https://dns.google/dns-query'])
check('dns.default-nameserver', Array(dns['default-nameserver']) == ['119.29.29.29', '223.5.5.5'])
fake = Array(dns['fake-ip-filter'])
fake_need = ['+.tohno-0.top', '+.de5.net', '+.github.com', '+.jsdelivr.net', '+.duckdns.org', '+.telegram.org', '+.catalog.openclaw.ai', '+.miwifi.com', '+.market.xiaomi.com', '+.push.apple.com', '+.docker.io',
             '+.tailscale.com', '+.tailscale.io', '+.tailscale.net']
check('dns.fake-ip-filter', fake_need.all? { |d| fake.include?(d) })
policy = dns['nameserver-policy'] || {}
direct = ['https://doh.pub/dns-query', 'https://dns.alidns.com/dns-query']
policy_need = ['+.tohno-0.top', '+.de5.net', '+.github.com', '+.jsdelivr.net', 'reason195.duckdns.org']
covered = policy_need.all? do |domain|
  policy.any? { |key, servers| key.to_s.split(',').map(&:strip).include?(domain) && (Array(servers) & direct).any? }
end
check('dns.nameserver-policy', covered)
entries = policy.to_a
cn = entries.index { |k, _| k.to_s.split(',').map(&:strip).include?('geosite:cn') }
overseas = ['https://dns.cloudflare.com/dns-query', 'https://dns.google/dns-query']
gp_need = ['+.googleapis.cn', '+.xn--ngstr-lra8j.com', '+.gvt1.com', 'dl.google.com']
gp_ok = gp_need.all? do |domain|
  idx = entries.index { |k, servers| k.to_s.split(',').map(&:strip).include?(domain) && (Array(servers) & overseas).any? }
  idx && (cn.nil? || idx < cn)
end
check('dns.nameserver-policy.google-play', gp_ok)
rules = Array(v['rules'])
ts_rules = ['DOMAIN-SUFFIX,tailscale.com,DIRECT', 'DOMAIN-SUFFIX,tailscale.io,DIRECT',
            'DOMAIN-SUFFIX,tailscale.net,DIRECT']
check('rules.tailscale-direct', ts_rules.all? { |r| rules.include?(r) })
groups = Array(v['proxy-groups'])
default = groups.find { |g| g.is_a?(Hash) && g['name'] == '默认代理' }
auto = groups.find { |g| g.is_a?(Hash) && g['name'] == '自动选择' }
us = groups.find { |g| g.is_a?(Hash) && g['name'] == '美国优先' }
# 订阅含「美国自动」时钩子会插 fallback「美国优先」；不含则退回中性「自动选择」首项。
# 两种都算合格，但首项必须等于其中之一，避免退回「香港策略」这类地区组卡死的旧形态。
want_first = us ? '美国优先' : '自动选择'
check('proxy-groups.default-first', default && Array(default['proxies']).first == want_first)
auto_ok = auto && auto['type'] == 'url-test' && auto['include-all'] == true && auto['filter'].to_s.include?('DIRECT') && auto['filter'].to_s.include?('REJECT')
check('proxy-groups.auto-select', auto_ok)
us_proxies = us ? Array(us['proxies']) : []
us_ok = us.nil? || (us['type'] == 'fallback'
                    && (us_proxies == ['美国自动', '自动选择'] || us_proxies == ['美国自动', '自动选择', '备用策略'])
                    && us['url'].to_s.start_with?('http'))
check('proxy-groups.us-first', us_ok)
puts 'CHECK_COMPLETE'
'''
    out, error = run("ruby -ryaml -rYAML -I /usr/share/openclash -E UTF-8 -e "
                     + shlex.quote(ruby) + " " + shlex.quote(config_path), timeout=30)
    lines = out.splitlines()
    ok = (not error and lines and lines[-1] == "CHECK_COMPLETE"
          and all(line.startswith("PASS ") for line in lines[:-1]))
    return ok, f"配置={config_path}; " + "; ".join(lines) + (f"; {error}" if error else "")


RUNTIME_CHECKS = [
    ("固件版本", "cat /etc/openwrt_release"),
    ("内核", "uname -a"),
    ("OpenClash 关键项", "uci show openclash 2>/dev/null | grep -E 'en_mode|operation_mode|redirect_dns|enable_respect_rules|core_type|core_version|github_address_mod|enable_geoip_dat|enable_custom_domain_dns_server|custom_domain_dns_server|enable_custom_dns|custom_name_policy|append_wan_dns|append_default_dns|store_fakeip|dnsmasq_noresolv|skip_proxy_address|disable_masq_cache|custom_fakeip_filter|china_ip_route|log_level|enable=|config_path'"),
    ("核心与规则集", "ls -la /etc/openclash/core/clash_meta 2>/dev/null; ls /etc/openclash/rule_provider/ 2>/dev/null | wc -l; wc -c /etc/openclash/config/MihomoPro.yaml 2>/dev/null"),
    ("clash 进程与端口", "pidof clash; netstat -tln 2>/dev/null | grep -E ':(9090|7890|7891|7893|7874)'"),
    ("开机自检", "ls -la /etc/.openclash-bootstrap-done 2>/dev/null; cat /tmp/boot_selfcheck.log 2>/dev/null | tail -3"),
    ("dnsmasq 关键项", "uci get dhcp.@dnsmasq[0].cachesize; uci get dhcp.@dnsmasq[0].strictorder; uci get dhcp.@dnsmasq[0].quietdhcp; uci get dhcp.@dnsmasq[0].rebind_domain; uci get dhcp.@dnsmasq[0].noresolv; grep -m2 -E '^server=' /tmp/etc/dnsmasq.conf.* 2>/dev/null; ls /tmp/dnsmasq.*.d/60-fallback.conf /tmp/dnsmasq.d/60-fallback.conf 2>/dev/null"),
    ("防火墙", "uci show firewall 2>/dev/null | grep -E 'Allow-WAN|flow_offloading|fullcone|ts_snat'"),
    ("Tailscale", "uci show tailscale 2>/dev/null | grep -E 'enabled|accept_dns|advertise_routes|hostname'; tailscale ip -4 2>/dev/null; nft list chain inet fw4 srcnat 2>/dev/null | grep -c '100.64.0.0/10 masquerade'"),
    ("uhttpd / DDNS", "uci show uhttpd 2>/dev/null | grep -E 'redirect_https|listen_https'; uci show ddns 2>/dev/null | grep -E 'ip_interface|enabled|lookup_host'"),
    ("运行时 crontab", "cat /etc/crontabs/root 2>/dev/null"),
]


def check_uci_defaults():
    """校验 4 个首启即消费的 uci-defaults 脚本的运行时效果，返回 [(脚本, ok, 详情)]。"""
    results = []

    # 90-buffy-dropbear.sh：解绑 lan 接口，允许经 WAN(IPv6) SSH
    d = uci_dump("dropbear")
    bound = [k for k in d if "Interface" in k]
    results.append(("90-buffy-dropbear.sh", not bound,
                    "Interface/DirectInterface 已解绑" if not bound else f"仍存在接口绑定: {bound}"))

    # 91-buffy-uhttpd.sh：LuCI 不强制 HTTPS 跳转（LAN 走 HTTP），保留 443 监听供域名 + LE 证书访问
    d = uci_dump("uhttpd")
    rh = d.get("uhttpd.main.redirect_https")
    lh = d.get("uhttpd.main.listen_https")
    if not isinstance(lh, list):
        lh = [lh]
    ok = rh is None and "0.0.0.0:443" in lh and "[::]:443" in lh
    results.append(("91-buffy-uhttpd.sh", ok,
                    f"redirect_https={rh!r}(应为None，即无强制跳转) listen_https={lh!r}"))

    # 92-buffy-firewall.sh：硬件流卸载 + fullcone6 + wan forward=DROP + WAN v6 放行 SSH/LuCI
    d = uci_dump("firewall")
    fo = d.get("firewall.@defaults[0].flow_offloading")
    foh = d.get("firewall.@defaults[0].flow_offloading_hw")
    fc6 = d.get("firewall.@defaults[0].fullcone6")
    wan_sec = find_named_section(d, "firewall.@zone", "wan")
    wan_fwd = d.get(f"{wan_sec}.forward") if wan_sec else None
    ssh_sec = find_named_section(d, "firewall.@rule", "Allow-WAN-SSH-v6")
    luci_sec = find_named_section(d, "firewall.@rule", "Allow-WAN-LuCI-v6")
    ssh_ok = bool(ssh_sec and d.get(f"{ssh_sec}.src") == "wan"
                  and d.get(f"{ssh_sec}.family") == "ipv6" and d.get(f"{ssh_sec}.proto") == "tcp"
                  and d.get(f"{ssh_sec}.dest_port") == "22" and d.get(f"{ssh_sec}.target") == "ACCEPT")
    luci_dp = d.get(f"{luci_sec}.dest_port") if luci_sec else None
    luci_ok = bool(luci_sec and d.get(f"{luci_sec}.src") == "wan"
                   and d.get(f"{luci_sec}.family") == "ipv6" and d.get(f"{luci_sec}.proto") == "tcp"
                   and luci_dp and set(luci_dp) == {"80", "443"}
                   and d.get(f"{luci_sec}.target") == "ACCEPT")
    ok = fo == "1" and foh == "1" and fc6 == "1" and wan_fwd == "DROP" and ssh_ok and luci_ok
    results.append(("92-buffy-firewall.sh", ok,
                    f"flow_offloading={fo} hw={foh} fullcone6={fc6} wan.forward={wan_fwd} "
                    f"SSHv6={'✓' if ssh_ok else '✗'} LuCIv6={'✓' if luci_ok else '✗'}"))

    # 93-buffy-openclash.sh：核心/规则/订阅/时刻表/凭据等运行时选项
    d = uci_dump("openclash")
    expected = {
        "en_mode": "fake-ip", "operation_mode": "fake-ip", "redirect_dns": "1",
        "enable_respect_rules": "1", "log_level": "error", "china_ip_route": "1",
        "core_type": "Meta", "core_version": "linux-arm64",
        "github_address_mod": "https://testingcf.jsdelivr.net/", "enable_geoip_dat": "1",
        "enable_custom_domain_dns_server": "1", "custom_domain_dns_server": "223.5.5.5",
        "enable_custom_dns": "1", "custom_name_policy": "1",
        "append_wan_dns": "0", "append_default_dns": "0",
        "enable_redirect_dns": "1", "store_fakeip": "1", "dnsmasq_noresolv": "1",
        "custom_fakeip_filter": "1", "skip_proxy_address": "1",
        "enable_meta_sniffer": "1", "enable_meta_sniffer_pure_ip": "1",
        "geo_auto_update": "1", "geoip_auto_update": "1", "geosite_auto_update": "1",
        "geoasn_auto_update": "1", "chnr_auto_update": "1",
        "disable_quic_go_gso": "1", "default_dashboard": "zashboard",
        "chnr_custom_url": "https://ispip.clang.cn/all_cn.txt",
        "chnr6_custom_url": "https://ispip.clang.cn/all_cn_ipv6.txt",
    }
    for name, hour in (("geo", "0"), ("geosite", "2"), ("geoip", "1"), ("geoasn", "3"), ("chnr", "4")):
        expected[f"{name}_update_day_time"] = hour
        expected[f"{name}_update_week_time"] = "1"
    mism = [f"{k}: 期望{v!r}≠实际{d.get('openclash.config.' + k)!r}"
            for k, v in expected.items() if d.get("openclash.config." + k) != v]
    mism.extend(check_dns_servers(d))
    # 内置覆写模块必须已登记并启用（sysupgrade -n 清空 /etc/config 后由本脚本重新登记）
    mod_sec = find_named_section(d, "openclash.@config_overwrite", "OC_SelfHeal_AntiLeak")
    if not (mod_sec and d.get(mod_sec + ".enable") == "1" and d.get(mod_sec + ".type") == "file"):
        mod_enable = d.get(mod_sec + ".enable") if mod_sec else None
        mism.append(f"覆写模块 OC_SelfHeal_AntiLeak 未登记/未启用（enable={mod_enable!r}）")
    dash_pw = d.get("openclash.config.dashboard_password")
    api_sec = "openclash.@authentication[0]"
    api_en = d.get(f"{api_sec}.enabled")
    api_user = d.get(f"{api_sec}.username")
    api_pw = d.get(f"{api_sec}.password")
    # 凭据由 luci-app-openclash 自带 uci-defaults 首启随机生成（本仓库不自造），
    # 故只校验「已生成且非空」，不绑定具体值（用户可在 LuCI 里改）。
    if not dash_pw:
        mism.append("dashboard_password: 为空（luci-app-openclash 首启应生成）")
    if api_en != "1" or not api_user or not api_pw:
        mism.append(f"authentication: enabled={api_en!r} username={api_user!r} password空={not api_pw}")
    # 旧版仓库脚本自造值为 username=clash（小写）+ 24 位 hex；非空校验挡不住它，
    # 而该值存在会让上游永不重新生成，故单独提示迁移（93-buffy-openclash.sh）未生效。
    if api_user == "clash" and re.fullmatch(r"[0-9a-fA-F]{24}", api_pw or ""):
        mism.append("authentication: 仍为旧版自造值（clash + 24 位 hex），"
                    "93-buffy-openclash.sh 的迁移未生效")
    creds, _ = run("cat /etc/openclash-credentials.txt 2>/dev/null", timeout=10)
    if not creds:
        mism.append("/etc/openclash-credentials.txt: 不存在"
                    "（/etc/init.d/buffy-credentials 每次开机生成，全新刷机首启由 rc.local 兜底）")
    else:
        cred_dash = re.search(r"^dashboard_password: (\S+)$", creds, re.M)
        cred_api = re.search(r"^api_password: (\S+)$", creds, re.M)
        if not cred_dash or cred_dash.group(1) != dash_pw:
            mism.append("credentials 与 uci dashboard_password 不一致")
        if not cred_api or cred_api.group(1) != api_pw:
            mism.append("credentials 与 uci api_password 不一致")
    ok = not mism
    results.append(("93-buffy-openclash.sh", ok, "全部选项一致" if ok else "; ".join(mism[:5])))

    # 94-buffy-credentials.sh：enable /etc/init.d/buffy-credentials（每次开机刷新凭据快照）。
    # 背景（2026-09-29 实证）：/etc/rc.local 位于 /lib/upgrade/keep.d/base-files-essential，
    # sysupgrade 永久保留 → 实机 /etc/rc.local 可能仍是旧版，写在新版 rc.local 里的开机钩子
    # 在已刷机的路由器上从不执行。故正式落点改为 /etc/init.d/（不在 keep.d，新文件必随固件投放）；
    # 而 /etc/rc.d/ 同样不在 keep.d，升级后 overlay 重建会丢软链，必须由本 uci-defaults 重建。
    init_ok, _ = run("test -x /etc/init.d/buffy-credentials && echo ok", timeout=10)
    link_ok, _ = run("test -L /etc/rc.d/S99buffy-credentials && echo ok", timeout=10)
    ok = init_ok == "ok" and link_ok == "ok"
    results.append(("94-buffy-credentials.sh", ok,
                    "init 脚本可执行、S99 软链已建立" if ok else
                    f"/etc/init.d/buffy-credentials 可执行={'✓' if init_ok == 'ok' else '✗'} "
                    f"/etc/rc.d/S99buffy-credentials 软链={'✓' if link_ok == 'ok' else '✗'}"
                    "（应由 94-buffy-credentials.sh enable 建立）"))

    # 96-tailscale-panel-fix.sh：helper 补丁（tailscale0 IPv4 + exit-code）+ fw4 SNAT include 注册 + 日志页 ACL
    ts = uci_dump("tailscale")
    ts_en = ts.get("tailscale.settings.enabled")
    ts_dns = ts.get("tailscale.settings.accept_dns")
    ts_routes = ts.get("tailscale.settings.advertise_routes")
    if not isinstance(ts_routes, list):
        ts_routes = [ts_routes] if ts_routes else []
    d = uci_dump("firewall")
    snat_type = d.get("firewall.ts_snat.type")
    snat_path = d.get("firewall.ts_snat.path")
    helper, _ = run("grep -c 'TS_IP4=' /usr/sbin/tailscale_helper 2>/dev/null", timeout=10)
    snat_exec, _ = run("test -x /etc/fw4-ts-snat.sh && echo ok", timeout=10)
    acl_ok_out, _ = run("grep -q '/usr/libexec/logread-ubox' /usr/share/rpcd/acl.d/luci-app-tailscale.json 2>/dev/null && echo ok", timeout=10)
    ts_ok = ts_en == "1" and ts_dns == "0" and "192.168.1.0/24" in ts_routes
    snat_ok = snat_type == "script" and snat_path == "/etc/fw4-ts-snat.sh" and snat_exec == "ok"
    helper_ok = helper.strip() not in ("", "0")
    acl_ok = acl_ok_out == "ok"
    ok = ts_ok and snat_ok and helper_ok and acl_ok
    results.append(("96-tailscale-panel-fix.sh", ok,
                    "helper 已补 IPv4、SNAT include 已注册、ACL/路由正确" if ok else
                    f"enabled={ts_en!r} accept_dns={ts_dns!r} routes={ts_routes!r} "
                    f"ts_snat={snat_type!r}:{snat_path!r}(exec={'✓' if snat_exec == 'ok' else '✗'}) "
                    f"helper补丁={'✓' if helper_ok else '✗'} acl={'✓' if acl_ok else '✗'}"))

    # 97-maofan-theme.sh：MaoFan 主题已激活
    luci = uci_dump("luci")
    theme_base = luci.get("luci.main.mediaurlbase")
    theme_reg = luci.get("luci.themes.Maofan")
    ok = theme_base == "/luci-static/maofan" and theme_reg == "/luci-static/maofan"
    results.append(("97-maofan-theme.sh", ok,
                    f"mediaurlbase={theme_base!r} Maofan={theme_reg!r}"))

    return results


def main():
    ap = argparse.ArgumentParser(description="校验已刷入固件与本仓库 Files/ 的一致性")
    ap.add_argument("--host", default=os.environ.get("ROUTER_HOST", "192.168.1.1"))
    ap.add_argument("--user", default=os.environ.get("ROUTER_USER", "root"))
    ap.add_argument("--password", default=os.environ.get("ROUTER_PASSWORD", "root"))
    ap.add_argument("--files", default=None, help="Files/ 目录路径（默认脚本同级的 ../Files）")
    args = ap.parse_args()

    files_dir = args.files or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Files")
    files_dir = os.path.abspath(files_dir)
    if not os.path.isdir(files_dir):
        print(f"ERROR: 找不到 Files/ 目录: {files_dir}")
        return 2

    _SSH.update({"host": args.host, "user": args.user, "password": args.password})
    print(f"== 连接 {args.user}@{args.host} ==")
    try:
        ssh_cli(force=True)
    except Exception as ex:
        print(f"ERROR: SSH 连接失败: {ex}")
        return 2

    print("\n===== 1. Files/ vs /rom（固件一致性） =====")
    failures = 0
    for dirpath, _, files in os.walk(files_dir):
        for fn in files:
            rel = os.path.relpath(os.path.join(dirpath, fn), files_dir).replace(os.sep, "/")
            if rel in SKIP_ON_ROUTER:
                print(f"[SKIP] {rel}  (uci-defaults 首启已消费)")
                continue
            status, detail = compare_file(files_dir, rel)
            # 执行位校验：git 索引 755 的文件，路由器 /rom 侧也必须可执行
            if status.startswith("OK") and git_index_mode(files_dir, rel) == "100755":
                try:
                    if not ssh_sftp().stat("/rom/" + rel).st_mode & 0o111:
                        status, detail = "FAIL(无执行位)", "git 索引为 100755，但路由器 /rom 侧不可执行（cron 直接执行会 rc=126 静默失败）"
                except IOError:
                    pass  # /rom 无此文件，内容比对已报告
            mark = "✅" if status.startswith("OK") else "❌"
            print(f"{mark} [{status:<12}] {rel}")
            if detail:
                print(f"        {detail}")
            if not status.startswith("OK"):
                failures += 1

    print("\n===== 2. uci-defaults 运行时效果（首启已消费的脚本） =====")
    for script, ok, detail in check_uci_defaults():
        print(f"{'✅' if ok else '❌'} [{script}] {detail}")
        if not ok:
            failures += 1
    ok, detail = check_openclash_runtime()
    print(f"{'✅' if ok else '❌'} [Clash 运行配置] {detail}")
    if not ok:
        failures += 1

    print("\n===== 3. 运行时状态抽查 =====")
    for label, cmd in RUNTIME_CHECKS:
        o, e = run(cmd)
        print(f"--- {label}\n{o}" + (f"\n[stderr] {e}" if e else ""))

    print("\n===== 4. /etc vs /rom（运行时漂移，仅提示） =====")
    for dirpath, _, files in os.walk(files_dir):
        for fn in files:
            rel = os.path.relpath(os.path.join(dirpath, fn), files_dir).replace(os.sep, "/")
            if rel in SKIP_ON_ROUTER:
                continue
            rom, etc = router_bytes("/rom/" + rel), router_bytes("/" + rel)
            if rom is None:
                continue
            if etc is None:
                print(f"[!] {rel} 出厂有但运行时被删")
            elif norm(rom) != norm(etc):
                print(f"[~] {rel} 运行时与出厂不同（openclash/apk 改写，属正常）")

    try:
        if _SSH.get("sftp") is not None:
            _SSH["sftp"].close()
        if _SSH.get("cli") is not None:
            _SSH["cli"].close()
    except Exception:
        pass

    print("\n===== 汇总 =====")
    if failures:
        print(f"❌ 固件一致性：{failures} 项不一致（详见第 1/2 节）")
        return 1
    print("✅ 固件一致性：全部通过（Files/ 覆盖层 + uci-defaults 运行时效果）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
