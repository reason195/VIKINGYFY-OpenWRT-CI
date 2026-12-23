#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#对 find 结果执行 sed：结果为空时不调用，避免 sed -i 无文件入参报错（find 目录不存在时静默跳过）
sed_safe() { # $1=sed 表达式，其余=文件列表
	local expr="$1"; shift
	[ -n "$*" ] && sed -i "$expr" "$@"
}

#移除luci-app-attendedsysupgrade
sed_safe "/attendedsysupgrade/d" $(find ./feeds/luci/collections/ -type f -name "Makefile")
#修改默认主题
sed_safe "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" $(find ./feeds/luci/collections/ -type f -name "Makefile")
#修改immortalwrt.lan关联IP
sed_safe "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $(find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js")
#添加编译日期标识
LUCI_STATUS_JS=$(find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js")
sed_safe "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" $LUCI_STATUS_JS
#校验替换已生效：WRT_MARK 取自 GitHub 用户名，含特殊字符会破坏上面 sed 表达式（静默失败则报错阻断）
if [ -n "$LUCI_STATUS_JS" ] && ! grep -Fq "/ $WRT_MARK-$WRT_DATE" $LUCI_STATUS_JS; then
	echo "ERROR: 编译日期标识替换未生效（WRT_MARK/WRT_DATE 含 sed 特殊字符？）"
	exit 1
fi

WIFI_SH=$(find ./target/linux/{mediatek/filogic,qualcommax}/base-files/etc/uci-defaults/ -type f -name "*set-wireless.sh" 2>/dev/null | head -n 1)
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if [ -f "$WIFI_SH" ]; then
	#修改WIFI名称
	sed -i "s/BASE_SSID='.*'/BASE_SSID='$WRT_SSID'/g" $WIFI_SH
	#修改WIFI密码
	sed -i "s/BASE_WORD='.*'/BASE_WORD='$WRT_WORD'/g" $WIFI_SH
elif [ -f "$WIFI_UC" ]; then
	#修改WIFI名称
	sed -i "s/ssid='.*'/ssid='$WRT_SSID'/g" $WIFI_UC
	#修改WIFI密码
	sed -i "s/key='.*'/key='$WRT_WORD'/g" $WIFI_UC
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#无WIFI配置标志：
#WRT_WIFI 已由 WRT-CORE.yml「Initialization Values」单点定义（完整 if/else），此处不再重复赋值，
#避免同名 GITHUB_ENV 后写覆盖 + 步骤顺序隐式依赖的脆弱设计（仅影响 release 描述文字）

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#无WIFI配置调整Q6大小
	if [[ "${WRT_CONFIG,,}" == *"wifi"* && "${WRT_CONFIG,,}" == *"no"* ]]; then
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi

	# qca-ssdk 热重启修复：上游 05-12 把 ssdk 升到 win.nss.1.1.r35（d9a19649），该版本新增了
	# .shutdown 处理器，重启时停止 mac/sw 同步工作，导致 warm reset 后路由器起不来（必须断电恢复，
	# 见 VIKINGYFY/OpenWRT-CI#351「05/10之后的60xx-wifi-no版本升级出现重启异常问题」）。
	# 旧版 ssdk 无 shutdown 处理器、重启正常——本补丁移除 shutdown 处理器恢复旧版行为（最小改动）。
	SSDK_PATCH_DIR="./package/qca-nss/qca-ssdk/patches"
	if [ -d "$SSDK_PATCH_DIR" ] && [ -f "$GITHUB_WORKSPACE/Scripts/patches/qca-ssdk-012-drop-ssdk-shutdown-handler.patch" ]; then
		cp -f "$GITHUB_WORKSPACE/Scripts/patches/qca-ssdk-012-drop-ssdk-shutdown-handler.patch" "$SSDK_PATCH_DIR/"
		echo "qca-ssdk warm-reboot fix patch installed!"
	else
		echo "WARN: qca-ssdk 目录或补丁不存在，跳过热重启修复（上游结构可能已变更）"
	fi
fi

#引入自定义文件（路由器配置覆盖，合并进固件根文件系统）
if [ -d "$GITHUB_WORKSPACE/Files" ]; then
	echo "Copying custom files to rootfs overlay..."
	mkdir -p ./files
	cp -rf $GITHUB_WORKSPACE/Files/. ./files/
	#敏感文件权限修正（git 只保留可执行位，需恢复 0600）
	for _secfile in ./files/etc/shadow ./files/etc/ppp/chap-secrets ./files/etc/buffy-notify.conf; do
		[ -f "$_secfile" ] && chmod 600 "$_secfile"
	done
	#脚本执行位兜底：cron / fw4 include / init / openclash 钩子 / uci-defaults 直接执行，
	#git 索引漏 644 会烤进固件导致静默失败（rc=126 无告警）；acme dnsapi 插件一并兜底
	chmod +x ./files/usr/share/buffy/*.sh ./files/usr/lib/acme/client/dnsapi/*.sh \
		./files/etc/init.d/* ./files/etc/fw4-*.sh ./files/etc/rc.local \
		./files/etc/openclash/custom/*.sh ./files/etc/uci-defaults/*.sh 2>/dev/null || true
fi

#固件版本标识：写入本次构建的 release tag，供路由器端 auto_upgrade.sh 在 last_tag 丢失
#（配置被 sysupgrade -n 清空）时自愈基线，避免"把最新版本当基线"造成永久落后一版。
#tag 规则必须与 WRT-CORE.yml「Release Firmware」的 tag_name 完全一致。
if [ -n "$WRT_DATE" ]; then
	mkdir -p ./files/etc
	printf '%s\n' "$WRT_CONFIG-$WRT_INFO-$WRT_BRANCH-$WRT_DATE" > ./files/etc/buffy-version
	echo "buffy-version: $(cat ./files/etc/buffy-version)"
else
	echo "WARN: WRT_DATE 为空，跳过写入 /etc/buffy-version（路由器端退回旧基线行为）"
fi

#==== 敏感配置注入（GitHub Secrets，占位符见 Files/ 内 @@XXX@@）====
#注：未设置的 secret 会直接中断构建，避免产出带占位符的坏固件
inject_secret() {
	local PLACEHOLDER="$1" VALUE="$2" REQUIRED="${3:-1}"
	# 用 python3 做字面替换（无正则/转义陷阱，密码可含任意特殊字符）
	if [ -z "$VALUE" ] && [ "$REQUIRED" = "1" ]; then
		echo "ERROR: 缺少必需的 GitHub Secret: $PLACEHOLDER（请在仓库 Settings → Secrets 中配置）"
		exit 1
	fi
	if [ -z "$VALUE" ]; then
		echo "WARN: 未配置可选 Secret $PLACEHOLDER，占位符置空（相关功能静默跳过）"
		PLACEHOLDER="$PLACEHOLDER" python3 - <<'PYEOF'
import os, pathlib
ph = os.environ["PLACEHOLDER"]
for p in pathlib.Path("./files").rglob("*"):
    if not p.is_file():
        continue
    try:
        s = p.read_text(encoding="utf-8")
    except (UnicodeDecodeError, OSError):
        continue
    if ("@@" + ph + "@@") in s:
        p.write_text(s.replace("@@" + ph + "@@", ""), encoding="utf-8")
        print(f"blanked {ph}")
PYEOF
		return 0
	fi
	PLACEHOLDER="$PLACEHOLDER" VALUE="$VALUE" python3 - <<'PYEOF'
import os, pathlib
ph = os.environ["PLACEHOLDER"]
val = os.environ["VALUE"]
for p in pathlib.Path("./files").rglob("*"):
    if not p.is_file():
        continue
    try:
        s = p.read_text(encoding="utf-8")
    except (UnicodeDecodeError, OSError):
        continue  # 二进制文件（如 dropbear 密钥）跳过
    if ("@@" + ph + "@@") in s:
        p.write_text(s.replace("@@" + ph + "@@", val), encoding="utf-8")
        print(f"injected {ph} -> {p}")
PYEOF
}

inject_secret "PPPOE_USERNAME" "$PPPOE_USERNAME"
inject_secret "PPPOE_PASSWORD" "$PPPOE_PASSWORD"
inject_secret "DDNS_TOKEN" "$DDNS_TOKEN"
inject_secret "HP_ADDRESS" "$HP_ADDRESS"
inject_secret "HP_UUID" "$HP_UUID"
# 告警通道（可选）：缺失时占位符置空、路由器侧静默跳过，不阻断构建
inject_secret "TELEGRAM_BOT_TOKEN" "$TELEGRAM_BOT_TOKEN" 0
inject_secret "TELEGRAM_CHAT_ID" "$TELEGRAM_CHAT_ID" 0
# sing-box 入站密钥（可选）：缺失时置空，Shadowsocks 入站失效（不再烧入明文密钥）
inject_secret "SINGBOX_SS_PASSWORD" "$SINGBOX_SS_PASSWORD" 0
# Tailscale 预认证密钥（可选）：写入 /etc/config/tailscale 的 authkey，首启由面板 helper
# 自动 tailscale up；缺失时置空，只装不登录（需进 LuCI 手动授权一次）。
# 建议在 Tailscale 后台建 Reusable（不带 Ephemeral）的 key：重刷/换机不会留下孤立节点。
inject_secret "TAILSCALE_AUTHKEY" "$TAILSCALE_AUTHKEY" 0

#root 密码：生成 crypt 哈希写入 shadow（与 OpenWrt 默认 $5$ 格式一致；经 stdin 传密防前导 '-' 被当作参数）
if [ -n "$ROUTER_ROOT_PASSWORD" ]; then
	ROOT_HASH=$(printf '%s\n' "$ROUTER_ROOT_PASSWORD" | openssl passwd -5 -stdin)
	if [ -z "$ROOT_HASH" ]; then
		echo "ERROR: openssl passwd -5 生成 root 密码哈希失败，终止构建！"
		exit 1
	fi
	python3 - "$ROOT_HASH" <<'PYEOF' || exit 1
import sys, pathlib
h = sys.argv[1]
p = pathlib.Path("./files/etc/shadow")
s = p.read_text(encoding="utf-8")
out = []
replaced = False
for line in s.splitlines():
    if line.startswith("root:"):
        parts = line.split(":")
        # parts[0]=root, parts[1]=旧哈希, parts[2:]=:20646:0:99999:7:::
        out.append("root:" + h + ":" + ":".join(parts[2:]))
        replaced = True
    else:
        out.append(line)
if not replaced:
    print("ERROR: ./files/etc/shadow 中未找到 root: 行", file=sys.stderr)
    sys.exit(1)
p.write_text("\n".join(out) + "\n", encoding="utf-8")
print("injected ROUTER_ROOT_PASSWORD -> shadow")
PYEOF
else
	echo "ERROR: 缺少必需的 GitHub Secret: ROUTER_ROOT_PASSWORD（请在仓库 Settings → Secrets 中配置）"
	exit 1
fi

#残留占位符检查（应无输出）
#排除构建期预置的第三方运行资产 files/etc/nikki/run（Geo 数据库二进制 + Zashboard 前端：
#JS 里的 @@iterator、mmdb/dat 字节串都会命中裸 @@，不是我们的占位符）；
#-I 跳过其余二进制文件，避免随机字节误报。
LEFT=$(find ./files -type f -not -path './files/etc/nikki/run/*' -print0 2>/dev/null \
	| xargs -0 -r grep -Il "@@" 2>/dev/null)
if [ -n "$LEFT" ]; then
	echo "ERROR: 仍有未替换的占位符残留于: $LEFT"
	exit 1
fi

echo "Secrets injected successfully!"
