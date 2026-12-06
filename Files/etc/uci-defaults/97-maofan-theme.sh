#!/bin/sh
# MaoFan（猫点饭）主题激活。
#
# 主题包自带的 /etc/uci-defaults/30-luci-theme-maofan 只登记 luci.themes.Maofan，
# 不改当前主题（上游刻意做成「安装不激活」），所以固件里需要这里显式设默认主题。
# uci-defaults 只在首启执行一次；sysupgrade -n 刷机后 /etc/config 为空，必然执行。
#
# 主题文件缺失时直接退出，保持上游默认主题，避免设成空白页面。

[ -d /www/luci-static/maofan ] || exit 0

uci -q set luci.themes.Maofan='/luci-static/maofan'
uci -q set luci.main.mediaurlbase='/luci-static/maofan'
uci commit luci

rm -f /tmp/luci-indexcache.*
exit 0
