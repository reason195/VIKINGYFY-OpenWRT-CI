#!/bin/sh
# 自定义项：IPv6 WAN 放行 SSH(22) 与 LuCI(80/443)、硬件流卸载 + FullCone6、wan 区域 forward=DROP。
# 区域/默认规则及各软件包 include（qcanssecm/nikki/openclash/homeproxy）均由软件包自行管理，
# 不在此烘焙，随包更新自动继承。
exec 2>/dev/null
# --- defaults: 硬件流卸载 + fullcone6 ---
# 关键：fw4 的 resolve_offload_devices() 先判断 flow_offloading（软件开关），
# 未开启则直接返回空、根本不会生成 flowtable —— 只设 flow_offloading_hw 是无效的。
# 必须两个都开：软件开关负责生成 flowtable + flow offload 规则，硬件开关在其上加 flags offload。
# 内核不支持硬件卸载时 fw4 会自动回退为软件卸载，不会报错断网。
uci -q delete firewall.@defaults[0].flow_offloading
uci set firewall.@defaults[0].flow_offloading='1'
uci -q delete firewall.@defaults[0].flow_offloading_hw
uci set firewall.@defaults[0].flow_offloading_hw='1'
uci -q delete firewall.@defaults[0].fullcone6
uci set firewall.@defaults[0].fullcone6='1'
# --- wan 区域 forward 改 DROP（默认 REJECT） ---
i=0
while [ -n "$(uci -q get firewall.@zone[$i])" ]; do
    [ "$(uci -q get firewall.@zone[$i].name)" = "wan" ] && {
        uci set firewall.@zone[$i].forward='DROP'
        break
    }
    i=$((i + 1))
done
# --- 放行规则（幂等：keep_config=1 升级重跑时不重复追加） ---
if ! uci -q show firewall | grep -q "\.name='Allow-WAN-SSH-v6'"; then
    uci add firewall rule >/dev/null
    uci set firewall.@rule[-1].name='Allow-WAN-SSH-v6'
    uci set firewall.@rule[-1].src='wan'
    uci set firewall.@rule[-1].family='ipv6'
    uci set firewall.@rule[-1].proto='tcp'
    uci set firewall.@rule[-1].dest_port='22'
    uci set firewall.@rule[-1].target='ACCEPT'
fi

if ! uci -q show firewall | grep -q "\.name='Allow-WAN-LuCI-v6'"; then
    uci add firewall rule >/dev/null
    uci set firewall.@rule[-1].name='Allow-WAN-LuCI-v6'
    uci set firewall.@rule[-1].src='wan'
    uci set firewall.@rule[-1].family='ipv6'
    uci set firewall.@rule[-1].proto='tcp'
    uci add_list firewall.@rule[-1].dest_port='80'
    uci add_list firewall.@rule[-1].dest_port='443'
    uci set firewall.@rule[-1].target='ACCEPT'
fi

uci commit firewall
exit 0
