# 变更记录（2027-01-02）：同步 OpenClash 全面优化（测速收敛、规则去重、接入 Facebook、正则与 NTP）

## 改动

- `Files/etc/openclash/overwrite/OC_SelfHeal_AntiLeak`：
  - `proxy-providers*`：订阅刷新 `interval` `3600 → 21600`（6h），健康检查 `interval` `180 → 600`、`lazy: true`。
  - `<proxy-groups>*`：`interval` `180 → 300`、`lazy: true`（保持主路由不关 IPv6 约定）。
- `Files/etc/openclash/custom/openclash_custom_overwrite.sh`：同步 `自动选择` 隔离「优质服务商」、`oc-cn-domain` 规则去重与 `nameserver-policy` 拆分、接入 `Facebook` / `FacebookIP`、正则修正、关闭内置 `ntp`、`github.com` 规则源走代理、`sniffer.skip-domain` 补齐 Tailscale。
- `Tests/test_openclash_overwrite_module.py`：同步更新 `OC_SelfHeal_AntiLeak` 新阈值断言。

# 变更记录（2027-01-02）：同步 DNS 防泄漏与规则集误判修复 + 升级窗口调至凌晨

**背景**：检视主路由仓库时发现与旁路由仓库（`VIKINGYFY-OpenWRT-CI-SideRouter`）存在同类 DNS 防泄漏/分流隐患：OpenClash `fake-ip-filter` 仍为黑名单模式、`geosite:cn`/`China.mrs`/`oc-cn-domain.mrs` 误收境外与测漏域名、`geosite:apple` 让海外 Apple 域名走国内 DoH、`proxy-server-nameserver` 使用明文 UDP，以及 `auto_upgrade` 仍停在白天 `10:07`。

## 改动

- `Files/etc/openclash/custom/openclash_custom_domain_dns_policy.list`：
  - 在 `geosite:cn` 之前新增 `+.whoami.akamai.net,+.browserleaks.com,cbsnewshd-lh.akamaihd.net,f24hls-i.akamaihd.net,blzddist1-a.akamaihd.net`，强制走经代理的境外 DoH（`dns.cloudflare.com` / `dns.google`）。
  - `"geosite:cn,private,apple"` 改为 `"geosite:cn,private,apple-cn"`，仅 Apple 中国域名走国内 DoH。
  - 保留主路由独有的 DDNS、订阅源与规则源条目不动。
- `Files/etc/openclash/custom/openclash_custom_overwrite.sh`：
  - 切换 `dns.fake-ip-filter-mode: rule`，置顶 Google Play 下载域名（`googleapis.cn`、`xn--ngstr-lra8j.com`、`gvt1/2/3.com`、`dl.google.com`）与上述误收域名返回 `fake-ip` 并置顶到 `rules`（`谷歌服务` / `默认代理`）。
  - 原有主路由例外（`tailscale.*`、`telegram.*`、`t.me`、`catalog.openclaw.ai`、`miwifi.com`、`market.xiaomi.com`、`push.apple.com`、`docker.io`）及既有黑名单条目均保留转为 `real-ip`。
  - `dns.proxy-server-nameserver` 升级为加密国内 DoH（`https://223.5.5.5/dns-query`、`https://1.12.12.12/dns-query`）。
- `Files/etc/crontabs/root`：`auto_upgrade.sh` 定时由 `10:07` 调整为 `04:07`（避开白天用网窗口并错开周一 `04:00` 的 `openclash_chnroute.sh`）。

## 保持差异说明（主路由 vs 旁路由）

- `OC_SelfHeal_AntiLeak` 保持不关 IPv6（符合主路由保留 IPv6 的回归断言）。
- `us_failover.sh` 维持 `* * * * *`（与 `Tests/test_us_failover.py` 断言一致）。
- `github.com` / `githubusercontent.com` / `githubassets.com` / `jsdelivr.net` 仍留在主路由首启直连列表，避免影响规则源/订阅拉取死锁（主路由自身为默认网关）。

# 变更记录（2026-12-31）：移除「美国优先」组，策略组首选对齐实机当前选择

**变更**：删除覆写钩子注入的 fallback 组「美国优先」（此前为 `默认代理` 首项）及其所有引用；`默认代理` 首项固定为跨地区 `自动选择`；各 select 策略组首选对齐旁路由 192.168.1.2 实机当前选择。

## 改动

- `Files/etc/openclash/custom/openclash_custom_overwrite.sh`：与旁路由仓库同源改动——删除「美国优先」注入整段（建组、`默认代理` 首项指向、备用策略兜底成员）；`默认代理.proxies = [自动选择] + 原成员 + [直接连接]`；备用策略段首选表 `%w[微软服务 人工智能 谷歌服务 苹果服务 社交平台]` 首项固定 `备用策略`（组内无该选项时跳过）；仍不写 `default-selected`。
- `Scripts/verify_flash.py`：`proxy-groups.default-first` 要求首项 `自动选择`（不再接受 `美国优先`）；`proxy-groups.us-first` 换成 `proxy-groups.us-first-removed`。
- `Tests/test_openclash_overwrite.py`：`test_us_first_fallback_group` 改为 `test_us_first_group_removed`（订阅含「美国自动」时也不再注入，`默认代理.proxies == [自动选择, 香港策略, 美国策略, 直接连接]`、无「美国优先」组）；原首项断言同步。

## 实测

- 本地无 ruby，钩子功能用例 skipped（环境限制）；同一段 Ruby 逻辑用真实订阅副本在旁路由（有 ruby）试跑通过，实机 restart 后生效，详见旁路由仓库同日条目。
- 主路由当前未在线（本机跑的是旁路由角色），下次以主路由角色启动该固件时自动应用。

# 变更记录（2026-12-23）：修 Nikki 预置资产触发占位符残留检查导致云编译失败

**现象**：2026-12-22 两仓库 QCA-ALL 云编译都在 Settings.sh 尾部失败：`ERROR: 仍有未替换的占位符残留于: ./files/etc/nikki/run/GeoIP.dat ...`，固件未产出（设备停在 12-21 的 release）。

**根因**：`fea2604`/`f8fa7e4` 在 Handles.sh 新增预置 Nikki 运行资产到 `wrt/files/etc/nikki/run/`（Geo 数据库 + Zashboard UI），Settings.sh 的残留检查 `grep -rl "@@" ./files/` 把 Geo 数据库二进制里的随机 `@@` 字节、Zashboard `index-*.js` 里的 `@@iterator` 误判为未替换占位符。

## 改动

- `Scripts/Settings.sh`：残留检查改为 `find ./files -type f -not -path './files/etc/nikki/run/*' | xargs grep -Il "@@"`——排除构建期下载的第三方运行资产目录，`-I` 跳过其余二进制；其它文本文件里的裸 `@@` 或未替换 `@@NAME@@` 仍会让构建失败。
- `Tests/test_placeholder_residual_check.py`：回归测试，覆盖「nikki 预置资产不误报」「其它二进制忽略」「文本未替换占位符仍失败」「注释裸 @@ 仍失败」；已用旧版 Settings.sh 反向验证（在两条 nikki/二进制断言上精确失败）。

## 实测（2026-12-23，本地）

- 全量单测：主路由 80 项、旁路由 131 项全过（skipped=3 为缺 ruby 的环境用例）。
- 预置文件名与 mihomo `constant/path.go` 常量一致（GeoSite.dat / GeoIP.dat / Country.mmdb / geoip.metadb / ASN.mmdb），`ui_path=ui` → `/etc/nikki/run/ui`；下载源 5 个 Geo URL 与 Zashboard zip 均返回 200。

# 变更记录（2026-12-10）：Telegram 域名纳入 fake-ip 白名单（修 DNS 污染导致的自签证书）

**背景**：2026-12-10 22:01 网关报 `[telegram] channel exited: ... DEPTH_ZERO_SELF_SIGNED_CERT`，之前 19:49–20:00 还有一段 `UND_ERR_CONNECT_TIMEOUT` 退避。排查确认：旁路由 OpenClash fake-ip 把 `api.telegram.org` 解析成 `198.18.0.4`，TLS 握手拿到的是自签证书，Telegram 通道只能靠「备用 API IP」兜底恢复。

**为什么以前没暴露**：fake-ip-filter 里有 `rule-set:China`、`rule-set:oc-cn-domain`，国内域名本来就返回真实 IP；Telegram 不在其中，一直吃 fake-ip。

## 改动

- `Files/etc/openclash/custom/openclash_custom_fake_filter.list`：新增 Telegram 段 `+.telegram.org`、`+.t.me`、`+.telegram.me`、`+.telegram-cdn.org`、`+.cdn-telegram.org`（持久化来源，OpenClash 重启后仍生效）。
- `Files/etc/openclash/custom/openclash_custom_overwrite.sh`：新增一段 ruby 注入，把上述域名补进 `dns.fake-ip-filter`（与 Tailscale 段同样的双保险写法，list 未生效时仍能兜住）。
- `Scripts/verify_flash.py`：`fake_need` 增加 `+.telegram.org`，刷机后校验会直接抓出来。

## 只修解析，不改路由

Telegram 目标 IP 在境外，仍按规则集走代理；**没有**加 `DIRECT` 规则——直连在国内网络下必然失败。

## 实机验证（旁路由 192.168.1.2）

- 修复前：`getent ahostsv4 api.telegram.org` → `198.18.0.4`
- 修复后：`api.telegram.org` → `149.154.166.110`、`telegram.org`/`t.me` → `149.154.167.99`
- 三个域名 HTTPS 均 `ssl_verify_result=0`；Clash 用 `PUT /configs?force=true` 热加载，未重启、未断网
- 网关侧 22:02 之后 0 次 `channel exited`

## 追加（同日）：把实机已有的其余 fake-ip 白名单条目补进构建

实机 `/etc/openclash/custom/openclash_custom_fake_filter.list` 与 `MihomoPro.yaml` 里还有几条仓库没有的条目，本次一并补齐，避免刷机后丢失：

- `+.catalog.openclaw.ai` —— OpenClaw 模型目录，SSRF 防护会拒绝 198.18.x
- `+.miwifi.com`、`+.market.xiaomi.com` —— 小米路由/米家管理面
- `+.push.apple.com` —— Apple 推送
- `+.docker.io` —— 容器镜像仓库（fake-ip 下 pull 直接失败）

同样进 list、overwrite hook 注入、`verify_flash.py` 断言三处。

# 变更记录（2026-11-28）：上游换 `owrt` 分支 + Tailscale 整套 + 美国优先

**背景**：两件事一起做。

1. **上游停更**：旁路由项目（fork 自本项目）报「上游不更新了」，核查 `VIKINGYFY/immortalwrt` 发现 `main` 最后一个提交停在 **2026-10-15**（`f9b0ce7`），而 `owrt` 分支仍在更新（**2026-11-26** `f814b1b`）。两个项目共用同一上游，所以本项目同样切 `owrt`。
2. **补齐之前跳过的两项**：Tailscale 整套与「美国优先」当时按「旁路由专用」跳过，实际上与路由角色无关（主路由跑 Tailscale 还能把整个 LAN 段带进 tailnet），本次一并移植。

## 一、CI 上游：`main` → `owrt`（含一次性手动刷机）

- `.github/workflows/QCA-ALL.yml`：`commits/main` → `commits/owrt`（判断上游是否有新提交）；release 前缀筛选 `-main-` → `-owrt-`；`WRT_BRANCH: main` → `owrt`（真正决定编译哪条分支，注释写明停更日期）。
- **副作用（必须知情）**：tag 前缀从 `IPQ60XX-WIFI-NO-VIKINGYFY-main-` 变成 `-owrt-`。**已在跑 `-main-` 固件的设备必须手动刷一次**——旧固件里的 `auto_upgrade.sh` 写死了旧前缀，跨前缀不会自己升。手动刷：`python3 Scripts/upgrade_firmware.py --tag IPQ60XX-WIFI-NO-VIKINGYFY-owrt-<时间>`，或 LuCI 上传镜像。
- `Files/usr/share/buffy/auto_upgrade.sh`：
  - 删掉写死的 `TAG_PREFIX="…-main-"`，改为运行时从 `/etc/buffy-version`（构建期写入，内容就是本固件 tag）**剥掉末尾日期**推导前缀——CI 以后再换分支不用改代码。
  - 推导不出来（旧固件没有 `/etc/buffy-version`、或文件被改坏）→ **跳过自动刷机**、每 boot 只推一次告警，并提示用 `upgrade_firmware.py --tag` 手动升。宁可停更，也不能把旁路由/别的分支的镜像刷进主路由（两边的 network/dhcp/防火墙是整套互换的）。
  - atom 里没有本分支的 release（换分支首日必然如此）→ 记一行日志后退出，不再走 `fail()` 每天推告警，避免掩盖真正的下载/校验失败。
  - 顺带得到**跨项目防护**：旁路由项目的 tag 前缀不同，即使误判也不会被选中。

## 二、Tailscale 整套（官方包 + 社区面板）

- `Config/GENERAL.txt`：`CONFIG_PACKAGE_tailscale`、`CONFIG_PACKAGE_luci-app-tailscale`（管理页在 LuCI「系统→Tailscale」）、`CONFIG_PACKAGE_luci-i18n-tailscale-zh-cn`。
- 新增 `Files/etc/config/tailscale`：`enabled=1`、`port=41641`、`config_path=/etc/tailscale`、`fw_mode=nftables`、`accept_dns=0`、`advertise_routes=192.168.1.0/24`、`hostname=owrt-main`、`flags=--advertise-tags=tag:router`、`authkey=@@TAILSCALE_AUTHKEY@@`。
  - `accept_dns` **必须 0**：接受 `100.100.100.100` 会顶掉 dnsmasq → OpenClash 的 fake-ip 分流链，全屋 DNS 直接失效。
  - `hostname` 显式写死：系统 hostname 是 `OWRT`，同 tailnet 里已有旁路由的 `owrt`，不指定时 Tailscale 会自动加 `-1` 后缀。
  - `--advertise-tags=tag:router`：注册即带 tag（tag 节点不受 node key 过期限制）；子网路由要自动批准还需在 tailnet ACL 里写 `autoApprovers`（`"routes": {"192.168.1.0/24": ["tag:router"]}`），否则每次仍要手动点批准。
- 新增 `Files/etc/fw4-ts-snat.sh`（**100755**）：`nft add rule inet fw4 srcnat oifname "br-lan" ip saddr 100.64.0.0/10 masquerade`（幂等）。本固件没有 iptables，tailscaled 的 linuxfw 初始化会失败，**既不配 `tailscale0` 的 IPv4 也不建 SNAT**；缺这条时客户端能 ping 通路由器但访问不了 LAN 设备（回包目的地是 100.64.0.0/10，主路由不认）。
- 新增 `Files/etc/uci-defaults/96-tailscale-panel-fix.sh`（首启一次，装面板时才执行）：
    1. 删掉 helper 末尾的 `exit 0`——`[ -n "$(uci changes firewall)" ] && …` 在无待提交改动时返回 1，procd 判实例崩溃无限重启，`tailscale up --reset` 反复执行。
    2. 追加幂等补丁给 `tailscale0` 配 IPv4（`tailscale ip -4` + `ip addr add`）。
    3. 注册 `firewall.ts_snat`（`type=script`、`path=/etc/fw4-ts-snat.sh`）→ 每次 firewall reload 自动重建 SNAT。
    4. 给 `/usr/share/rpcd/acl.d/luci-app-tailscale.json` 补 `"/sbin/logread": ["read"]`：面板「日志」页先 `stat` 探测路径，包自带 ACL 只有 exec 权限，探测失败页面就空白。
- 控制面/中继域名：`openclash_custom_overwrite.sh` 追加 `+.tailscale.com/.io/.net` 到 `fake-ip-filter`，并在 `rules` 最前插 `DOMAIN-SUFFIX,… ,DIRECT`；静态列表 `openclash_custom_fake_filter.list` 同步补一份兜底。fake-ip 会把 `log.tailscale.com` 解成 `198.18.x`，tailscaled 连 fake-ip 地址必然 `i/o timeout` 卡在 doLogin（26.11.22 旁路由实测）。
- Secrets 全链路接线：`Scripts/Settings.sh` 新增 `inject_secret "TAILSCALE_AUTHKEY" … 0`（可选，缺失只装不登录）、`WRT-CORE.yml` 的 `workflow_call.secrets` + 环境变量、`QCA-ALL.yml` 的 `secrets:` 映射。建议在 Tailscale 后台建 **Reusable**（不带 Ephemeral）key：重刷/换机不留孤立节点。
- `auto_upgrade.sh`：保留配置刷机时把 `/etc/tailscale/tailscaled.state` 打包并以 `sysupgrade -f` 带上（该文件不在默认保留清单里），否则每次刷机都用同一 authkey 重新注册，tailnet 里冒出 `owrt-main-1/2` 且子网路由要重新批准。
- `Scripts/verify_flash.py`：新增 `96-tailscale-panel-fix.sh` 运行时校验（helper 补丁、`firewall.ts_snat`、开关/路由）、Tailscale 抽查项；`SKIP_ON_ROUTER` 补 96（首启已消费）。

## 三、美国优先（默认代理优先走美国，全挂自动回退）

- `openclash_custom_overwrite.sh`：订阅含「美国自动」（url-test）时注入/更新 `fallback` 组「美国优先」（`proxies: [美国自动, 自动选择]`、`interval 180`、`tolerance 50`、`timeout 5000`），并把「默认代理」首项指向它：`[美国优先] + 原有成员 + [自动选择] + [直接连接]`。
  - 为什么是 fallback 包着 url-test：fallback 只看成员 `Alive()`；**不能**把 `美国策略`（select）直接放进 fallback——select 恒为 alive，节点全挂也不会切（26.11.08 旁路由踩过）。
  - 订阅里没有「美国自动」（换机场/改名）时退回中性行为：首项仍为「自动选择」，绝不因缺组让默认代理空掉。
  - `interval` 取 **180** 与覆写模块 `OC_SelfHeal_AntiLeak` 一致：模块先应用、钩子后应用（钩子值胜出），两边不一致会让人误以为模块没生效。
  - 「自动选择」只加一次（首项就是它时不再重复），避免 select 组里出现两条同名项。
- 新增 `Files/usr/share/buffy/us_failover.sh`（**100755**，cron 每分钟）：机场美国节点全掉线时，`美国自动` 会卡在死节点、`美国策略` 可能被手动钉在死节点上。脚本用 Clash REST API 的 `/group/<组>/delay` 判断——**只有测试成功的节点才出现在结果里**（延迟 0 也算死），当前节点不在/为 0 就切到组内任一存活节点；`美国策略` 钉在属于「美国自动」的死节点上则切回「美国自动」。`/tmp/us_failover.lock` 防 cron 叠堆，日志 `/tmp/us_failover.log`，核心未运行/取不到面板密码/订阅无该组时静默退出。
- `Files/etc/crontabs/root`：`* * * * * /usr/share/buffy/us_failover.sh`。

## 四、测试与校验

- 新增 `Tests/test_us_failover.py`（7 passed）：mock `curl` 驱动真实脚本，覆盖死节点切换、存活不打扰、延迟 0 视为死、策略组回切、非美国节点不动、组缺失静默、静态接线（含 cron 行）。
- 新增 `Tests/test_tailscale_stack.py`（4 passed）：UCI 关键项（`accept_dns=0`、路由段、hostname、占位符）、SNAT 脚本语义与 **100755**、96 的四处修补、包与 secret 三层接线。
- `Tests/test_openclash_overwrite.py`：新增美国优先端到端断言（`fallback`、成员恰为 `[美国自动, 自动选择]`、首项为 `美国优先`、无重复「自动选择」、仍不得出现 `default-selected`）；ruby 存在时由 15 项全绿覆盖。
- `Tests/test_auto_upgrade.sh`：33 passed——用例 3 改为「无 `buffy-version` → 跳过刷机 + 单次告警 + 不拉 release 源」，新增用例 8（固件标识属于别的分支 → 不跨分支刷机）、用例 9（保留配置时打包 Tailscale state、重置刷机时不打包）。
- 全量：`python -m pytest Tests -q` → Windows **63 passed / 3 skipped**（无 ruby）、WSL（有 ruby）**66 passed**；shell：`test_auto_upgrade.sh` 33、`test_buffy_credentials_init.sh` 18、`test_export_credentials.sh` 18、`test_openclash_auth_migration.sh` 25、`test_openclash_dns_servers.sh` 69，全部 0 failed。

## 五、与旁路由项目的有意差异

- 本机是主路由：IPv6 保持开启、`192.168.1.1`、PPPoE WAN、DDNS+acme 全保留；不写 `bypass_gateway_compatible`，不做 IPv6 关闭/`filter_aaaa`。
- 节点名 `owrt-main`（旁路由是 `owrt`），避免同一 tailnet 里撞名出现 `owrt-1`。
- 宣告 `192.168.1.0/24`（与旁路由的 LAN 段一致是有意的：主路由才是该网段的网关，tailnet 内访问 LAN 设备应指向主路由）。

本次唯一的行为性取舍仍是 `empty-fallback: DIRECT`（见上一版说明）：全部节点失效时放行直连，不断网但会暴露真实出口。

# 变更记录（2026-11-27，上一版）：从旁路由项目移植通用优化（DNS 防泄漏 / 覆写模块 / CI 时间窗）

**背景**：旁路由项目（`VIKINGYFY-OpenWRT-CI-SideRouter`）在实机上踩并修掉了一批与「路由角色」无关的问题：dnsmasq 直连兜底导致 DNS 泄漏、fake-ip 与订阅域名打架导致首启拉不到订阅、Mihomo 新版核心移除 `global-client-fingerprint` 导致订阅 EOF、默认代理总是落在香港（全挂就断网）。这里把其中**与主路由不冲突**的部分逐项移植过来；旁路由专用的角色改动（关 IPv6、`filter_aaaa`、`bypass_gateway_compatible`、空闲服务裁剪、Tailscale 栈、美国优先分组等）一律不动，理由列在最后一节。

## 一、DNS 防泄漏：删掉 `60-fallback.conf`，上游只留 `127.0.0.1#7874`

- `Files/etc/rc.local`：不再写 `60-fallback.conf`（直连 223.5.5.5 等）。dnsmasq 在「同一域名并发查询 / 客户端重传」时会跳过忙碌的 `127.0.0.1#7874` 改走备用上游，这条备用上游就是泄漏源（26.11.24 实机抓到）。改为启动时主动 `rm -f "$DIR/60-fallback.conf"`（`DIR` 从生成的 `/tmp/etc/dnsmasq.conf.*` 里读 `conf-dir`，兼容 `/tmp/dnsmasq.<cfgid>.d` 与 `/tmp/dnsmasq.d`）再重启 dnsmasq。
- `Files/etc/uci-defaults/93-buffy-openclash.sh`：`append_wan_dns=0`、`append_default_dns=0`、`enable_redirect_dns=1`、`store_fakeip=1`、`dnsmasq_noresolv=1`，并开启 `enable_custom_dns` / `custom_name_policy`、按固定集合重建 `openclash.@dns_servers`（119.29.29.29、223.5.5.5 为 default；Cloudflare / Google DoH 为 nameserver），旧段与业主手改段一律先删后建（幂等，上限 64 段防死循环）。
- **代价（必须知情）**：Clash 未启动或崩溃时，LAN 客户端**没有 DNS 可用**（不再有直连兜底），表现为「上不了网」。这是防泄漏的必然取舍：旁路由项目里实测过「看似能用实际在泄漏」比「明确不能用」更难排查；排障入口是 `/usr/share/buffy/health_check.sh` 与 `/tmp/openclash.log`。
- DDNS 仍依赖「第二DNS服务器」（`enable_custom_domain_dns_server=1` + `custom_domain_dns_server=223.5.5.5` + `openclash_custom_domain_dns.list`），用于 acme DNS-01 解析 `reason195.duckdns.org`，本项保留不动。

## 二、订阅域名自动进 fake-ip-filter / nameserver-policy

- 新增 `Scripts/openclash_sub_domains.py`（构建期，无 PyYAML 依赖）：从 `MihomoPro.yaml` 的 `proxy-providers.*.url` 取主机名，向 `openclash_custom_fake_filter.list` 追加 `+.host`（已存在则跳过），向 `openclash_custom_domain_dns_policy.list` 追加带引号的 `'+.host': [国内 DoH]` 条目。
- `Scripts/Handles.sh` 在注入订阅后调用（仅 `GITHUB_WORKSPACE` 存在时），失败只 `WARN`，静态列表照旧生效。
- `Files/etc/openclash/custom/openclash_custom_fake_filter.list`：补 `+.tohno-0.top` / `+.de5.net` / `+.aisaka-taiga.com` / `+.github.com` / `+.githubusercontent.com` / `+.githubassets.com` / `+.jsdelivr.net`，保留 `+.duckdns.org`（DDNS/acme）。
- 新增 `Files/etc/openclash/custom/openclash_custom_domain_dns_policy.list`：Google Play 四个域名（`+.googleapis.cn` / `+.xn--ngstr-lra8j.com` / `+.gvt1.com` / `dl.google.com`）**排在 `geosite:cn` 之前**并走境外 DoH（否则 Play 下载被国内 DoH 解析到错误 CDN）；`geosite:cn,private,apple` 走 `doh.pub` / `dns.alidns.com`；订阅域与 DDNS 域同样直连国内 DoH，保证「代理还没起来也能解析」。
- `Files/etc/rc.local`：开机自愈补齐两个列表（`/rom` 恢复 + `chmod 644`），漏一个都会在 `sysupgrade -n` 首启时拉不到订阅。

## 三、运行配置覆写钩子 `openclash_custom_overwrite.sh`

新文件 `Files/etc/openclash/custom/openclash_custom_overwrite.sh`（100755，openclash 生成 `config.yaml` 后调用，`$1` 为配置路径）：

- `ruby_edit` 把 `dns.cache-size` 设为 `4096`、`dns.listen` 设为 `"127.0.0.1:7874"`（带引号，YAML 里必须是字符串，裸 `:7874` 会被解析成哈希失败）。
- 删掉顶层 `global-client-fingerprint`（Mihomo 新版已移除该键，留着会让订阅下载 EOF 死循环），改为给每个 `proxy-providers.*` 注入 `override.client-fingerprint: chrome`；用户自定义过的值不覆盖。
- 注入/更新跨地区 url-test 组「自动选择」（`include-all`、过滤掉 `DIRECT|REJECT`、180s 内失败即换），并把「默认代理」的首项换成它（用户原有节点全部保留在后面），避免某个地区全挂时默认代理指着空组。

## 四、内置覆写模块 `OC_SelfHeal_AntiLeak`

- 新文件 `Files/etc/openclash/overwrite/OC_SelfHeal_AntiLeak`（`[General]` + `[YAML]` 两段）：`ENABLE_RESPECT_RULES=1`、`APPEND_WAN_DNS=0`；`proxy-providers`（http 类型）每小时刷新 + 180s 健康检查（`https://cp.cloudflare.com/generate_204`、期望 204、不懒加载）；所有 `url-test|fallback|load-balance` 组统一 180s、5000ms 超时、`empty-fallback: DIRECT`。
- **不写** `IPV6_ENABLE` / `IPV6_DNS`、不写 `dns.ipv6: false`：本机是主路由，IPv6 要保留。
- **fail-open 取舍**：`empty-fallback: DIRECT` 表示组内节点全部失效时放行直连——不断网，但流量以真实出口出去（暴露公网 IP）。要「断网也不直连」把该行改成 `empty-fallback: REJECT`。
- 该机制在旁路由项目 2026-11-14 已实机验证（`/proxies` 接口可见各组的 `emptyFallback`/`expectedStatus`、provider `interval` 生效），本次只调整间隔参数。
- `93-buffy-openclash.sh` 幂等登记该模块（`config_overwrite` 段，`type=file`、`enable=1`、`order` 取最大 +1），`sysupgrade -n` 清空 `/etc/config` 后自动补回。

## 五、健康检查与刷机校验

- `Files/usr/share/buffy/health_check.sh`：第 3 节由「备用上游是否部署」改为「防泄漏」——`conf-dir` 里存在 `60-fallback.conf` 直接 `bad`；没有且 `/tmp/etc/dnsmasq.conf.*` 里唯一 `server=127.0.0.1#7874` 才 `ok`。
- `Scripts/verify_flash.py`：新增 `check_dns_servers()`（`@dns_servers` 必须恰为重建的四段）、覆写模块登记校验、运行时 Clash 配置校验（`client-fingerprint`、`cache-size`、`listen`、`respect-rules`、`nameserver`、`default-nameserver`、fake-ip-filter 与 nameserver-policy 覆盖、Google Play 顺序、「自动选择」注入），第 3 节关键项增加新 uci 选项与 dnsmasq 实际 `server=` 行。

## 六、CI：固定 `ubuntu-24.04`，定时提前到 00:17（北京）

- `WRT-CORE.yml`：`runs-on: ubuntu-latest` → `ubuntu-24.04`。2026-11 起 `ubuntu-latest` 指到 Ubuntu 26.04（resolute），上游 `init_build_environment.sh` 的代号白名单不含它，直接 `Unsupported OS, use Ubuntu 20.04 instead.` 退出。
- `QCA-ALL.yml`：`cron: '0 20 * * *'` → `'17 16 * * *'`。GitHub schedule 是 best-effort（实测延迟 2h20m~5h49m），原 04:00 的 release 落在 11:15~12:02，全部晚于设备 10:07 的 auto_upgrade，设备永远刷前一天固件；提前 4 小时后按最差 8h 约 08:00 出包，当天可刷。分钟避开 `:00` 整点排队高峰。
- `Auto-Clean.yml` 注释同步新 cron（逻辑未变）。

## 七、测试

新增 5 个测试文件（从旁路由项目移植并按主路由语义改写）：

- `Tests/test_openclash_dns_servers.sh`（新增，**69 passed**）：mock uci 跑真实 93，覆盖空状态/残留 5 段/引号污染/幂等/与认证迁移循环共用 `_i`/后续选项落地/覆写模块负下标登记与幂等；mock 的 `sec_name` 支持负下标、新增 `show`。
- `Tests/test_openclash_overwrite.py`（6 passed, 2 skipped）：`ruby_edit` 只改两处且 `listen` 带引号、缺文件/空配置不写、不得注入 `default-selected`、国内流量组不被劫持；`ruby` 存在时做端到端 YAML 断言（本机无 ruby 故 skip）。
- `Tests/test_openclash_overwrite_module.py`（6 passed）：三段格式、General 只含两个键且**不得出现 IPv6 关闭键**、YAML 段 180s/5000ms/`empty-fallback`、93 登记与 `sh -n`。
- `Tests/test_openclash_sub_domains.py`（7 passed）：订阅域名提取/幂等/两种列表格式/机场换域名演练/静态列表覆盖当前机场。
- `Tests/test_placeholder_syntax.py`、`Tests/test_secret_wiring.py`：占位符四层接线完整性（本仓库原本即通过，加入回归）。

全量：`python -m pytest Tests -q` → **52 passed, 2 skipped, 32 subtests passed**；shell：`test_auto_upgrade.sh` 25、`test_buffy_credentials_init.sh` 18、`test_export_credentials.sh` 18、`test_openclash_auth_migration.sh` 25、`test_openclash_dns_servers.sh` 69，全部 0 failed。

## 八、未移植项（及理由）

下列改动在旁路由项目里成立，但与本机「主路由」角色冲突或本机无对应条件，本次不动（2026-11-28 起 Tailscale 与「美国优先」已按主路由语义移植，见上一版说明）：

- **关 IPv6 / `filter_aaaa` / `dns.ipv6: false`**：主路由要保留 IPv6（WAN 侧有公网段、LuCI/SSH 走 v6 放行），关掉等于自断 v6 入口。
- **`bypass_gateway_compatible` / 关 DHCP / LAN 侧参数**：这些是旁路由把网关指向主路由的配套改动；本机就是网关与 DHCP 服务器（`192.168.1.1`、PPPoE WAN），照抄会直接断网。
- **空闲服务裁剪（`95-buffy-idle-services.sh`）**：旁路由为省内存裁剪常驻服务；主路由需要 DDNS/acme/防火墙/监控常驻。
- **Tailscale 栈**（`/etc/config/tailscale`、`fw4-ts-snat.sh`、面板修补）：本次之前未移植，因为主路由上还要额外核对「accept_dns 与 OpenClash fake-ip 的冲突」「tailscaled 无 iptables 时子网路由 SNAT」，需实机验证后再合入（26.11.28 已完成，见本节顶部说明）。
- **美国优先分组**：旁路由默认代理直接指向美国 fallback；主路由订阅以香港为主且已有跨地区「自动选择」兜底，当时判断收益有限（26.11.28 已移植，默认代理首项改为「美国优先」）。
- **`Sync-Packages.sh` 补丁 / `WRT_REF` 固定上游提交**：旁路由项目用于锁定特定上游快照，本项目仍跟 `owrt` 分支头（现在有 `auto_upgrade.sh` 的前缀保护，跨项目/跨分支镜像不会被误刷）。
- **nikki 配置**：旁路由自用（与 OpenClash 二选一的核心），主路由不装。

## 九、副作用清单（刷机前请确认）

- 防泄漏后 Clash 崩溃 = 全屋 DNS 不可用（无兜底）；`empty-fallback: DIRECT` 是唯一的 fail-open 点。
- `cache-size 4096` 与各 provider 每小时刷新会略增内存占用（实测旁路由 100MB 级，主路由更宽裕）。
- 「自动选择」为 `include-all` + 180s url-test，机场节点多时首启会有一次集中测速（约 1~2 分钟）。

# 变更记录（2026-09-29 晚）：修复凭据快照开机钩子被 keep.d 静默吞掉 —— 改由 init 脚本投递

**现象**：2026-09-27 的 `3b9a389` 在 `Files/etc/rc.local` 里新增了「每次开机刷新 OpenClash 凭据快照」的调用，固件 `26.09.28-06.47.35` 也已刷入实机，但 `Scripts/verify_flash.py` 第 2 节持续报 `❌ /etc/openclash-credentials.txt: 不存在`。

**定位（2026-09-29 实证）**：改动确实进了镜像，但**投递路径被 sysupgrade 吃掉**。

- 镜像侧没问题：`verify_flash.py` 第 1 节显示 `Files/` 全部逐字节一致（含新增的 `usr/share/buffy/export_credentials.sh` 与新版 `etc/rc.local`）；release 正文的「提交变更」也列出了 `3b9a389`、`49714de`；实机 `/etc/buffy-version` = 该 tag。
- **根因**：`/etc/rc.local` 位于 `/lib/upgrade/keep.d/base-files-essential`（文件头注释 `# Essential files that will be always kept`），sysupgrade **永久保留**它。实机证据：

  | 层 | 路径 | mtime | 大小 | 含 `export_credentials` 调用 |
  |---|---|---|---|---|
  | 出厂 | `/rom/etc/rc.local` | Sep 27 13:12 | 4052 B | 有（第 64 行） |
  | 运行 | `/etc/rc.local` | **Sep 7 13:10** | 3633 B | **无** |

  `auto_upgrade` 的 `keep_config='1'` 走的正是保留路径 → 新版 rc.local 永远进不了运行层，新增的开机钩子从未执行。
- 脚本本身无缺陷：手动执行 `/usr/share/buffy/export_credentials.sh` rc=0，产出与 uci 逐项一致；重复执行 mtime 不变（幂等成立）。

**系统性结论**：`/etc/config/*` 同样在 keep.d 内，但它有补偿机制 —— uci-defaults 每次升级都重新投放并再执行一次（实证：运行时 `/etc/uci-defaults/` 已空、`/rom` 侧有全套 47 个脚本，故 `93-buffy-openclash.sh` 的选项在实机上全部生效）。**`/etc/rc.local` 没有对应补偿，是唯一会被 keep.d 静默吃掉的投递方式。**

## 一、`Files/etc/init.d/buffy-credentials`（新增）：凭据快照的正式落点

`/etc/init.d/` 不在 keep.d 内，新文件必然随固件投放。`START=99`，`start()` 调用 `/usr/share/buffy/export_credentials.sh`；`stop()` / `restart()` 沿用 `/etc/rc.common` 默认实现（已核实 `/etc/rc.common:15` 提供 `stop() { return 0; }`）。

## 二、`Files/etc/uci-defaults/94-buffy-credentials.sh`（新增）：负责 enable

`/etc/rc.d/` 同样不在 keep.d 内，sysupgrade 后 overlay 重建会丢掉 enable 软链，必须由 uci-defaults 重建（它每次升级都会重新投放并执行一次）。

- 执行 `/etc/init.d/buffy-credentials enable` —— 唯一必须成功的动作。
- **顺带立即执行一次快照**：升级路径下 `/etc/config/openclash` 被保留、密钥早已存在 → 升级后首次开机即产出快照，不必等下一次重启（这是本方案优于「挂到 `boot_selfcheck.sh`」之处：后者带 `sleep 120` 前置延迟）。
- **恒 `exit 0`**：本脚本以数字开头，按 uci-defaults 的 `ls` 字典序排在 `luci-openclash` 之前（`'9' < 'l'`），全新刷机时上游尚未生成密钥、`export_credentials.sh` 返回 1，属预期；若此时非 0 退出，会被 `/etc/init.d/boot` 的 `( . "./$file" ) && applied=...` 判为「未应用」而每次开机重试、反复刷日志。

## 三、`Files/etc/rc.local`：保留调用，但降级为全新刷机路径的兜底

- 注释重写，明确写出「本文件被 keep.d 永久保留，新增开机逻辑请放 `Files/etc/init.d/` 或用 uci-defaults」。
- 调用行**保留**：全新刷机时 uci-defaults 早于 `luci-openclash` 生成密钥，而 rc.local 由 `/etc/init.d/done`（START=95）执行、晚于全部 uci-defaults，此处必定读到已生成的值。脚本幂等，与 init 脚本重复调用无害。

## 四、`Scripts/verify_flash.py`：新增第 2 节校验项

- `SKIP_ON_ROUTER` 加入 `etc/uci-defaults/94-buffy-credentials.sh`。
- 新增 `94-buffy-credentials.sh` 检查项：`/etc/init.d/buffy-credentials` 可执行 + `/etc/rc.d/S99buffy-credentials` 软链存在（后者是「`/etc/rc.d/` 不在 keep.d」的直接体现）。
- 93 检查项中凭据文件缺失的提示文案改为指向新机制。

## 五、`Tests/test_buffy_credentials_init.sh`（新增）

沙箱回归测试：用「最小 rc.common 模拟」驱动真实 init 脚本，用记录型 mock 承接 94 的调用。3 组 18 项断言 —— init 脚本 shebang/`START`/调用链、94 的 enable + 立即执行 + 失败时仍 rc=0 + 重复执行幂等、rc.local 兜底调用不丢失、三个文件均为 LF。**18 passed / 0 failed**。

## 六、真机端到端验证（11/11 通过）

按 uci-defaults 语义在实机执行 `sh /etc/uci-defaults/94-buffy-credentials.sh`（先删除既有快照与软链）：

- 94 脚本 rc=0；`/etc/rc.d/S99buffy-credentials` 建立并指向 `../init.d/buffy-credentials`
- `/etc/openclash-credentials.txt` 重建（0600），`dashboard_password` / `api_password` 与 uci 逐项一致
- 删除快照后执行 `/etc/init.d/buffy-credentials start`（由**真实 `/etc/rc.common`** 驱动）→ rc=0、快照重建，证明「每次开机」语义成立
- 重复执行 mtime 不变（`1790688536 → 1790688536`），幂等成立

**遗留**：`verify_flash.py` 第 1 节对 `etc/rc.local` 报 `FAIL(内容差异)`、对 `etc/init.d/buffy-credentials` 报 `SKIP(路由器无此文件)` —— 这是「仓库领先固件」的预期状态，待下一次构建刷入后自然消解。

**影响面**：不改动 OpenClash 配置项与密钥生成逻辑，仅调整「凭据快照由谁在何时生成」。已刷机的路由器在收到含本改动的固件前，快照仍不会自动刷新（可手动执行 `/usr/share/buffy/export_credentials.sh`）。

# 变更记录（2026-09-27 夜）：OpenClash 登录密钥改由包自身生成 + 凭据快照脚本

**需求**：OpenClash 控制台（Dashboard）登录密钥不再由本仓库脚本自造，改由 `luci-app-openclash` 自己生成。

**背景（上游本来就有生成逻辑，我们此前是重复实现）**：包自带 `/etc/uci-defaults/luci-openclash`，其中已有：

```sh
#Set Dashboard Secret
if [ -z "$(uci_get_config "dashboard_password")" ]; then
	uci -q set openclash.config.dashboard_password="$(tr -cd 'a-zA-Z0-9' </dev/urandom 2>/dev/null| head -c8 || date +%N| md5sum |head -c8)"
fi

#Set Authentication
if [ -z "$(uci -q get openclash.@authentication[0])" ]; then
	uci_name_tmp=$(uci -q add openclash authentication)
	${uci_set}enabled="1" ; ${uci_set}username="Clash" ; ${uci_set}password="<同样随机 8 位>"
fi
```

包默认配置 `/etc/config/openclash` 里**不含** `dashboard_password`，也**不含** `authentication` 段 —— 即全新刷机首启必触发上述生成。上游生成同样发生在路由器上（不经过构建期注入），因此“密钥不进 `/rom`”这一目标依旧成立，只是生成方换成了上游。

## 一、`Files/etc/uci-defaults/93-buffy-openclash.sh`：删除自造凭据逻辑

- 删除 `rand_hex()` 函数、`DASH_PW` / `API_PW` 生成、`@authentication` 段创建、`/etc/openclash-credentials.txt` 写入。
- **同时删除 `uci -q delete openclash.config.dashboard_password`**：本文件以数字开头，在 uci-defaults 里排在 `luci-openclash` **之前**执行；若在这里 delete 或 set 该键，会打断上游“为空才生成”的判断，导致密钥缺失。
- 改为注释说明“凭据由上游生成”，并保留原有 `uci commit openclash`。

## 二、`Files/usr/share/buffy/export_credentials.sh`（新增）：凭据快照

上游生成后密钥只存在于 uci，没有人类可读的落盘形式（原 `/etc/openclash-credentials.txt` 是随生成逻辑一起没的）。新脚本把**当前生效值**同步到 `/etc/openclash-credentials.txt`（0600），内容含 `dashboard_password` / `api_username` / `api_password` 三项。

- **幂等**：与目标文件内容一致时不写，保持 mtime 稳定，避免无谓的 flash 写入。
- 两个密钥都读不到（OpenClash 未安装或 uci-defaults 未跑）时返回 `1`，且不产出半截快照文件，避免排障时被误导。

## 三、`Files/etc/rc.local`：每次开机刷新快照

uci-defaults 早于 rc.local 执行，故此处必能读到已生成的密钥；用户在 LuCI 里改过密钥后重启即同步。放在每次启动执行区（不放进 `FLAG` 首次块）。

## 四、`Scripts/verify_flash.py`：校验口径调整

- `@authentication` 的 `username` 不再硬绑 `clash`（那是我们自造时的值），上游默认是 `Clash`；改为「已生成且非空」判断，用户改过也不误报。
- `dashboard_password` 为空的提示文案改为指向 `luci-app-openclash` 首启生成。
- `/etc/openclash-credentials.txt` 与 uci 的一致性比对保留（现由 rc.local 侧脚本产出）。

## 五、`Tests/test_export_credentials.sh`（新增）

沙箱回归测试：重写脚本绝对路径到沙箱、`PATH` 前置 mock `uci`（从状态文件读 `key=value`）。5 个用例 18 项断言——首次生成、幂等（内容未变时 mtime 不被刷新）、值变更后同步、凭据缺失时不破坏已有快照、半截凭据。**18 passed / 0 failed**。

**影响面**：密钥强度由自造的 24 位 hex（96 bit）变为上游的 8 位字母数字（≈48 bit）。控制端口 9090 未在 `92-buffy-firewall.sh` 中放行到 WAN，仅内网可达，该强度足够；如需要更长的密钥，可在 LuCI → OpenClash → 覆写设置里手动改。

# 变更记录（2026-09-17 晚）：修复自动升级静默失效——开关被「不保留配置」刷机清空 + 基线自愈

**现象**：今早 06:35 构建的 `26.09.17-06.35.27` 已于 07:14 发布，但路由器 10:07 的 cron 未触发升级；且 `/tmp/auto_upgrade.log` 连续三天（09-15/16/17）只有同一行 `未启用（enabled≠1），退出`，无任何告警。

**定位**：故障点在**升级触发条件**，不在编译产物、检测逻辑或执行环节。

- 产物正常：release 含 sysupgrade bin（88,187,152 B）、factory、manifest、Config、`SHA256SUMS.txt`；资产名与脚本推导完全一致。
- 检测正常：`releases.atom` 取到 `26.09.17-06.35.27`，前缀匹配；`/tmp` 可用 974MB ≥ 150MB。
- 执行正常：`logread` 证明 crond 按时触发（`Thu Sep 17 10:07:00 2026 cron.err crond[...]: USER root pid 9915 cmd /usr/share/buffy/auto_upgrade.sh`）。
- **触发条件故障**：`uci show auto_upgrade` → `enabled='0'`、**无 `last_tag`**。`last_tag` 缺失说明脚本首次运行时开关已是 0——即**刷机时就被关掉**，不是事后被改。

**根因（两处结构性缺陷）**：

1. **开关存放在会被清空的目录**。`enabled` 位于 `/etc/config/auto_upgrade`，出厂默认值为 `enabled '0'`；而 `sysupgrade -n`（不保留配置）会清空整个 `/etc/config`。一次重置刷机后开关回到默认 0，此后永久静默失效。
2. **基线缺失时语义反向**。`last_tag` 为空时原逻辑是「把当前最新版本记为基线、不刷机」——配置被重置后它会把**最新版本**当基线，导致永远落后一版且此后再不升级。

## 一、`auto_upgrade.sh` 修复

- **配置段缺失自动重建**：`uci -q get` 探测不到配置段时，按默认值（`enabled=1`、`keep_config=1`）重建后再继续。此前 `/etc/config` 被清空后 `uci set` 会静默失败，脚本永远停在基线写入分支。
- **基线自愈**：`last_tag` 为空时优先读固件内 `/etc/buffy-version`（构建期写入的本固件 tag）作为「运行版本」基线，据此正确判断是否需要升级；无该文件（旧固件）时退回旧行为。
- **未启用不再完全静默**：退出行为不变，但每周一首次运行时推一次告警（`/tmp` 标记节流）并给出启用命令——针对三天无声失效。
- 文件头注释补齐上述成因与语义。

## 二、`Files/etc/config/auto_upgrade`：出厂默认 `enabled '0'` → `'1'`

重置刷机后即自动恢复自动升级；加注释说明该目录会被 `sysupgrade -n` 清空。

## 三、`Scripts/Settings.sh`：构建期写入 `/etc/buffy-version`

内容为本次构建的 release tag（`$WRT_CONFIG-$WRT_INFO-$WRT_BRANCH-$WRT_DATE`，与 `WRT-CORE.yml` 的 `tag_name` 一致），供路由器端自愈基线。`WRT_DATE` 为空时跳过并告警。

## 四、`Tests/test_auto_upgrade.sh`（新增）

无需路由器/网络的沙箱回归测试：重写脚本绝对路径到沙箱、`PATH` 前置 mock（`uci`/`curl`/`df`/`flock`/`date`/`sysupgrade`）、用 fixture atom 驱动决策逻辑。6 个用例 20 项断言：正常升级路径、基线自愈、旧固件兜底、已是最新、未启用周一告警节流、配置段重建。**20 passed / 0 failed**。

## 五、实机验证（2026-09-17 晚）

- **实跑升级**：先修复路由器端开关与基线（`enabled=1`、`last_tag=26.09.08-06.29.39`），`AUTO_UPGRADE_DRYRUN=1` 空跑通过（84.10M 下载、sha256 一致），随后实跑刷入 `26.09.17-06.35.27`：21:39:07 下发、设备离线、98 秒后回归，`last_tag` 自动推进到新 tag（无重复刷机循环）。
- **修复版脚本上机验证**：本次固件基于 5c4d1c8、早于本轮修复，故把仓库 HEAD 版传到 `/tmp` 在真机跑两条关键路径——基线落后（45s，下载+校验+dryrun 通过）；基线缺失 + `/etc/buffy-version` 存在（48s，日志 `基线缺失，已按固件内构建版本初始化：26.09.08-06.29.39`，**未**把最新版当基线）。
- **PC 侧复验**：`verify_flash.py` 仅报 2 项不一致，恰为「仓库领先固件」的 `etc/config/auto_upgrade` 与 `usr/share/buffy/auto_upgrade.sh`，其余全部 OK。
- **待生效**：本轮修复需随下一次 CI 构建（次日 04:00）才进入固件，届时 `/etc/buffy-version` 才会出现在设备上。

**排障副产物**：该路由器 BusyBox **无 `nohup`**（`command -v nohup` 空输出），分离运行必须用 `setsid`（`/usr/bin/setsid` 存在）——`setsid nohup ...` 会因 exec 失败而静默不执行。

# 变更记录（2026-08-23 下午）：路由器侧每日自动升级 + 取消 LuCI 强制 HTTPS

两项需求：①一键升级脚本原本只能在 PC 上运行，现新增路由器侧 auto_upgrade.sh，每日自动检查并升级固件；②LuCI 强制 HTTPS 导致 IP 直访必然报 ERR_CERT_AUTHORITY_INVALID 证书告警，取消强制跳转。

## 一、auto_upgrade.sh：路由器每日自更新（cron 10:07）

- **版本发现走 releases.atom**（免认证、无限流）：api.github.com 匿名配额按出口 IP 每小时 60 次，实测代理出口上已被耗尽（403 remaining=0），不可依赖；atom 中取首个匹配 `IPQ60XX-WIFI-NO-` 前缀的 tag。资产文件名由 tag 确定性推导（`qualcommax-ipq60xx-jdcloud_re-cs-07-squashfs-sysupgrade-<tag后缀>.bin`）。
- **sha256 校验免 API**：`WRT-CORE.yml` 新增 Generate SHA256SUMS 步骤，release 附带全部资产的 `SHA256SUMS.txt`；路由器下载清单后按文件名精确匹配校验。旧 release 无此文件时**不刷机**、告警等下一版。
- **安全栏**：直连+镜像三源回退；board 校验；/tmp 预检 ≥110MB；flock 防重入；基线 `/etc/auto_upgrade.state` 比对，首次运行仅记录不刷机；sysupgrade 失败回写旧基线；失败/开始均推 ntfy/Telegram；成功后 boot_selfcheck 兜底验证。
- **开关与调试**：`/etc/config/auto_upgrade` enabled 默认 0（实机已置 1）、keep_config=1 保留配置；`AUTO_UPGRADE_DRYRUN=1` 走全流程不刷写。cron 加入 `Files/etc/crontabs/root`（每日 10:07，避开凌晨 4 点构建窗口）。
- **实机验证**：首次运行记基线 rc=0；陈旧基线 dry-run 正确发现新版本、因无校验清单干净拒绝（符合预期）；flock fd 语法 busybox 实测可用。
- **排障（次日 10:07 首次实战失败）**：SHA256SUMS.txt 条目带 `./` 前缀（CI 用 `sha256sum ./*` 生成），脚本按裸文件名匹配不到。修复：脚本 awk 归一化兼容 `裸名 / *name / ./name` 三种形态，CI 改为 `ls -A | xargs sha256sum` 输出裸名。dry-run 全链路复测通过（84MB 经代理直连 10 秒下完）后正式升级 `26.08.24-04.18.02` 成功：BUILD_ID `r0-b193c19`、开机自检 PASS、LuCI HTTP 正常。
- **基线存储改 uci**：首版把基线写普通文件 `/etc/auto_upgrade.state`，sysupgrade 不在保留清单、升级后被清，会导致次日重复刷同版本；改为存 `/etc/config/auto_upgrade` 的 `last_tag` 选项（`/etc/config/` 为 sysupgrade 默认保留目录）。PC 端同步写入处一并修改。
- PC 端 `upgrade_firmware.py` 复验通过后同步写入基线，两种升级途径版本认知一致。

## 二、取消 LuCI 强制 HTTPS

- **现象**：http://192.168.1.1 被 301 到 https，而 IP 直访证书必然无效（ERR_CERT_AUTHORITY_INVALID），每次登录后台都要点警告页。
- **修复**：`91-buffy-uhttpd.sh` 不再设置 `redirect_https=1`（改为显式删除该选项）；80(HTTP) 走包默认值局域网直连，443(HTTPS) 与 Let's Encrypt 证书保留——经 DDNS 域名访问仍可免告警。`verify_flash.py` 第 91 项预期同步改为"无强制跳转"。
- **实机验证**：uci 删除 + uhttpd restart 后 http://192.168.1.1 返回 200 OK（不再跳转），https 同样 200。

# 变更记录（2026-08-23）：定时改每日凌晨4点 + 一键升级/复验工具三处修复实机验证通过

针对"运行一次不能自动刷固件"的实测排障：定位并修复升级链路三处故障（本机依赖损坏、GitHub CDN 直连被重置、路由器 BusyBox 无 nohup），随后 `upgrade_firmware.py --yes` 全流程实机刷入 26.08.22-02.24.55 成功（重启上线、开机自检 PASS、verify_flash 复验全部通过）。

## 一、QCA-ALL 定时任务：每6小时 → 每天凌晨4点

- `.github/workflows/QCA-ALL.yml` cron `0 */6 * * *` → `0 20 * * *`（北京时间凌晨4点，与 Auto-Clean 的 UTC=北京-8h 惯例一致）；无上游更新仍跳过编译。

## 二、upgrade_firmware.py：三处修复

- **下载通道**：直连 GitHub release CDN 在国内被反复重置（WinError 10054/10060），3 次重试全败——这就是首次运行失败的直接原因。改为直连 + ghproxy 类镜像（ghproxy.net / gh-proxy.com，可增删 `MIRROR_TEMPLATES`）依次回退，每源重试 3 次、Range 断点续传；新增资产大小校验防镜像劫持/半包。镜像内容照常过 GitHub digest 双重 sha256 校验。实测中直连下到 97% 被掐断，自动丢弃换镜像续传完成。
- **刷机触发**：`nohup sysupgrade &` 在该路由器上静默失败——BusyBox 精简编译没有 nohup applet（实测 jdcloud_re-cs-07），sysupgrade 根本没启动，脚本干等重启 300s 超时。改为 setsid > nohup > 纯后台子壳三级回退，并在触发后 `pgrep` 确认进程真实存在（日志同步打印 pid），杜绝静默失败。
- **本机环境**：Python 3.14 下 paramiko 缺 `cryptography` 依赖，import 即崩（先于一切业务逻辑）。已重装修复。

## 三、verify_flash.py：SSH 会话断线自动重连

- **现象**：刷机后立即复验时出现 1 项不一致——93-buffy-openclash.sh 五个键"实际None"，且第 3 节满屏 `EXEC-ERR: SSH session not active`。
- **根因**：全程复用单条 SSH 连接，重启后路由器 SSH/网络抖动导致会话死亡；`run()` 捕获异常返回空串，uci 全读成空，把"会话断了"误报成"固件不一致"。路由器稳定后单独复跑即全部通过，证实为误报。
- **修复**：引入连接管理器（`ssh_cli`/`ssh_sftp`），transport 失活自动重连后再继续，各比对函数不再透传 cli/sftp。


针对最新 release（26.08.15-21.46.59）实机验收发现两处固件 bug 并修复：proxy_watch 自加入以来从未成功运行（缺执行位）；`ipv6 'auto'` 与显式 wan6 冲突导致 wan_6 接口每秒翻动。均已在仓库修复，并在路由器上应急修复验证通过。

## 一、proxy_watch.sh 缺执行位（每小时代理探测自加入以来静默失败）

- **现象**：cron `5 * * * *` 每次执行 rc=126（Permission denied），crond 无告警、`/tmp/proxy_watch.log` 从未产生——代理中断时唯一的小时级探测完全失效。
- **根因**：git 索引中该文件为 100644（其余 buffy 脚本均 100755）；`Settings.sh` 的 `cp -rf` 原样烤入固件；`WRT-CORE.yml` Check Scripts 的 `chmod +x` 只作用于 maxdepth 3，buffy 脚本在深度 5 救不到。
- **修复**：`git update-index --chmod=+x`（proxy_watch.sh 与 lib-buffy.sh 一并对齐 755）；`Settings.sh` 拷贝后对 `./files/usr/share/buffy/*.sh` 兜底 `chmod +x`。
- **实机验证**：路由器 chmod +x 后直接执行 rc=0、`proxy 204 OK`、失败标记自动清除。

## 二、wan `ipv6 'auto'` 与显式 wan6 冲突（wan_6 每秒翻动，1d855ec 引入的回归）

- **现象**：pppoe wan 的 `ipv6 'auto'` 自动派生 wan_6 虚拟 dhcpv6 接口，与显式 wan6 形成两个 odhcp6c 同链路、同 DUID 冲突；wan_6 永久 pending 且每秒翻动（实测 15 分钟 1682 条日志），logread 环形缓冲被冲爆（只能回看约 3 分钟，掩盖其他故障痕迹），load ~2.1。IPv6 本身经显式 wan6 一直正常（GUA + /60 PD）。
- **修复**：`Files/etc/config/network` wan 段改为 `option ipv6 '1'`——只协商 IPv6CP、不派生 wan_6，DHCPv6 继续由显式 wan6 负责。
- **实机验证**：路由器 uci 同改并 reload 后 wan_6 消失、翻动停止、wan6 重新拿到 GUA + /60、load 从 2.1 回落至 ~1.4。

## 三、verify_flash.py 两处修正

- `compare_secret` 占位符匹配 `.+?` → `.*?`：可选 secret 未配置时构建期置空注入，空串无法匹配 `.+?`，导致 sing-box config.json 误报 FAIL（本次实发）。
- 新增执行位校验：git 索引为 100755 的文件，路由器 /rom 侧必须可执行（Windows 工作区读不到真实权限位，故以 git 索引为准；校验逻辑见 `git_index_mode`）——正是此前漏掉问题一的盲区。
- 注意：本仓库自身提交不触发 CI 构建（定时任务只比较上游 immortalwrt 是否更新），需手动 workflow_dispatch 或等上游更新后，以上固件侧修复才会进入 release。

## 四、代理检测静默模式：手动停止 OpenClash 不再告警

- **需求**：经 LuCI 手动停止 OpenClash 后，proxy_watch（每小时 204 探测）与 boot_selfcheck（重启后开机自检）仍会探测失败并推送"代理中断/自检失败"告警。
- **难点**：enable=0 不等于"手动停止"——init 的 start_fail() 在**启动失败**时同样会清零 enable（boot_selfcheck 原注释明确记录过此行为），只看 enable 会把最需要告警的静默故障静音。
- **方案**（三处配合）：
  - `Handles.sh` 构建期给 openclash init 增加补丁：start_fail() 失败时额外留下 `/etc/.openclash-start-failed` 标记；start_service() 真正开始启动尝试时清除（enable=0 的空跑不清除，避免"失败后仅重启不处理"时标记丢失、告警静默）；
  - `proxy_watch.sh` / `boot_selfcheck.sh` 按状态分流：enable=0 且无标记 → 手动停止，静默跳过；enable=0 且有标记 → 启动失败，照常告警；enable=1 → 运行期崩溃照常告警（运行期崩溃不会清 enable）。
- **边界**：LuCI 停止按钮会置 enable=0（实机确认），纯 CLI `/etc/init.d/openclash stop` 不改 enable，视为临时中断仍会告警一次——需要静默请用 LuCI 停止或 `uci set openclash.config.enable='0'`。
- **实机验证**：手动停止状态 proxy_watch 跳过（rc=0 不发告警）、boot_selfcheck 0 秒跳过；模拟启动失败（enable=0 + 标记）走告警分支（rc=1、204 FAIL、推送告警）。

## 五、OpenClash 周更任务畸形 cron 行修复（GEO/大陆白名单自动更新静默失效）

- **发现**：26.08.16 固件实机验收发现运行时 crontab 里 OpenClash 自动生成的周更任务是 4 字段畸形行（`0  * *  /usr/share/openclash/openclash_geo.sh ipdb`），busybox crond 整行拒绝 → GEO 数据库/大陆白名单的每周自动更新自始无效（此前被首启引导下载掩盖；旧固件同样存在）。
- **根因**：开机流程 `boot() → restart() → stop_service()` 先 `del_cron` 删除烤入的正确 5 字段行（带 #openclash-cron-task 标记），随后 `add_cron()` 按模板 `0 $(day_time) * * $(week_time) cmd` 重新生成；`geo_update_day_time` / `geo_update_week_time` 等 10 个时刻表选项从未配置，`uci_get_config` 对缺失选项返回空且退出码 0，模板里的 `|| 兜底`永不触发 → 两个字段为空。
- **修复**：`93-buffy-openclash.sh` 补齐 5 组时刻表选项（周一凌晨 0-4 点错峰，与 Files/etc/crontabs/root 烤入版一致），`add_cron` 即可自行生成正确行。
- **实机验证**：设置选项并重启 OpenClash 后，add_cron 重新生成全部 5 行标准 5 字段任务，代理 204 恢复正常。

## 六、性能优化落地（第二轮实机评估产出）

- **sysctl 生效顺序修复**：`/etc/init.d/sysctl` 按字典序应用 `/etc/sysctl.d/*.conf`（字母 > 数字），qca-nss-ecm.conf（conntrack_max=65535）在 `99-` 之后应用、覆盖烤入的 131072（实机复现）。文件改名 `99-` → `zz-network-optimizations.conf` 保证最后应用。
- **TCP 缓冲区上限 1MB → 4MB**：代理两段 TCP 均终结于路由器，单流吞吐上限 ≈ 缓冲/RTT，1MB 在 50ms RTT 下仅 ~160Mbps。
- **BBR**：`GENERAL.txt` 增加 `kmod-tcp-bbr`，sysctl 末行启用（旧固件无模块时该行失败、不影响其余行，新固件自动生效）。
- **find-process-mode: always → off**（`Handles.sh` 构建期注入 MihomoPro.yaml）：路由器场景 LAN 流量永远匹配不到本机进程，always 对每个连接白查一次 /proc。
- **移除 coremark**（每日 4:00 跑分无意义）**与 luci-app-samba4**（零共享空转 ~30MB）。
- **评估结论修正**：首轮评估的「DNS 劫持断链」为误报——测试时 OpenClash 处于手动停止状态，明文解析/污染 IP/无 fake-ip 均为停止态设计行为；运行态受控复测 fake-ip（198.18.0.9）、dnsmasq→7874 劫持、国外域名 AAAA 抑制全部正常。IPv6 泄漏担忧同理撤销。
- **路由器应急**（即时生效）：zz- sysctl 部署（conntrack 131072、缓冲 4MB 实测就位）、samba4 停用、coremark cron 删除、find-process-mode 改 off 并重启验证 204 OK。BBR 与包精简待下次构建。

# 变更记录（2026-08-17）：OpenClash url-test 组 tolerance 注入 + YYDS 新版评估

## 一、url-test 策略组注入 tolerance: 50

- **问题**：legacy 模板的 url-test 锚点（BaseUT）无 tolerance（默认 0），节点延迟 1ms 之差即切换出口 IP，破坏会话一致性（流媒体 IP 风控、网页登录态掉线）。
- **修复**：`Handles.sh` 构建期对 BaseUT 锚点注入 `tolerance: 50`（新节点快 50ms 以上才切换；与 YYDS 新版 Pro v2.0.6 的标配取值一致），幂等防重复注入，模板变更 WARN 跳过。
- **实机验证**：路由器注入后 `clash_meta -t` 校验通过、重启后 204 OK。

## 二、YYDS 新版（Pro v2.0.6）评估结论：维持 legacy

- **兼容性实测**：新版注入真实订阅后 `clash_meta -t` 校验通过，与当前 alpha 核心完全兼容。用户此前"起不来"的原因是新版 proxy-providers 为注释掉的示例行，需取消注释并替换 `YOUR_PRIMARY_URL`/`YOUR_BACKUP_URL`（旧版为中文占位符「优质订阅源地址」）。
- **不迁移的原因**：新版 fake-ip-filter 丢失 `rule-set:China/Direct/Private`（仅 5 个固定域名），国内域名将落入 fake-ip、全部挤进 clash 用户态转发——相比 legacy 的「国内域名真实 IP → nft china_ip_route 内核直连 → NSS 硬件加速」是显著性能退步；另缺少欧盟策略组与 AppleCN/Download/抖快书/XPTV 等规则集。新版取向为软路由 TUN 场景。
- **新版优点择优吸收**：其标配的 `tolerance: 50` 已按上节注入 legacy。

## 三、BBR 本地安装验证：不可行

- 实测 `apk add kmod-tcp-bbr` 失败：固件未配置任何软件源，且自编译内核（fork @1f96307）与官方源 kmod 的 vermagic 不匹配，装上也无法加载。
- 正确路径为下次构建（GENERAL.txt 已含 kmod-tcp-bbr），刷入后 `sysctl -n net.ipv4.tcp_congestion_control` 应输出 bbr（sysctl 行已就位）。

## 四、工具链：一键升级 + uci-defaults 运行时校验 + 离线单测

- **`Scripts/upgrade_firmware.py`（新增）**：一键从 GitHub latest release 下载本设备 sysupgrade 固件并刷入。sha256 三重校验（GitHub 资产 digest → 本地 → 路由器侧，任一不符即中止）；刷机前校验 `board_name` 防刷错设备；nohup 触发防 SSH 断连；刷机后按 uptime 下降确认真重启、等待开机自检（含静默模式跳过分支）再自动运行 `verify_flash.py` 复验。支持 `--dry-run` / `--reset`(sysupgrade -n) / `--tag` / `--no-verify`。
- **`verify_flash.py` 增强**：新增第 2 节「uci-defaults 运行时效果」校验——第 1 节 SKIP 掉的 4 个首启消费脚本（dropbear 解绑 / uhttpd 强制 HTTPS / 防火墙卸载与 WAN v6 放行 / OpenClash 全量选项含 cron 时刻表与凭据一致性）现在有运行时断言，补上文件比对覆盖不到的盲区。
- **`Tests/test_upgrade_firmware.py`（新增）**：18 例离线单测（mock GitHub API / SSH / 下载 / 时间），全部通过。
- 已在 26.08.17-00.13.34 固件实测：30 项文件一致 + 4 项 uci-defaults 效果全绿。

# 变更记录（2026-08-13）：开机噪音根治 + 开机自检/全机体检 + 硬件流卸载修复

在上一轮验收基础上收尾四件事：根治 OpenClash 开机日志噪音、加开机自检与告警、加全机体检脚本、修复硬件流量卸载未默认开启。

## 一、根治 OpenClash 开机 shell 噪音（'1/0: not found' + 'sh: out of range'）

- **现象**：每次开机 logread 里都出现 10 行噪音，夹在「OpenClash Already Stop!」与「OpenClash Already Start!」之间：
  ```
  /etc/rc.d/S99openclash: /etc/rc.common: line 42: 1: not found
  /etc/rc.d/S99openclash: /etc/rc.common: line 42: 0: not found
  ...（line 42~48 各两行）
  /etc/rc.d/S99openclash: sh: out of range
  ```
- **根因（设备实测 + 上游 issue #4822/#5084 确认）**：`boot() -> restart() -> stop_service/start_service` 整条启动链路未重定向输出；`start_service` 的 `do_run_file()` 里那行包管理器检测 `[ "$small_flash_memory" == "1" ] || ... || $(opkg status libc ...) || $(apk list libc ...) && mkdir -p /tmp/etc/openclash && CACHE_PATH=...` 的 `&&`/`||` 优先级与命令替换在 busybox ash 下触发 `1/0: not found` + `sh: out of range`（报错行号落在 `/etc/rc.common` 的 `enable()` 函数体 line 42~48）。纯噪音：核心随后照常 `Start Successful`，不影响任何功能（此前已实测）。
- **修复**（`Scripts/Handles.sh` 构建期补丁，最小改动）：把 `boot()` 末尾的 `restart` 改为 `restart >> "$LOG_FILE" 2>/dev/null`——函数重定向会传导到所有子调用（含后台 `check_core_status`），噪音从 stderr 彻底消失；`LOG_*` 本就写 `/tmp/openclash*.log`，诊断信息不受影响。upstream 结构变化时 WARN 跳过、不阻断构建。

## 二、开机自检（防「看似启动、实际未接管流量」的静默故障）

新增 `Files/usr/share/buffy/boot_selfcheck.sh`（rc.local 开机 120s 后台拉起，flock 防重入）：
- 校验核心 `/etc/openclash/core/clash_meta` 存在且可执行；
- 等 `pidof clash` + external-controller(9090/`cn_port`) 应答（最长 5 分钟）；
- 端到端代理 204（路由器自身经 clash + 显式 7890/7891/7893 端口兜底，最长 5 分钟，规避「启动早期节点未就绪」竞态）；
- 失败写 `/tmp/boot_selfcheck.log` 并推 ntfy `buffy-reason195-router`（同次开机去重）；成功只更新时间戳不打扰。
- 守卫按「MihomoPro.yaml 存在即校验」而非 `enable` 标志——因为 init 的 `start_fail()` 失败时会把 enable 清零，只盯 enable 会漏掉最该告警的静默故障。

## 三、全机体检（非 OpenClash 项）

新增 `Files/usr/share/buffy/health_check.sh`（每日 06:30 cron，可手动运行，失败推 ntfy）：
- WAN：IPv4 默认路由/网关可达/公网 IPv4 可达/IPv6 地址与可达性/DNS 解析；
- DDNS 证书：`reason195.duckdns.org` 可解析 + LE 证书剩余天数（>14 天）；
- dnsmasq 备用上游：`60-fallback.conf` 按真实 conf-dir（`/tmp/dnsmasq.<cfgid>.d`）glob 定位、dnsmasq 运行、本地解析；
- 防火墙：IPv6 放行规则（`Allow-WAN-SSH-v6`/`Allow-WAN-LuCI-v6`）、wan 区域 forward=DROP、IPv6 转发；
- 硬件流量卸载：开关 + nft flowtable 状态。

## 四、修复：硬件流量卸载默认未开启

- **根因**：`92-buffy-firewall.sh` 只设了 `flow_offloading_hw=1`。查 fw4 源码（`fw4.uc` 的 `resolve_offload_devices()`）发现它**先判断软件开关 `flow_offloading`，未开启则直接返回空、根本不生成 flowtable**——只开硬件开关等于没开。
- **修复**：补设 `flow_offloading=1`（软件开关负责生成 flowtable + `flow offload` 规则，硬件开关在其上加 `flags offload`；内核不支持硬件时 fw4 自动回退软件卸载，不会断网）。

---

# 变更记录（2026-08-13 追加）：路由器重启起不来 + 构建阶段预置 GEO/白名单/最新面板

用户反映「路由器重启后起不来，必须手动断电才能恢复网络」，同时要求验证并固化构建阶段的 GEO 数据库、大陆白名单下载与面板版本更新。本轮三项改动均已完成并本地验证。

## 一、修复：重启后起不来（需断电恢复）——qca-ssdk 热重启回归

- **现象**：路由器（京东云 RE-CS-07 / IPQ60XX-WIFI-NO）执行重启后无法正常启动，必须断电重新上电才能恢复网络；冷启动正常。
- **根因（三重证据）**：
  1. 上游 [VIKINGYFY/OpenWRT-CI#351](https://github.com/VIKINGYFY/OpenWRT-CI/issues/351)「05/10之后的60xx-wifi-no版本升级出现重启异常问题」，维护者自认「可能是新版ssdk的问题」；
  2. 上游 2026-05-12 提交 `bb72cd01`（`{qca-nss-dp, qca-ssdk} update to win.nss.1.1.r35`）恰好把 ssdk 从 446db12b 升级到 d9a19649，与本固件实际安装的 `kmod-qca-ssdk 2025.11.14~d9a19649` 吻合；
  3. 新旧 ssdk 源码对比：旧版 `ssdk_driver` **无** `.shutdown` 处理器（重启正常）；新版新增 `.shutdown = ssdk_shutdown`（重启时 `cancel_delayed_work_sync` 停掉 mac/sw 同步工作）。与 OpenWrt 官方已确认的 ath11k 热重启回归（[PR #24601](https://github.com/openwrt/openwrt/pull/24601)：新增 shutdown 处理器 → warm reset 后起不来，仅断电可恢复）同型。
- **修复**（最小改动，恢复旧版已知正常行为）：新增补丁 `Scripts/patches/qca-ssdk-012-drop-ssdk-shutdown-handler.patch`，删除 `ssdk_shutdown()` 及 `.shutdown` 注册；`Scripts/Settings.sh` 在 qualcommax 构建时把补丁拷入 `package/qca-nss/qca-ssdk/patches/`（OpenWrt 自动应用，编号 012 接在现有 011 之后）。已在真实 ssdk 源码上验证补丁干净应用、无残留引用（避免未用 static 函数告警）。
- **验证方式**：重新编译刷入后测试 `reboot`（或 LuCI 重启）即可确认；若仍复现，需串口日志定位（SBL1 卡点 / 内核 boot 卡点）。

## 二、构建阶段预置 GEO 数据库 + 大陆白名单（不再依赖首启联网下载）

此前 OpenClash 的 GEO 数据库与 chnroute 只在路由器首启由 `first_boot_download.sh` 下载（依赖首启网络，失败下次开机重试）。本轮改为 **`Scripts/Handles.sh` 构建时直接下载并烤进固件**，刷机首启即用：

- **GEO 数据库**（下载源与 `openclash_geo.sh` 完全一致，jsdelivr 镜像优先、GitHub 直连兜底）：
  - `GeoIP.dat`（Loyalsoldier/v2ray-rules-dat）→ `/etc/openclash/GeoIP.dat`
  - `GeoSite.dat`（同仓库）→ `/etc/openclash/GeoSite.dat`
  - `ASN.mmdb`（xishang0128/geoip）→ `/etc/openclash/ASN.mmdb`
  - `Country.mmdb`（alecthw/mmdb_china_ip_list lite）→ `/etc/openclash/Country.mmdb`
  - 校验：>10KB 且非 HTML 响应，失败终止构建（与核心/规则集/MihomoPro 同策略）。
- **大陆白名单 chnroute**（源 ispip.clang.cn，与 `openclash_chnroute.sh` 相同）：
  - 下载 `all_cn.txt` / `all_cn_ipv6.txt`，按脚本 fw4 分支逐字节生成 `china_ip_route.ipset` / `china_ip6_route.ipset`（ImmortalWRT 使用 firewall4，`93-buffy-openclash.sh` 已设 `china_ip_route=1`），烤进 `/etc/openclash/`。实测 v4 4337 条 / v6 1617 条。
- **实测**：本机完整跑通构建段脚本——4 个 GEO 文件（17.4MB/10.4MB/12MB/212KB）、v4/v6 ipset、面板 zip 全部下载并落位正确。

## 三、构建阶段预置最新面板（Zashboard / Metacubexd）

openclash 包自带的面板是仓库固定版本（可能滞后）。本轮在构建时用与 `openclash_download_dashboard.sh` 相同的源**拉取最新版并覆盖**：

- **Zashboard**：`Zephyruso/zashboard` gh-pages-cdn-fonts 分支 zip → `/usr/share/openclash/ui/zashboard/`
- **Metacubexd**：`MetaCubeX/metacubexd` gh-pages 分支 zip → `/usr/share/openclash/ui/metacubexd/`
- 校验：解压目录存在且 `index.html` 非空，失败终止构建。实测各 17 个文件、index.html 就位（Metacubexd v1.271.0）。
- 说明：路由器的周更 crontab 与 `first_boot_download.sh` 保留不变（刷机后仍可自动追新）；本改动保证**刷机那一刻就是最新版**。

# 变更记录（2026-08-13）：刷机验收 + 构建修复「OpenClash 核心/规则集烤不进固件」

用户刷入最新 release（IPQ60XX-WIFI-NO-VIKINGYFY-main-26.08.12-05.42.01，上游 de810bc，内核 6.18.41）后验收，发现 OpenClash 首启失败，逐层定位出**两个构建侧缺陷**并已修复（路由器上也已同步修复并全链路验证）。

## 一、缺陷 1：核心烤错路径（首启 "Core is not Detected"）

- **现象**：刷机后 OpenClash 启动即报 `【Meta】Core is not Detected installed` → 联网下载核心 → 版本检查失败 → `enable` 被重置为 0 → 整个科学上网不可用。
- **根因**：`Scripts/Handles.sh` 把核心下载到 `$OC_DIR/root/usr/share/openclash/core/clash_meta`，而 OpenClash master 的规范路径是 **`/etc/openclash/core/clash_meta`**（`openclash_core.sh` 的 `meta_core_path`；init 启动时 `[ ! -f /etc/openclash/clash ]` 才触发下载）。固件里 `/usr/share/openclash/core/clash_meta` 一直存在（10.7MB）但 OpenClash 从不检测该路径。
- **修复**（`Scripts/Handles.sh`）：
  - 下载路径改为 `$OC_DIR/root/etc/openclash/core`（随包 root/ 整体安装到 `/etc/openclash/core/`，Makefile `$(CP) root/*` 已确认）。
  - 下载后校验：文件 >5MB 且 `file` 判定 `ARM aarch64` ELF（构建机为 x86_64，不能直接执行 arm64 二进制）——校验失败**终止构建**，不再静默产出无核心坏固件（原逻辑 `download failed; continuing!`）。
- **实测**：修复后 `/etc/openclash/clash` 软链正常指向核心、9090 API 就绪、`OpenClash Start Successful!`，全程不再触发联网下载。

## 二、缺陷 2：首启规则集空缓存死锁（刷机后全屋 DNS 挂）

- **现象**：核心修好后 OpenClash 能启动，但所有 provider 拉取 `EOF`、系统 DNS 对所有域名返回 "No answer"。
- **根因（首启死锁链）**：规则集（rule-set）无本地缓存 → 需联网下载 → 依赖 DNS 解析 github/jsdelivr 域名 → fake-ip-filter 域名走 nameserver(DoH) 解析 → DoH 连接按 `respect-rules` 路由 → 规则未加载 → 落 `MATCH` **空代理组** → EOF → 全链路断。备用订阅是纯 IP URL（`141.148.169.212`）所以能拉成功，反向印证了「只有域名解析是死的」。线上路由器此前正常是因为规则集已有本地缓存；刷机首启无缓存即死锁（此前的验收漏掉了首启场景）。
- **决定性证据**：包里烤入的 `oc-cn-domain.mrs` 首启直接加载 114,954 条规则 → 证明「规则集烤进固件即可首启生效」。
- **修复**（`Scripts/Handles.sh`）：构建时解析 `MihomoPro.yaml` 的 `rule-providers` 段（兼容 YYDS 内联锚点格式 `{<<: *BehaviorDN, url: ...}` 与展开多行格式），按 OpenClash 路径约定 `./rule_provider/<name>` 把**全部规则集烤进** `$OC_DIR/root/etc/openclash/rule_provider/`，任一失败终止构建。39 个 666OS 规则集 + 包自带 oc-cn-domain.mrs ≈ **1MB**，固件体积影响可忽略。
- **实测**：40 个规则文件就位后重启 OpenClash——China 111,338 条 / Proxy 27,274 条等全部加载，kaze1/github 返回真实 IP、google 返回 fake-ip（198.18.0.18 分流正确），主订阅（[优] Hong Kong 节点）+ 备用订阅均拉取成功，`google/generate_204`=204、baidu=200。
- **顺带**：`MihomoPro.yaml` 下载失败也改为终止构建（原来 `continuing!`，与核心/规则集一致）。

## 三、缺陷 3：rc.local 备用 DNS 落错目录（从未生效）

- **现象**：dnsmasq conf-dir 里始终没有 rc.local 写的 `60-fallback.conf`（备用上游 223.5.5.5 等从未生效）。
- **根因**：`Files/etc/rc.local` 用 `uci show dhcp | sed -n "s/^dhcp\.\([^.]*\)\.type='dnsmasq'.*/\1/p"` 提取 cfgid——但本固件 uci 对匿名 dnsmasq section 打印为 `dhcp.@dnsmasq[0]=dnsmasq`，**不存在 `.type='dnsmasq'` 行**，提取恒为空 → 写到 `/tmp/dnsmasq..d` 错误目录。
- **修复**（`Files/etc/rc.local`）：改用与 OpenClash init 相同的方法——`uci -q show 'dhcp.@dnsmasq[0]'` 首行 awk 取 cfgid，再读 `/tmp/etc/dnsmasq.conf.<cfgid>` 的 `conf-dir=`；带 `/tmp/etc/dnsmasq.conf.*` 兜底。已在路由器实测：cfgid=cfg01411c、DIR=/tmp/dnsmasq.cfg01411c.d；停用 OpenClash 期间 baidu/github 正常解析（备用上游接住），OpenClash 重启后 `60-fallback.conf` 保留不被清理。

## 四、刷机验收结论（其余项全部通过）

- 固件版本：与最新 release 完全一致（上游 de810bc / 内核 6.18.41）。
- 核心路径、规则集、MihomoPro.yaml（22.8KB，含订阅注入）、fake-ip-filter 6 条、第二 DNS（reason195.duckdns.org → 真实 IP 13.251.105.66）、dnsmasq cachesize=0、备用上游、DDNS、防火墙 v6 放行、证书自愈、cron 定时任务均按设计就位。
- 首次开机引导：GeoIP/GeoSite/chnroute 更新成功；Zashboard/Metacubexd 面板更新警告（当时 DNS 尚在恢复中），下次开机自动重试（设计行为）。
- 路由器已同步修复：`/etc/openclash/core/clash_meta` 就位、40 个规则集就位、修复版 `/etc/rc.local` 上线（与仓库 HEAD 比对字节一致后覆盖），重启后可自恢复。

# 变更记录（2026-08-12）

本轮工作分两部分：**① 在路由器（京东云 RE-CS-07 / ImmortalWRT SNAPSHOT）上在线完成了一系列优化与修复**；**② 把全部改动固化进本仓库的 `Files/` 与 `Config/`，使重新编译的固件开箱即用（即插即用）**。

---

## 一、路由器在线调整（已全部生效并验证）

### 1. DNS 备用上游 + strict-order（故障切换）
- 现象：dnsmasq 只转发 `127.0.0.1#7874`（OpenClash），clash 一挂全屋 DNS 即断。
- 处理：新增备用上游 `223.5.5.5` / `119.29.29.29` / `2400:3200::1`，并开启 `strictorder`（保证正常时 100% 走 clash 的 fake-ip，只有 clash 不可达才降级备用，避免 fake-ip 模式被真实 IP 绕过）。
- 实测：停用 OpenClash 期间 baidu/github 均正常解析（备用上游接住）；恢复后 fake-ip 正常。
- 关键实现细节：备用服务器**不能**写进 uci 的 `server` 列表——OpenClash 看门狗每 ~30 秒会把该列表强制重置为只剩 7874 一条。因此备用上游写入 **dnsmasq conf-dir**（`/tmp/dnsmasq.<cfg>.d/60-fallback.conf`，看门狗不管理），由 `rc.local` 每次开机重建。

### 2. dnsmasq DNS 缓存（cachesize=2048）持久化
- 现象：`cachesize` 反复被改回 0（OpenClash `disable_masq_cache=1` 的看门狗逻辑 + 启动时无条件归零的 bug）。
- 处理：
  - OpenClash 配置 `disable_masq_cache` 1 → **0**（看门狗不再强制归零）；
  - `dnsmasq_cachesize` 8000 → **2048**（OpenClash 自身记账值同步）；
  - `cachesize_dns` 1 → **0**（清理停止时误恢复为 0 的旧记账）。
  - 完整重启 OpenClash 验证：cachesize 保持 2048。

### 3. DDNS 修复（IPv6 远程访问）
- 现象：已有 DuckDNS 配置（reason195.duckdns.org）从不更新——`ip_interface` 写的是接口名 `wan6`（不存在），实际应写设备名 **`pppoe-wan`**；且 `ddns-scripts` 包此前未安装。
- 处理：修正 `ip_interface`，补装 `ddns-scripts` + `luci-app-ddns`。验证：`reason195.duckdns.org AAAA = 2409:8a5c:1403:4fed:...`（阿里/腾讯 DoH 均可查到），每 10 分钟自动检查更新。

### 4. 防火墙 IPv6 放行（外网访问路由器）
- 新增两条规则（`family ipv6`，`src wan`）：
  - `tcp 22`（SSH）
  - `tcp 80/443`（LuCI / HTTPS）
- dropbear 移除 `DirectInterface lan` 绑定，改为监听所有接口（否则外网 SSH 连不上）。
- 验证：通过 WAN v6 访问 LuCI 返回 200。

### 5. LuCI HTTPS（Let's Encrypt 正式证书）
- uhttpd 开启 `redirect_https`（HTTP 自动 307 跳转 HTTPS）。
- 用 acme.sh（DNS-01 验证，走 DuckDNS TXT，不依赖入站端口）+ DuckDNS 插件签发正式 LE 证书，部署到 uhttpd。
- 验证：Windows schannel 信任该证书链；外网 `https://reason195.duckdns.org` 无告警。
- 续期自动化：每日 00:00 `acme renew` + 00:05 重载 uhttpd。

### 6. 证书续期失败告警（新增）
- DuckDNS 无推送 API、路由器无邮件账户，故选用 **ntfy.sh** 推送（零配置，手机装 ntfy App 或直接访问网页订阅即可收到）。
- 脚本 `/usr/share/buffy/cert_check.sh`（每日 00:20 运行）：
  - 证书缺失 → 尝试签发，连续失败 ≥3 次推送告警；
  - 证书剩余 <14 天 → 尝试续期，失败推送告警；
  - 签发成功 → 自动把 uhttpd 切到 LE 证书。
- 订阅地址：`https://ntfy.sh/buffy-reason195-cert`。
- 改 `NTFY` 变量即可切换 Bark / ServerChan 等通道。

### 8. 按 Aethersailor 方案调整 OpenClash（2026-08-12 追加）
用户要求按 [Custom_OpenClash_Rules 设置方案](https://github.com/Aethersailor/Custom_OpenClash_Rules/wiki/OpenClash-%E8%AE%BE%E7%BD%AE%E6%96%B9%E6%A1%88) 调整，逐项落地并验证：
- **cachesize 归 0**：`disable_masq_cache` 0→**1**、`dnsmasq_cachesize`→**0**、`cachesize_dns`→**1**、dhcp `cachesize`→**0**。重启后运行期 `cache disabled`，方案要求的「禁止 Dnsmasq 缓存 DNS」生效（此前的 2048 缓存工作按用户决定撤销）。
- **第二 DNS（DDNS 域名返回真实 IP）**：采用 LuCI「DNS 设置」页的**第二DNS服务器**开关（`enable_custom_domain_dns_server=1` + `custom_domain_dns_server=223.5.5.5`，dnsmasq 侧，`server=/reason195.duckdns.org/223.5.5.5`）。验证：该域名返回真实 IP（13.251.105.66 / 2409:8a5c:...），不再被 fake-ip 劫持。
- **修正（2026-08-12）**：此前误用 `custom_name_policy`（nameserver-policy，clash DNS 引擎层）实现近似效果——那不是方案内容，且经实测在 0.47.156 下**未真正生效**（运行 yaml 无 nameserver-policy 段、无 reason195 条目）。已改回方案对应的 dnsmasq 侧开关，并关闭失效的 `custom_name_policy`；`custom_fakeip_filter` 则因后续发现的真实需求重新启用（见下节 9）。
- **GeoIP Dat**：`enable_geoip_dat` 0→**1**。
- **清理 Fallback 组**：禁用 `dns.google/dns-query`、`dns.cloudflare.com/dns-query`（方案要求无 fallback，非直连域名交远端解析）。
- **自动更新**：GEO/GeoIP/白名单数据库自动更新本就开启（每周，满足方案要求）；**配置本体的自动更新不适用**——当前是手动 YAML 路径（无订阅条目），方案三选一中的自动更新需改为订阅转换/覆写模块，为避免重蹈断网覆辙未切换。
- 全程带备份（`/root/bak-buffy/`）分步验证，未出现断网；重启后直连域名正常解析、代理域名仍 fake-ip、代理出口仍马来西亚。
- 说明：clash DNS 的 `ipv6: false`（方案在出站不支持 IPv6 时的标准做法）会过滤 AAAA——局域网内用域名访问路由器时只拿到 A 记录（DuckDNS 服务器地址），请直接使用 `192.168.1.1`；外网访问不受影响（手机用自己的 DNS 解析 AAAA）。

### 9. 刷机后验收与重大修复：provider 拉取全部 EOF（2026-08-12 追加）

刷机后的固件 OpenClash 无法拉取任何 provider（主订阅、规则源全部 `EOF`），全网断。逐层排查最终定位：

- **表象**：`[Provider] 优质服务商 pull error: Get "https://kaze1...": EOF`（主订阅+全部域名类规则源失败，仅 IP 直连的备用订阅成功）。
- **排除项**：核心二进制（裸跑对照试验）、nft 防火墙规则（清空规则后仍失败）、YAML 锚点（666OS 模板的 `&2/*2` 锚点结构、展开后仍失败）、TUN、IPv6 路由（补默认路由后 ping6 通）——均非根因。
- **根因（决定性证据）**：clash 的 SOCKS 出站完全正常（kaze1 经规则 DIRECT 得 403 可达），但 **clash DNS 对 kaze1 返回 fake-ip（198.18.0.128）**。provider 定义 `proxy: DIRECT` 拉取时域名经 respect-rules + fake-ip DNS 解析成 198.18.x.x，DIRECT 直连 fake-ip 必然 EOF；而普通连接走了规则（DIRECT 规则 → 真实 IP）所以正常。
- **修复（验证有效）**：启用 OpenClash 的 `custom_fakeip_filter`，把「路由器自身需直连」的域名加入 fake-ip-filter（强制解析真实 IP）：`+.aisaka-taiga.com`（主订阅）、`+.duckdns.org`（DDNS/acme）、`+.github.com`/`+.githubusercontent.com`/`+.githubassets.com`（规则源/面板下载）、`+.jsdelivr.net`（核心/Geo 下载）。
- **验证结果**：主订阅 19818B、备用 1836B 拉取成功，0 pull error；kaze1/duckdns/github 解析真实 IP、google 仍 fake-ip（分流正确）；baidu 200、google 200（经代理）、DuckDNS API 200（DDNS/acme 通路恢复）。
- 锚点排除：666OS 模板的 YAML 锚点/合并键曾高度嫌疑（展开后仍失败），实测**锚点非根因**——带锚点与展开版在修复后均验证可用。live 源配置保留固件烘焙的原始（带锚点）版本，与下次固件一致。

### 10. 订阅更新后 custom_fakeip_filter 持久性验证与自愈加固（2026-08-12 追加）

- **验证结论：更新订阅后修复依然生效**。模拟完整更新流程（重新下载 666OS YYDS 模板 → 注入机场订阅 URL → 替换 `config/MihomoPro.yaml` → 重启 OpenClash）后：运行 yaml 的 fake-ip-filter 自定义条目仍为 6 条、0 pull error、DNS 分流正常、出站正常。原因：`custom_fakeip_filter=1` 存于 uci（overlay），列表文件存于 `/etc/openclash/custom/`（overlay），`yml_change.sh` 每次生成配置时重新合并（`merge_list_from_file` 自带去重）。
- **已排查无风险的操作**：OpenClash stop/restart 的残留清理只删 `/tmp` 与 dnsmasq 配置（`dnsmasq_openclash_custom_domain.conf` 等），**不触碰 `/etc/openclash/custom/`**；`one_key_update`/`plugin_update` 只更新核心/插件，不重置 uci 配置；LuCI「更新配置」（`action_update_config`）走 `openclash.sh` → yml_change 重新合并；provider 节点更新只动 `proxy_provider/` 缓存。
- **自愈加固（rc.local）**：每次启动检查 `custom_fakeip_filter=1` 与列表文件存在性，被误删/改回 0 时自动恢复（内容与 `Files/etc/openclash/custom/openclash_custom_fake_filter.list` 一致）。已实测：删除列表 + 标志归 0 → 运行自愈块 → 列表重建、标志恢复 1 → 重启后运行 yaml 仍 6 条、0 错误。
- **刷机即自愈**：列表文件烘焙进 `/rom`（Files/ → rootfs），恢复出厂设置后 uci-defaults 重新执行 + `/rom` 文件保留，修复不丢。

### 7. 其他排查结论
- **SSH "密码错误" 根因**：非路由器故障，是 `sshpass` 在 Git Bash 下的 PTY 兼容问题。改用 OpenSSH `SSH_ASKPASS` 机制后 root/root 正常登录。
- **SSH 主机密钥变更告警**：known_hosts 里 192.168.1.1 的旧条目来自刷机前的旧固件，已清理（备份 `known_hosts.old`）。
- **cachesize 历史波动**（8000↔0）：OpenClash 自身管理行为，非人为。

---

## 二、固件化改动（本仓库）

### 软件包（`Config/GENERAL.txt`）
新增：
```
CONFIG_PACKAGE_ddns-scripts=y
CONFIG_PACKAGE_ddns-scripts-duckdns=y
CONFIG_PACKAGE_luci-app-ddns=y
CONFIG_PACKAGE_acme=y
```

### OpenClash 来源分支（`Scripts/Packages.sh`）
- `UPDATE_PACKAGE "openclash" "vernesong/OpenClash" "dev"` → **`master`**（稳定分支，与路由器已升级的 0.47.156 一致；已验证 master/dev/0.47.110/0.47.156 的默认配置逐字节相同，`93-buffy-openclash.sh` 完全兼容）。

### 配置文件（`Files/etc/config/`）
| 文件 | 改动 |
|---|---|
| `dhcp` | `cachesize`=**0**（按方案禁用 dnsmasq 缓存）；`quietdhcp 1`、`strictorder 1`、`rebind_domain cn.ntp.org.cn`（修复 DNS-rebind 误报）；SLAAC 混合 RA、静态租约（7 台设备） |
| `ddns` | `ip_interface` wan6→**pppoe-wan**（DDNS 修复），DuckDNS token |
| `network` | PPPoE 账号/密码、LAN 网段、IPv6 中继（wan6/modem） |
| `system` | 主机名 `OWRT`、时区 `CST-8`/`Asia/Shanghai`、NTP 国内服务器 |
| `acme` | **新增**：LE 证书配置（DNS-01 + DuckDNS，含 token），account_email 为真实邮箱 |
| `homeproxy` | 保留用户节点（edgetunnel）与自定义 DNS（未启用） |
| `upnpd` | 保留自定义 UUID / STUN（启用状态） |
| `ubootenv` / `cpufreq` / `autoreboot` / `fstab` / `openssl` / `partexp` / `mdmconfig` / `wireless` | 设备相关或含自定义值的配置，保留 |
| `crontabs/root` | 新增：00:00 续期 / 00:05 重载 uhttpd / 00:20 证书检查告警；周一面板周更（05:00 Zashboard / 06:00 Metacubexd，`openclash_download_dashboard.sh`） |

### 自定义项脚本（`Files/etc/uci-defaults/`，新增）
按「仓库只保留自定义项、其余默认选项由软件包自动生成」原则，把整文件覆盖改为**首次开机 uci-defaults 脚本**（默认选项随软件包版本自动继承，重置/重刷后同样生效）：

| 脚本 | 设置的自定义项 |
|---|---|
| `90-buffy-dropbear.sh` | 删除 `DirectInterface lan`（监听所有接口，外网 SSH 可达）；其余用 dropbear 包默认 |
| `91-buffy-uhttpd.sh` | `redirect_https=1` + 监听 443（自签证书首启自动生成，LE 证书签发后自动切换）；其余用 uhttpd 包默认 |
| `92-buffy-firewall.sh` | 新增 `Allow-WAN-SSH-v6`（tcp 22）/ `Allow-WAN-LuCI-v6`（tcp 80/443）两条 v6 放行规则 + `flow_offloading_hw`/`fullcone6` + wan 区域 `forward=DROP`；区域、默认规则及各软件包 include 均由包自行管理 |
| `93-buffy-openclash.sh` | `en_mode/operation_mode=fake-ip`、`redirect_dns=1`、`enable_respect_rules=1`、`log_level=error`、`china_ip_route=1`、`core_type=Meta`、`core_version=linux-arm64`、`github_address_mod`（镜像）、`enable_geoip_dat=1`、第二 DNS（`enable_custom_domain_dns_server=1` + `custom_domain_dns_server=223.5.5.5`，dnsmasq 侧）、`skip_proxy_address=1`、Meta sniffer、GEO/GeoIP/白名单自动更新、`disable_quic_go_gso`、dashboard 与 API 认证；dns_servers 等其余全部用包默认 |

> 说明：openclash 的 `enable`/`config_path` **不**在 uci-defaults 里设置——`rc.local` 检测到 `/etc/openclash/config/MihomoPro.yaml` 存在时才启用，避免空配置空转。`cachesize_dns`/`dnsmasq_cachesize` 为 OpenClash 运行时记账字段，不固化。

### 删除的冗余文件（与软件包默认值逐字节一致，软件包会自动生成）
用路由器本地 apk 仓库 `apk fetch` + `apk extract` 提取**同版本**包默认配置逐一比对后删除：

- `Files/etc/config/dropbear`、`uhttpd`、`firewall`、`openclash` —— 改为上方 uci-defaults 脚本
- `Files/etc/config/rpcd`、`etherwake`、`samba4`、`syncdial`、`luci`、`radius`（wpad 自带）、`sing-box` —— 与包默认逐字节一致
- `Files/etc/config/ubihealthd`、`wolultra` —— 空文件且无包归属
- `Files/etc/ppp/options`、`filter`、`chap-secrets` —— 与 ppp 包默认一致

### 启动脚本（`Files/etc/rc.local`）
- 每次开机重建 dnsmasq 备用上游 conf 文件（`/tmp` 重启即清）+ 重启 dnsmasq；
- 开机 ~90 秒后台触发证书自愈（首次开机即尝试签发 LE 证书）；
- 开机 ~30 秒后台触发首次引导（等 OpenClash 就绪 + 科学上网可用后自动更新 GEO 数据库 / 大陆白名单 / Zashboard / Metacubexd）。

### 新增脚本
- `Files/usr/share/buffy/cert_check.sh` —— 证书健康检查 + ntfy 告警（见上）。
- `Files/usr/share/buffy/first_boot_download.sh` —— 首次开机引导：等 OpenClash 启动完成、科学上网可用后，后台自动更新 GEO 数据库（GeoIP/GeoSite/ASN/Country，`openclash_geo.sh all`）、大陆白名单（chnroute v4/v6，`openclash_chnroute.sh`）、面板版本（Zashboard / Metacubexd，`openclash_download_dashboard.sh`）；成功写标记 `/etc/.openclash-bootstrap-done` 仅执行一次，失败下次开机重试。
- `Files/usr/lib/acme/client/dnsapi/dns_duckdns.sh` —— acme.sh 的 DuckDNS DNS-01 插件（acme 包不自带，需随固件补齐）。
- `Files/etc/openclash/custom/openclash_custom_domain_dns.list` —— 第二DNS服务器域名列表（`reason195.duckdns.org`，dnsmasq 侧，经 223.5.5.5 解析真实 IP）。
- **已删除** `openclash_custom_fake_filter.list` / `openclash_custom_domain_dns_policy.list` —— 包自带模板文件（luci-app-openclash 自带），旧方案残留；相关开关 `custom_fakeip_filter`/`custom_name_policy` 已关闭（包默认 0），不再烘焙以冻结模板。

---

## 三、固件开箱行为（编译刷机后）

1. **DNS**：dnsmasq 缓存按方案禁用（cachesize 0）；备用上游 223.5.5.5 / 119.29.29.29 / 2400:3200::1 自动就位；clash 异常时全屋 DNS 不中断（严格模式下正常时仍 100% 走 clash fake-ip）；`reason195.duckdns.org` 返回真实 IP（第二 DNS）。
2. **DDNS**：开机即向 DuckDNS 上报公网 IPv6（PPPoE 重拨自动跟进）。
3. **远程访问**：外网 `ssh root@reason195.duckdns.org` 与 `https://reason195.duckdns.org` 可用（防火墙已放行 v6）。
4. **HTTPS**：开机先用自签证书过渡，~90 秒后后台签发正式 LE 证书并自动切换，浏览器无告警；每日自动续期，失败推送 ntfy 告警。
5. **DNS-rebind**：`cn.ntp.org.cn` 等含内网 IP 的域名已放行，局域网 NTP 对时不再被误拦。
6. **首次开机自动更新**：等 OpenClash 启动完成、科学上网可用后，后台自动更新 GEO 数据库（GeoIP/GeoSite/ASN/Country）、大陆白名单（chnroute v4/v6）与面板版本（Zashboard / Metacubexd）；任一步失败下次开机自动重试，全部成功后不再重复（标记 `/etc/.openclash-bootstrap-done`，日志 `/tmp/first_boot_download.log`）。

---

## 四、GitHub Secrets 注入机制（2026-08-12 新增）

敏感值不再入库，改为**占位符 + CI 构建时注入**：

| Secret | 注入位置 | 说明 |
|---|---|---|
| `PPPOE_USERNAME` / `PPPOE_PASSWORD` | `Files/etc/config/network` | PPPoE 拨号账号密码 |
| `DDNS_TOKEN` | `Files/etc/config/ddns` + `Files/etc/config/acme` | DuckDNS token（两处同步） |
| `HP_ADDRESS` / `HP_UUID` | `Files/etc/config/homeproxy` | VLESS 节点地址 / UUID（address/tls_sni/ws_host 三处共用 HP_ADDRESS） |
| `MAIN_AIRPORT_SUB` / `BACKUP_AIRPORT_SUB` | `Scripts/Handles.sh`（构建时写入 MihomoPro.yaml） | 机场主 / 备用订阅地址（YYDS 模板中的「优质订阅源」「备用订阅源」占位符） |
| `ROUTER_ROOT_PASSWORD` | `Files/etc/shadow` | 生成 SHA-256 crypt 哈希（`openssl passwd -5`，与 OpenWrt `$5$` 格式一致）写入 root 行 |

**工作机制**：
- `Files/` 内以 `@@SECRET_NAME@@` 占位符替代明文；`Scripts/Settings.sh` 拷贝 `Files/` 后调用 `inject_secret()`（python3 字面替换，无正则/转义陷阱）注入；root 密码单独生成哈希写 shadow。
- 任何必需 secret **未设置时构建直接失败**（exit 1），且注入后有占位符残留检查——绝不产出带占位符的坏固件。
- `QCA-ALL.yml` 调用 `WRT-CORE.yml` 时 `secrets: inherit`，secrets 以环境变量传入。
- 已用含特殊字符（`&`/`|`/`\`）的密码在本地完整模拟注入流程验证：所有位置替换正确、无残留、shadow 行 9 字段格式完整。

---

## 五、注意事项

- **敏感信息**：全部敏感值已通过 GitHub Secrets 注入，仓库内无明文（`Files/etc/shadow` 保留出厂 root 密码哈希作为兜底，构建时被 `ROUTER_ROOT_PASSWORD` 覆盖）。请确保仓库为私有。
- **account_email**：已与路由器实时状态同步为 `reason195@gmail.com`（Let's Encrypt 到期提醒会发到该邮箱，非敏感值保留明文）。
- **仓库与路由器一致性**：已逐文件比对同步；`ddns`/`acme`/`network`/`system`/`rc.local` 与路由器实时状态字节级一致。`dhcp` 与 live 仅选项顺序差异（功能等价）；`crontabs/root` 未烧入 `coremark` 行（该包安装时自行添加）。
- **配置简化重构**（本次新增）：已用路由器本地 apk 仓库提取的同版本包默认配置，在隔离 UCI 环境（`uci -c` 包装器）中对 4 个 uci-defaults 脚本做了端到端验证——基线为纯包默认（`DirectInterface=lan`、`redirect_https=0`、wan `forward=REJECT`、`log_level=0`），运行后全部正确应用，`enable` 保持默认 0（避免空配置空转），`dns_servers` 等默认内容原样保留。
- **关于烘焙的凭据**：`Files/etc/dropbear/*_host_key` 仍烘焙了 SSH 主机密钥（每台用同一固件的设备共享同一套主机密钥）。如担心固件分发后的安全（同密钥可互信 MITM），建议删除——dropbear 首启会自动重新生成。root 密码已由 `ROUTER_ROOT_PASSWORD` secret 在构建时覆盖，刷机后为 secret 值。
- **OpenClash 升级后**：`disable_masq_cache=1` 是按方案设定的期望状态（cachesize 0）。若后续版本/设置把它改回 0，cachesize 会回升——此时确认是否仍符合方案意图。
- **自动更新说明**：配置本体（MihomoPro.yaml）是手动 YAML 路径，无订阅条目，无法自动更新；更新配置需手动在 OpenClash 中重新获取或重新编译固件（GEO/GeoIP/白名单数据库已每周自动更新）。
- **ntfy 订阅**：`https://ntfy.sh/buffy-reason195-cert`（网页直接订阅，或手机 App）。仅失败/临期时推送，不会刷屏。
- **IPv4 仍是 CGNAT**：外网访问依赖 IPv6，客户端需有 IPv6（手机蜂窝网络默认支持）。
