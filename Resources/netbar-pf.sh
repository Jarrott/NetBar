#!/bin/sh
# NetBar 断网助手（以 root 运行，只执行固定的 pf 防火墙操作）
# 安装位置：/Library/PrivilegedHelperTools/local.netbar.pf（root:wheel 755）
# 用法：local.netbar.pf block | unblock | status
#
# block   在 pf 的 com.apple 子锚点里加载「拦截所有出站」规则，只放行本机回环和局域网
# unblock 清空该锚点并释放启用 pf 时拿到的引用 token
# status  输出 blocked 或 open
set -u
PATH=/usr/bin:/bin:/usr/sbin:/sbin
ANCHOR="com.apple/250.NetBarKillSwitch"
TOKEN_FILE=/var/run/local.netbar.pf.token

is_blocked() {
    pfctl -s info 2>/dev/null | grep -q "Status: Enabled" || return 1
    pfctl -a "$ANCHOR" -s rules 2>/dev/null | grep -q "^block"
}

case "${1:-}" in
block)
    # 系统默认的 /etc/pf.conf 会引用 com.apple/* 锚点；如果主规则集没加载就先加载
    if ! pfctl -s rules 2>/dev/null | grep -q 'anchor "com.apple/\*"'; then
        pfctl -q -f /etc/pf.conf 2>/dev/null
    fi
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
*)
    echo "usage: $0 block|unblock|status" >&2
    exit 2
    ;;
esac
