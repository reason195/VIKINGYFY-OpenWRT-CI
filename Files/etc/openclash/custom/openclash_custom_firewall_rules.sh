#!/bin/sh
. /usr/share/openclash/log.sh
. /lib/functions.sh

# This script is called by /etc/init.d/openclash
# Add your custom firewall rules here, they will be added after the end of the OpenClash iptables rules

LOG_TIP "Start Add Custom Firewall Rules..."

# Bypass Tailscale WireGuard (UDP sport 41641) and STUN (UDP dport 3478) from OpenClash TProxy
# so tailscaled and upnpd STUN talk directly over home WAN / public IPv6 instead of routing through proxy nodes.
for _chain in openclash_mangle_output openclash_mangle_output_v6; do
    if nft list chain inet fw4 "$_chain" >/dev/null 2>&1; then
        if ! nft list chain inet fw4 "$_chain" 2>/dev/null | grep -q "tailscale_udp_bypass"; then
            nft insert rule inet fw4 "$_chain" udp dport 3478 return comment "tailscale_udp_bypass" 2>/dev/null
            nft insert rule inet fw4 "$_chain" udp sport 41641 return comment "tailscale_udp_bypass" 2>/dev/null
        fi
    fi
done
unset _chain

exit 0
