#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# health_check.sh - 路由器全面体检（非 OpenClash 项）
# 检查：WAN 连通性(IPv4/IPv6) / DNS 解析 / DDNS 域名 / Let's Encrypt 证书 /
#       dnsmasq 上游是否被锁死为 OpenClash / 防火墙 IPv6 放行 + wan forward=DROP / 硬件流量卸载。
# 用法：手动 /usr/share/buffy/health_check.sh，或每日 cron（见 /etc/crontabs/root）。
# 任一 FAIL：退出码非 0 并推 ntfy/Telegram 告警；日志：/tmp/health_check.log

LOG="/tmp/health_check.log"

PASS=0
FAIL=0
REPORT=""

# 公共函数（log/notify/resolve/cert_expires_within 等）
. /usr/share/buffy/lib-buffy.sh

ok()  { PASS=$((PASS + 1)); REPORT="${REPORT}[OK]   $1
"; log "[OK]   $1"; echo "[OK]   $1"; }
bad() { FAIL=$((FAIL + 1)); REPORT="${REPORT}[FAIL] $1
"; log "[FAIL] $1"; echo "[FAIL] $1"; }
warn(){ REPORT="${REPORT}[WARN] $1
"; log "[WARN] $1"; echo "[WARN] $1"; }

if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 204800 ]; then : > "$LOG"; fi
log "=== health_check: start ==="

# ---- 1. WAN 连通性 ----
if ip -4 route show default 2>/dev/null | grep -q 'default'; then
	ok "IPv4 默认路由存在"
	GW=$(ip -4 route show default 2>/dev/null | awk '/^default / {for(i=1;i<NF;i++) if($i=="via"){print $(i+1); exit}}')
	if [ -z "$GW" ]; then
		# PPPoE 点对点默认路由形如 "default dev pppoe-wan scope link"（无 via 字段），从 peer 地址提取网关
		GW=$(ip -4 addr show dev pppoe-wan 2>/dev/null | awk '/peer / {for(i=1;i<NF;i++) if($i=="peer"){split($(i+1),a,"/"); print a[1]; exit}}')
	fi
	if [ -n "$GW" ] && ping -4 -c 1 -W 2 "$GW" >/dev/null 2>&1; then
		ok "IPv4 网关可达 ($GW)"
	elif [ -z "$GW" ]; then
		warn "IPv4 默认路由无 via/peer 地址，跳过网关直 ping"
	else
		bad "IPv4 网关不可达 ($GW)"
	fi
else
	bad "IPv4 默认路由缺失"
fi

if ping -4 -c 2 -W 3 223.5.5.5 >/dev/null 2>&1; then
	ok "公网 IPv4 可达 (223.5.5.5)"
else
	bad "公网 IPv4 不可达"
fi

if ip -6 addr show scope global 2>/dev/null | grep -q 'inet6'; then
	ok "已获取公网 IPv6 地址"
else
	warn "未获取公网 IPv6 地址（wan6 可能未拨上）"
fi

# IPv6 可达性必须显式指定全局源地址：本机 IPv6 默认路由全是 "default from <prefix>" 源路由
# （无裸 default），不指定源会被判 Network unreachable，产生假阳性。先取 WAN 全局地址做源。
WAN6=""
for _dev in pppoe-wan wan6 wan; do
	WAN6=$(ip -6 addr show dev "$_dev" scope global 2>/dev/null | awk '/inet6/{print $2; exit}' | cut -d/ -f1)
	[ -n "$WAN6" ] && break
done
if [ -n "$WAN6" ] && ping -6 -c 2 -W 3 -I "$WAN6" 2400:3200::1 >/dev/null 2>&1; then
	ok "公网 IPv6 可达 (2400:3200::1, 源 ${WAN6%%:*})"
elif [ -n "$WAN6" ] && ping -6 -c 2 -W 3 -I "$WAN6" 2001:4860:4860::8888 >/dev/null 2>&1; then
	ok "公网 IPv6 可达 (2001:4860:4860::8888, 源 ${WAN6%%:*})"
else
	warn "公网 IPv6 不可达（源:${WAN6:-无全局地址}）"
fi

# LAN 客户端 IPv6 出网：用 br-lan 全局地址做源 ping 外部目标。局域网设备走的是
# "default from <委托前缀>" 源路由，与路由器自身 WAN 源路由不同——单独验证避免漏报。
LAN6=""
for _dev in br-lan lan; do
	LAN6=$(ip -6 addr show dev "$_dev" scope global 2>/dev/null | awk '/inet6/{print $2; exit}' | cut -d/ -f1)
	[ -n "$LAN6" ] && break
done
if [ -z "$LAN6" ]; then
	warn "无 LAN 全局 IPv6 地址，跳过客户端出网检测"
elif ping -6 -c 2 -W 3 -I "$LAN6" 2400:3200::1 >/dev/null 2>&1; then
	ok "LAN 客户端 IPv6 出网可达 (2400:3200::1, 源 ${LAN6%%:*})"
elif ping -6 -c 2 -W 3 -I "$LAN6" 2001:4860:4860::8888 >/dev/null 2>&1; then
	ok "LAN 客户端 IPv6 出网可达 (2001:4860:4860::8888, 源 ${LAN6%%:*})"
else
	bad "LAN 客户端 IPv6 出网不可达（源 ${LAN6%%:*}）"
fi

if resolve www.baidu.com 223.5.5.5; then
	ok "DNS 解析正常 (经 223.5.5.5)"
else
	bad "DNS 解析失败 (223.5.5.5)"
fi

# ---- 2. DDNS 域名 + Let's Encrypt 证书 ----
if resolve "$DOMAIN"; then
	ok "DDNS 域名可解析 ($DOMAIN)"
else
	bad "DDNS 域名解析失败 ($DOMAIN)"
fi

if [ -f "$LEAF" ]; then
	if cert_expires_within "$LEAF" 1209600; then
		bad "LE 证书临期/过期（剩余 <=14 天）"
	else
		ok "LE 证书有效（剩余 >14 天）"
	fi
else
	bad "LE 证书缺失 ($LEAF)"
fi

# ---- 3. dnsmasq 上游防泄漏 ----
# OpenClash 运行期间 dnsmasq 只能以 127.0.0.1#7874 为唯一上游；
# 若 conf-dir 存在 60-fallback.conf（直连 223.5.5.5 等），客户端同域并发/重传时
# dnsmasq 会跳过忙碌的 7874 转给公共 DNS，造成 DNS 泄漏（26.11.24 实机证实）。
# 路径用 glob 兜底定位（本机为 /tmp/dnsmasq.<cfgid>.d，非 /tmp/dnsmasq.d）。
FALLBACK=""
for f in /tmp/dnsmasq.*.d/60-fallback.conf /tmp/dnsmasq.d/60-fallback.conf /tmp/etc/dnsmasq.d/60-fallback.conf; do
	[ -s "$f" ] && FALLBACK="$f" && break
done
if [ -n "$FALLBACK" ]; then
	bad "dnsmasq 存在直连兜底上游 ($FALLBACK)，存在 DNS 泄漏风险"
elif grep -q '^server=127.0.0.1#7874$' /tmp/etc/dnsmasq.conf.* 2>/dev/null; then
	ok "dnsmasq 唯一上游已锁定为 127.0.0.1#7874（无外部直连兜底）"
elif [ "$(uci -q get openclash.config.enable 2>/dev/null)" = "0" ] && [ ! -f /etc/.openclash-start-failed ]; then
	warn "OpenClash 已手动停用，跳过 dnsmasq 7874 上游检查"
else
	bad "dnsmasq 未指向 127.0.0.1#7874"
fi

if [ -n "$(pidof dnsmasq 2>/dev/null)" ]; then
	ok "dnsmasq 进程运行中"
else
	bad "dnsmasq 未运行"
fi

if resolve www.baidu.com 127.0.0.1; then
	ok "本地 DNS 解析正常 (127.0.0.1)"
else
	bad "本地 DNS 解析失败 (127.0.0.1)"
fi

# ---- 4. 防火墙 IPv6 放行 + wan forward ----
if nft list ruleset 2>/dev/null | grep -q 'Allow-WAN-SSH-v6'; then
	ok "IPv6 WAN SSH 放行规则存在"
else
	bad "IPv6 WAN SSH 放行规则缺失"
fi
if nft list ruleset 2>/dev/null | grep -q 'Allow-WAN-LuCI-v6'; then
	ok "IPv6 WAN LuCI 放行规则存在"
else
	bad "IPv6 WAN LuCI 放行规则缺失"
fi

FORWARD=""
i=0
while [ -n "$(uci -q get firewall.@zone[$i] 2>/dev/null)" ]; do
	if [ "$(uci -q get firewall.@zone[$i].name 2>/dev/null)" = "wan" ]; then
		FORWARD=$(uci -q get firewall.@zone[$i].forward)
		break
	fi
	i=$((i + 1))
done
if [ "$FORWARD" = "DROP" ]; then
	ok "wan 区域 forward=DROP"
else
	warn "wan 区域 forward 非 DROP（当前: ${FORWARD:-未设置}）"
fi

if [ "$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null)" = "1" ]; then
	ok "IPv6 转发已开启"
else
	bad "IPv6 转发未开启"
fi

# ---- 5. 硬件流量卸载 ----
SW=$(uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null)
HW=$(uci -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null)
if [ "$SW" = "1" ] && [ "$HW" = "1" ]; then
	ok "流量卸载开关已开启（软件+硬件）"
elif [ "$HW" = "1" ]; then
	warn "仅开硬件卸载、缺软件开关（fw4 不会生成 flowtable）"
else
	bad "流量卸载未开启（软件:${SW:-0} 硬件:${HW:-0}）"
fi

if nft list flowtables 2>/dev/null | grep -q 'flowtable'; then
	if nft list flowtable inet fw4 ft 2>/dev/null | grep -q 'flags offload'; then
		ok "nft flowtable 已创建（hardware offload）"
	else
		warn "nft flowtable 已创建（软件卸载，无 offload 标志）"
	fi
else
	warn "nft flowtable 未创建"
fi

# ---- 汇总 ----
log "=== health_check: done (PASS=$PASS FAIL=$FAIL) ==="
if [ "$FAIL" -gt 0 ]; then
	notify "路由器体检异常" "$(printf '%s' "$REPORT" | head -n 40)"
	exit 1
fi
exit 0
