#!/bin/sh
# 美国线路兜底切换（原旁路由项目 26.11.15 实机：机场 4 个美国节点全掉线后，
# 「美国自动」仍停在已死的节点上，[备] 节点健康却不被选中；「美国策略」被手动钉在
# 死节点上同理）。由 cron 触发，只改这两个组的选中项，不动订阅、不动规则。
# 核心未运行 / 取不到面板密码 / 订阅里没有这两个组时直接退出。日志：/tmp/us_failover.log
#
# 判断依据只有一条：mihomo 的 /group/<组>/delay 只会为测试成功的节点返回正整数延迟。
# 当前节点不在该结果里（或延迟为 0）即视为死节点。

LOG='/tmp/us_failover.log'
TEST_URL='https%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204'
# 组名 URL 编码（中文必须转义，否则 API 返回 404）
G_AUTO='%E7%BE%8E%E5%9B%BD%E8%87%AA%E5%8A%A8'   # 美国自动（url-test）
G_POLICY='%E7%BE%8E%E5%9B%BD%E7%AD%96%E7%95%A5' # 美国策略（select）

log() { echo "$(date '+%F %T') $*" >>"$LOG"; }

# 防重入：优先使用内核 flock（SIGTERM/SIGKILL 不留死锁）；无 flock 环境回退 mkdir
LOCK='/tmp/.us_failover.lock'
if command -v flock >/dev/null 2>&1; then
	exec 9>"$LOCK"
	flock -n 9 || exit 0
else
	mkdir "$LOCK.d" 2>/dev/null || exit 0
	trap 'rmdir "$LOCK.d" 2>/dev/null' EXIT INT TERM
fi

if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 204800 ]; then : > "$LOG"; fi

{ pidof clash >/dev/null 2>&1 || pgrep -f '[c]lash_meta' >/dev/null 2>&1; } || exit 0
P="$(uci -q get openclash.config.dashboard_password 2>/dev/null)"
[ -n "$P" ] || P="$(uci -q get openclash.@openclash[0].dashboard_password 2>/dev/null)"
[ -n "$P" ] || exit 0
CN_PORT="$(uci -q get openclash.config.cn_port 2>/dev/null)"
case "$CN_PORT" in ''|*[!0-9]*) CN_PORT=9090 ;; esac
API="http://127.0.0.1:${CN_PORT}"
A="Authorization: Bearer $P"

# 组不存在时 curl 会拿到 404/空，统一按「本订阅没有该组」跳过
_auto="$(curl -s -m4 -H "$A" "$API/proxies/$G_AUTO" 2>/dev/null)"
case "$_auto" in *'"now"'*) ;; *) exit 0 ;; esac
_now="$(printf '%s' "$_auto" | sed -n 's/.*"now":"\([^"]*\)".*/\1/p')"
[ -n "$_now" ] || exit 0

# 单次延迟测试同时服务两个组：「美国自动」的成员就是全部美国节点
_map="$(curl -s -m25 -H "$A" "$API/group/$G_AUTO/delay?url=$TEST_URL&timeout=4000&expected=204" 2>/dev/null)"
case "$_map" in
	''|*'"message":'*)
		log "美国自动: 延迟测试无结果/报错，保持 $_now"
		exit 0
		;;
esac

# 提取全部正延迟（>0）存活节点名（每行一个，字面匹配，避免 [优]/[备] 等正则元字符误判）
_alive_all="$(printf '%s' "$_map" | tr -d '{}' | tr ',' '\n' \
	| sed -n 's/^"\([^"]*\)":\([1-9][0-9]*\)$/\1/p')"

_is_alive() {
	[ -n "$_alive_all" ] && printf '%s\n' "$_alive_all" | grep -qxF -- "$1"
}

if ! _is_alive "$_now"; then
	# 1) 美国自动：当前节点已死 → 切到组内存活节点（优先独享/备用，其次任意存活节点）
	_candidates="$(printf '%s\n' "$_alive_all" | grep -vxF -- "$_now")"
	_target="$(printf '%s\n' "$_candidates" | grep -E 'US-Oracle|\[备\]' | head -n1)"
	[ -n "$_target" ] || _target="$(printf '%s\n' "$_candidates" | head -n1)"
	if [ -n "$_target" ]; then
		if curl -s -m5 -o /dev/null -w '%{http_code}' -X PUT -H "$A" \
			-H 'Content-Type: application/json' --data "{\"name\":\"$_target\"}" \
			"$API/proxies/$G_AUTO" | grep -q '^204$'; then
			log "美国自动: 切换 $_now -> $_target"
		else
			log "美国自动: 切换失败 $_now -> $_target"
		fi
	else
		log "美国自动: 无存活节点，保持 $_now"
	fi
fi

# 2) 美国策略：被钉在一个属于「美国自动」、但已经死掉的节点上 → 切回「美国自动」
_policy="$(curl -s -m4 -H "$A" "$API/proxies/$G_POLICY" 2>/dev/null)"
_pnow="$(printf '%s' "$_policy" | sed -n 's/.*"now":"\([^"]*\)".*/\1/p')"
if [ -n "$_pnow" ] && [ "$_pnow" != "美国自动" ]; then
	if printf '%s' "$_auto" | grep -Fq -- "\"$_pnow\"" && ! _is_alive "$_pnow"; then
		if curl -s -m5 -o /dev/null -w '%{http_code}' -X PUT -H "$A" \
			-H 'Content-Type: application/json' --data '{"name":"美国自动"}' \
			"$API/proxies/$G_POLICY" | grep -q '^204$'; then
			log "美国策略: 节点 $_pnow 已死，切回 美国自动"
		else
			log "美国策略: 切换失败 $_pnow -> 美国自动"
		fi
	fi
fi

exit 0
