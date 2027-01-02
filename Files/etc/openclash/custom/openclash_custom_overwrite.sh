#!/bin/sh
# OpenClash 自定义覆写钩子：插件每次生成运行配置后调用，$1 = 生成的 config.yaml。
# 只改运行配置（/etc/openclash/config/…），订阅刷新会重写，因此每次都要跑。
# 依赖插件自带的 /usr/share/openclash/ruby.sh（ruby_edit）与本机 ruby + YAML。

CONFIG_FILE="$1"
[ -s "$CONFIG_FILE" ] || exit 0

. /usr/share/openclash/ruby.sh

# ruby_edit 的值按 Ruby 表达式执行，字符串必须自带引号。
# 注：Mihomo 新版核心已移除 global-client-fingerprint，改为下方为各 proxy-provider 注入
# override.client-fingerprint（与插件「客户端指纹」选项写的是同一个键，保证订阅也带上）。
# Ruby 4 的 INTEGER 节点不在插件白名单内；to_i 保持缓存大小为整数。
ruby_edit "$CONFIG_FILE" "['dns']['cache-size']" '"4096".to_i'
# 只监听回环：dnsmasq 以 127.0.0.1#7874 为唯一上游，LAN 侧 53 端口由 dnsmasq 提供。
# 监听 0.0.0.0 会让客户端绕过 dnsmasq 直连 7874，绕过 fake-ip-filter 与租约解析。
ruby_edit "$CONFIG_FILE" "['dns']['listen']" '"127.0.0.1:7874"'

# 单次 Ruby 进程完成全部 YAML 覆写（仅一次 YAML.load_file + YAML.dump，避免嵌入式路由重复解析）：
#   1) 移除废弃的 global-client-fingerprint，为各 proxy-providers 注入 override.client-fingerprint: chrome
#   2) 注入跨地区 url-test「自动选择」，并把「默认代理」首项固定为它（不再注入「美国优先」fallback）
#   3) 存在「备用服务商」时注入「备用自动」「备用策略」；微软服务/人工智能/谷歌服务/苹果服务/社交平台
#      首项固定为「备用策略」（与 192.168.1.2 实机当前选择一致）
#   4) 切为 fake-ip-filter-mode: rule，置顶 Google Play 与规则集误收的境外/测漏域名返回 fake-ip 并走代理，
#      其余原有例外（Tailscale / Telegram / OpenClaw / 小米 / Apple 推送 / Docker 等）转为 real-ip，并置顶 Tailscale DIRECT 规则
#   5) 将 proxy-server-nameserver 升级为加密国内 DoH（223.5.5.5 / 1.12.12.12）
ruby -ryaml -rYAML -I /usr/share/openclash -E UTF-8 -e '
  path = ARGV[0]
  data = YAML.load_file(path)
  exit 0 unless data.is_a?(Hash)

  # 1) 指纹覆写：移除废弃顶层键，补齐各 proxy-providers 的 override.client-fingerprint
  data.delete("global-client-fingerprint")
  if data["proxy-providers"].is_a?(Hash)
    data["proxy-providers"].each_value do |p|
      next unless p.is_a?(Hash)
      p["override"] ||= {}
      p["override"]["client-fingerprint"] ||= "chrome" if p["override"].is_a?(Hash)
    end
  end

  # 2) 代理组覆写：自动选择 / 备用策略 / 各策略组首选
  groups = data["proxy-groups"]
  if groups.is_a?(Array)
    default = groups.find { |g| g.is_a?(Hash) && g["name"] == "默认代理" }
    if default && default["proxies"].is_a?(Array)
      members = default["proxies"].reject { |name| ["自动选择", "直接连接"].include?(name) }
      unless members.empty?
        filter = "^(?!.*(DIRECT|REJECT|直接连接|群|邀请|返利|循环|官网|客服|网站|网址|获取|订阅|流量|到期|机场|下次|版本|官址|备用|过期|已用|联系|邮箱|工单|贩卖|通知|倒卖|防止|国内|地址|频道|无法|说明|使用|提示|特别|访问|支持|教程|关注|更新|作者|加入|USE|USED|TOTAL|EXPIRE|EMAIL|Panel|Channel|Author))"
        auto = groups.find { |g| g.is_a?(Hash) && g["name"] == "自动选择" }
        unless auto
          auto = {
            "name" => "自动选择",
            "icon" => "https://github.com/Koolson/Qure/raw/master/IconSet/Color/Auto.png"
          }
          groups.unshift(auto)
        end
        auto["type"] = "url-test"
        auto["url"] = "https://www.google.com/generate_204"
        auto["interval"] = 180
        auto["tolerance"] = 50
        auto["timeout"] = 5000
        auto["lazy"] = false
        auto["expected-status"] = 204
        auto["empty-fallback"] = "DIRECT"
        if data["proxy-providers"].is_a?(Hash) && data["proxy-providers"].key?("优质服务商")
          auto["use"] = ["优质服务商"]
          auto.delete("include-all")
        else
          auto["include-all"] = true
          auto.delete("use")
        end
        auto["filter"] = filter
        auto.delete("proxies")

        # 默认代理首项固定为跨地区「自动选择」（26.12.30 移除「美国优先」fallback 组）
        first = "自动选择"
        # 「自动选择」同时作为兜底成员与手动选项保留，但不能重复出现在 select 组里
        tail = default["proxies"].include?("直接连接") ? ["直接连接"] : []
        default["proxies"] = [first] + members + tail
      end
    end

    # 备用策略：单独聚合「备用服务商」（独享节点），含自动测速「备用自动」与手动选节点，
    # 并注入所有含「全球手动」的 select 策略组。
    if data["proxy-providers"].is_a?(Hash) && data["proxy-providers"].key?("备用服务商")
      backup_auto = groups.find { |g| g.is_a?(Hash) && g["name"] == "备用自动" }
      unless backup_auto
        backup_auto = {
          "name" => "备用自动",
          "icon" => "https://github.com/Koolson/Qure/raw/master/IconSet/Color/Auto.png"
        }
        groups.push(backup_auto)
      end
      backup_auto["type"] = "url-test"
      backup_auto["use"] = ["备用服务商"]
      backup_auto["url"] = "https://www.google.com/generate_204"
      backup_auto["interval"] = 180
      backup_auto["tolerance"] = 50
      backup_auto["timeout"] = 5000
      backup_auto["lazy"] = false
      backup_auto["expected-status"] = 204
      backup_auto["empty-fallback"] = "DIRECT"
      backup_auto["hidden"] = true
      backup_auto.delete("proxies")
      backup_auto.delete("include-all")
      backup_auto.delete("filter")

      backup_select = groups.find { |g| g.is_a?(Hash) && g["name"] == "备用策略" }
      unless backup_select
        backup_select = {
          "name" => "备用策略",
          "icon" => "https://github.com/Koolson/Qure/raw/master/IconSet/Color/Server.png"
        }
        gm_idx = groups.index { |g| g.is_a?(Hash) && g["name"] == "全球手动" }
        gm_idx ? groups.insert(gm_idx, backup_select) : groups.push(backup_select)
      end
      backup_select["type"] = "select"
      backup_select["proxies"] = ["备用自动"]
      backup_select["use"] = ["备用服务商"]
      backup_select.delete("include-all")
      backup_select.delete("filter")

      # 美国优先已移除（26.12.30）：不再有任何组引用它，也不再把它作为备用策略的兜底成员。

      groups.each do |g|
        next unless g.is_a?(Hash) && g["type"] == "select" && g["proxies"].is_a?(Array)
        next if g["name"] == "备用策略" || g["proxies"].include?("备用策略")
        idx = g["proxies"].index("全球手动")
        next unless idx
        g["proxies"] = g["proxies"].dup
        g["proxies"].insert(idx, "备用策略")
      end

      # 各策略组首选「备用策略」：与 192.168.1.2 实机当前选择一致（store-selected 仍记住后续手动选择）
      %w[微软服务 人工智能 谷歌服务 苹果服务 社交平台].each do |name|
        g = groups.find { |x| x.is_a?(Hash) && x["name"] == name }
        next unless g && g["proxies"].is_a?(Array) && g["proxies"].include?("备用策略")
        g["proxies"] = ["备用策略"] + (g["proxies"] - ["备用策略"])
      end
    end
  end

  # 3) 将 fake-ip-filter 切为 rule 模式：Google Play 与误收境外/测漏域名置顶走 fake-ip，
  #    原有例外（Tailscale / Telegram / OpenClaw / 小米 / Apple 推送 / Docker 等）保留为 real-ip；
  #    同时将 proxy-server-nameserver 升级为加密国内 DoH（防明文 UDP 53 劫持/窥探）。
  gp_rules = [
    ["DOMAIN-SUFFIX", "googleapis.cn"],
    ["DOMAIN-SUFFIX", "xn--ngstr-lra8j.com"],
    ["DOMAIN-SUFFIX", "gvt1.com"],
    ["DOMAIN-SUFFIX", "gvt2.com"],
    ["DOMAIN-SUFFIX", "gvt3.com"],
    ["DOMAIN", "dl.google.com"],
  ]
  force_proxy_rules = [
    ["DOMAIN-SUFFIX", "browserleaks.com"],
    ["DOMAIN-SUFFIX", "whoami.akamai.net"],
    ["DOMAIN", "cbsnewshd-lh.akamaihd.net"],
    ["DOMAIN", "f24hls-i.akamaihd.net"],
    ["DOMAIN", "blzddist1-a.akamaihd.net"],
  ]
  dns = data["dns"]
  if dns.is_a?(Hash)
    old = Array(dns["fake-ip-filter"]).dup
    %w[
      +.tailscale.com +.tailscale.io +.tailscale.net
      +.telegram.org +.t.me +.telegram.me +.telegram-cdn.org +.cdn-telegram.org
      +.catalog.openclaw.ai +.miwifi.com +.market.xiaomi.com +.push.apple.com +.docker.io
    ].each do |d|
      old << d unless old.include?(d)
    end
    out = (gp_rules + force_proxy_rules).map { |t, d| "#{t},#{d},fake-ip" }
    dns["proxy-server-nameserver"] = [
      "https://223.5.5.5/dns-query",
      "https://1.12.12.12/dns-query",
    ]
    append_rule = lambda { |r| out << r unless out.include?(r) }
    has_oc_cn = data["rule-providers"].is_a?(Hash) && data["rule-providers"].key?("oc-cn-domain")
    old.each do |item|
      s = item.to_s.strip
      next if s.empty? || s == "MATCH,fake-ip"
      next if has_oc_cn && (s == "rule-set:China" || s == "RULE-SET,China,real-ip")
      if s.end_with?(",real-ip") || s.end_with?(",fake-ip")
        append_rule.call(s)
      elsif s.start_with?("rule-set:")
        s.sub(/^rule-set:/, "").split(",").each do |rs|
          rs = rs.strip
          append_rule.call("RULE-SET,#{rs},real-ip") unless rs.empty?
        end
      elsif s.start_with?("geosite:")
        s.sub(/^geosite:/, "").split(",").each do |gs|
          gs = gs.strip
          append_rule.call("GEOSITE,#{gs},real-ip") unless gs.empty?
        end
      elsif s.include?("*")
        wc = s.start_with?("+.") ? s.sub(/^\+\./, "*.") : (s.start_with?(".") ? "*#{s}" : s)
        append_rule.call("DOMAIN-WILDCARD,#{wc},real-ip")
      elsif s.start_with?("+.")
        append_rule.call("DOMAIN-SUFFIX,#{s.sub(/^\+\./, "")},real-ip")
      elsif s.start_with?(".")
        append_rule.call("DOMAIN-SUFFIX,#{s.sub(/^\./, "")},real-ip")
      else
        append_rule.call("DOMAIN,#{s},real-ip")
      end
    end
    out << "MATCH,fake-ip"
    dns["fake-ip-filter-mode"] = "rule"
    dns["fake-ip-filter"] = out
  end

  # 4) 规则置顶：Tailscale 直连 + Google Play / 误收境外与测漏域名走代理
  rules = data["rules"]
  if rules.is_a?(Array)
    group_names = Array(data["proxy-groups"]).map { |g| g.is_a?(Hash) ? g["name"] : nil }.compact
    target = group_names.include?("谷歌服务") ? "谷歌服务" : "默认代理"
    proxy_target = group_names.include?("默认代理") ? "默认代理" : target
    force_proxy_rules.reverse_each do |t, d|
      prefix = "#{t},#{d},"
      rules.unshift("#{prefix}#{proxy_target}") unless rules.any? { |x| x.to_s.start_with?(prefix) }
    end
    gp_rules.reverse_each do |t, d|
      prefix = "#{t},#{d},"
      rules.unshift("#{prefix}#{target}") unless rules.any? { |x| x.to_s.start_with?(prefix) }
    end
    %w[DOMAIN-SUFFIX,tailscale.com DOMAIN-SUFFIX,tailscale.io DOMAIN-SUFFIX,tailscale.net].reverse_each do |r|
      rules.unshift("#{r},DIRECT") unless rules.any? { |x| x.to_s.start_with?(r) }
    end
  end

  # 5) 规则集去重：有 oc-cn-domain 时，将 nameserver-policy 中的 geosite:cn 替换为 rule-set:oc-cn-domain
  if dns.is_a?(Hash) && dns["nameserver-policy"].is_a?(Hash) && data["rule-providers"].is_a?(Hash) && data["rule-providers"].key?("oc-cn-domain")
    new_policy = {}
    dns["nameserver-policy"].each do |k, v|
      ks = k.to_s
      if ks.start_with?("geosite:")
        items = ks.sub(/^geosite:/, "").split(",").map(&:strip).reject(&:empty?)
        if items.include?("cn")
          rest = items.reject { |p| p == "cn" }
          new_policy["rule-set:oc-cn-domain"] = v
          new_policy["geosite:#{rest.join(",")}"] = v unless rest.empty?
        else
          new_policy[k] = v
        end
      else
        new_policy[k] = v
      end
    end
    dns["nameserver-policy"] = new_policy
  end

  # 6) 补接已定义但未引用的 Facebook / FacebookIP 规则集
  if rules.is_a?(Array) && data["rule-providers"].is_a?(Hash)
    gnames = Array(data["proxy-groups"]).map { |g| g.is_a?(Hash) ? g["name"] : nil }.compact
    fb_target = gnames.include?("社交平台") ? "社交平台" : (gnames.include?("默认代理") ? "默认代理" : "DIRECT")
    if data["rule-providers"].key?("Facebook") && !rules.any? { |x| x.to_s.start_with?("RULE-SET,Facebook,") }
      idx = rules.index { |x| x.to_s.start_with?("RULE-SET,SocialMedia,") } || rules.index { |x| x.to_s.start_with?("RULE-SET,Proxy,") }
      idx ? rules.insert(idx, "RULE-SET,Facebook,#{fb_target}") : rules.push("RULE-SET,Facebook,#{fb_target}")
    end
    if data["rule-providers"].key?("FacebookIP") && !rules.any? { |x| x.to_s.start_with?("RULE-SET,FacebookIP,") }
      idx = rules.index { |x| x.to_s.start_with?("RULE-SET,SocialMediaIP,") } || rules.index { |x| x.to_s.start_with?("RULE-SET,ProxyIP,") }
      idx ? rules.insert(idx, "RULE-SET,FacebookIP,#{fb_target},no-resolve") : rules.push("RULE-SET,FacebookIP,#{fb_target},no-resolve")
    end
  end

  # 7) 策略组正则修正（移除占位符、补齐倍率过滤、修复「马其它」与「新」误排新西兰）
  fix_filter = lambda do |val|
    next val unless val.is_a?(String)
    s = val.dup
    s.gsub!("排除1|排除2|5x", "排除1|排除2|(?:[2-9]|[1-9]\\d)(?:\\.\\d+)?[x×倍]")
    s.gsub!("马其它", "马耳他")
    s.gsub!("|台|新|日|", "|台|新加坡|日|")
    s
  end
  if data["groups"].nil? && data["proxy-groups"].is_a?(Array)
    data["proxy-groups"].each do |g|
      next unless g.is_a?(Hash) && g["filter"].is_a?(String)
      g["filter"] = fix_filter.call(g["filter"])
    end
  end
  %w[FilterHK FilterSG FilterJP FilterKR FilterUS FilterTW FilterEU FilterOT FilterAL].each do |k|
    data[k] = fix_filter.call(data[k]) if data[k].is_a?(String)
  end

  # 8) 关闭 Mihomo 内置 NTP（由 OpenWrt sysntpd 统一校时，避免双写系统时钟）
  data["ntp"]["enable"] = false if data["ntp"].is_a?(Hash)

  # 9) rule-providers：github.com 规则源走代理更新（oc-cn-domain 走 jsDelivr 保持直连确保冷启动可用）
  if data["rule-providers"].is_a?(Hash)
    gnames = Array(data["proxy-groups"]).map { |g| g.is_a?(Hash) ? g["name"] : nil }.compact
    rp_proxy = gnames.include?("默认代理") ? "默认代理" : nil
    if rp_proxy
      data["rule-providers"].each do |name, p|
        next unless p.is_a?(Hash) && p["type"] == "http" && p["proxy"].nil?
        u = p["url"].to_s
        p["proxy"] = rp_proxy if u.start_with?("https://github.com/")
      end
    end
  end

  # 10) sniffer.skip-domain 补齐 Tailscale 域名，减少无谓嗅探
  if data["sniffer"].is_a?(Hash)
    skips = (data["sniffer"]["skip-domain"] ||= [])
    if skips.is_a?(Array)
      %w[+.tailscale.com +.tailscale.io +.tailscale.net].each do |d|
        skips << d unless skips.include?(d)
      end
    end
  end

  YAML.dump(data, path)
' "$CONFIG_FILE" 2>/dev/null || true

exit 0
