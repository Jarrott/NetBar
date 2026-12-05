#!/bin/sh
# NetBar 断网助手（以 root 运行，只执行固定的 pf 防火墙操作）
# 安装位置：/Library/PrivilegedHelperTools/local.netbar.pf（root:wheel 755）
# 用法：local.netbar.pf block | unblock | status | webrtc-allow | webrtc-bind | webrtc-block | webrtc-status
#
# block   在 pf 的 com.apple 子锚点里加载「拦截所有出站」规则，只放行本机回环和局域网
# unblock 清空该锚点并释放启用 pf 时拿到的引用 token
# status  输出 blocked 或 open
#
# WebRTC 靠 STUN / TURN 请求拿到公网 IP，这些请求走 UDP，经常绕过系统代理直接从物理网卡发出，
# 网页因此能看到真实 IP。下面的规则放在单独的锚点里，和断网互不影响：
# webrtc-bind   只拦截从物理网卡（Wi-Fi、有线、蜂窝）直接发出的 STUN / TURN 请求；
#               走 TUN / VPN 隧道的不受影响，所以 WebRTC 看到的只会是出口 IP
# webrtc-block  拦截所有网卡上的 STUN / TURN 请求，网页拿不到任何公网 IP
# webrtc-allow  清空规则
# webrtc-status 输出 allow、bind 或 block
set -u
PATH=/usr/bin:/bin:/usr/sbin:/sbin
ANCHOR="com.apple/250.NetBarKillSwitch"
TOKEN_FILE=/var/run/local.netbar.pf.token
RTC_ANCHOR="com.apple/251.NetBarWebRTC"
RTC_TOKEN_FILE=/var/run/local.netbar.webrtc.token
# STUN / TURN 标准端口（3478、5349 及其备用端口）和 Google 的 STUN 端口
RTC_PORTS="{ 3478 3479 5349 5350 19302:19309 }"
# 发往局域网的不拦截
RTC_TABLE="table <netbar_private> const { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255, fe80::/10, fc00::/7, ff00::/8 }"

# 物理网卡：当前存在的 en / bridge / pdp_ip / ap 网卡，外加 en0-en9（之后才插上的网线、扩展坞）；
# 传 present 时只列当前存在的
physical_ifaces() {
    { ifconfig -l | tr ' ' '\n'; [ "${1:-}" = present ] || seq 0 9 | sed 's/^/en/'; } \
        | grep -E '^(en|bridge|pdp_ip|ap)[0-9]+$' | sort -u | tr '\n' ' '
}

ensure_main_ruleset() {
    # 系统默认的 /etc/pf.conf 会引用 com.apple/* 锚点；如果主规则集没加载就先加载
    if ! pfctl -s rules 2>/dev/null | grep -q 'anchor "com.apple/\*"'; then
        pfctl -q -f /etc/pf.conf 2>/dev/null
    fi
}

webrtc_status() {
    pfctl -s info 2>/dev/null | grep -q "Status: Enabled" || { echo allow; return; }
    rules=$(pfctl -a "$RTC_ANCHOR" -s rules 2>/dev/null)
    if echo "$rules" | grep -q "^block.* on "; then echo bind
    elif echo "$rules" | grep -q "^block"; then echo block
    else echo allow; fi
}

webrtc_load() {
    ensure_main_ruleset
    printf '%s\n%s\n' "$RTC_TABLE" "$1" | pfctl -q -a "$RTC_ANCHOR" -f - 2>/dev/null || return 1
    if [ ! -s "$RTC_TOKEN_FILE" ]; then
        pfctl -E 2>&1 | sed -n 's/^Token : //p' > "$RTC_TOKEN_FILE"
    fi
}

is_blocked() {
    pfctl -s info 2>/dev/null | grep -q "Status: Enabled" || return 1
    pfctl -a "$ANCHOR" -s rules 2>/dev/null | grep -q "^block"
}

case "${1:-}" in
block)
    ensure_main_ruleset
    pfctl -q -a "$ANCHOR" -f - <<'RULES' || exit 1
pass out quick on lo0 all
pass out quick inet proto udp from any port 68 to any port 67
pass out quick inet to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 }
pass out quick inet6 to { fe80::/10, fc00::/7, ff00::/8 }
block drop out quick all
RULES
    if [ ! -s "$TOKEN_FILE" ]; then
        pfctl -E 2>&1 | sed -n 's/^Token : //p' > "$TOKEN_FILE"
    fi
    # 断开已经建立的连接
    pfctl -q -F states 2>/dev/null
    is_blocked && echo blocked || { echo "failed"; exit 1; }
    ;;
unblock)
    pfctl -q -a "$ANCHOR" -F rules 2>/dev/null
    if [ -s "$TOKEN_FILE" ]; then
        pfctl -X "$(cat "$TOKEN_FILE")" >/dev/null 2>&1
    fi
    rm -f "$TOKEN_FILE"
    echo open
    ;;
status)
    is_blocked && echo blocked || echo open
    ;;
webrtc-bind)
    RULE="proto { udp tcp } to ! <netbar_private> port $RTC_PORTS"
    webrtc_load "block drop out quick on { $(physical_ifaces)} $RULE" \
        || webrtc_load "block drop out quick on { $(physical_ifaces present)} $RULE" \
        || { echo failed; exit 1; }
    webrtc_status
    ;;
webrtc-block)
    webrtc_load "block drop out quick proto { udp tcp } to ! <netbar_private> port $RTC_PORTS" || { echo failed; exit 1; }
    webrtc_status
    ;;
webrtc-allow)
    pfctl -q -a "$RTC_ANCHOR" -F rules 2>/dev/null
    pfctl -q -a "$RTC_ANCHOR" -F Tables 2>/dev/null
    if [ -s "$RTC_TOKEN_FILE" ]; then
        pfctl -X "$(cat "$RTC_TOKEN_FILE")" >/dev/null 2>&1
    fi
    rm -f "$RTC_TOKEN_FILE"
    echo allow
    ;;
webrtc-status)
    webrtc_status
    ;;
*)
    echo "usage: $0 block|unblock|status|webrtc-allow|webrtc-bind|webrtc-block|webrtc-status" >&2
    exit 2
    ;;
esac
