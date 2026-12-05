#!/bin/sh
# 安装 / 卸载 NetBar 断网组件（由 NetBar 通过系统管理员授权调用，以 root 运行）
# 用法：install-helper.sh install <用户名> | uninstall
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
HELPER=/Library/PrivilegedHelperTools/local.netbar.pf
# 注意：sudo 会忽略 sudoers.d 里文件名带「.」的文件，所以这里不能叫 local.netbar
SUDOERS=/etc/sudoers.d/netbar
LEGACY_SUDOERS=/etc/sudoers.d/local.netbar
HERE=$(cd "$(dirname "$0")" && pwd)

case "${1:-}" in
install)
    USER_NAME="${2:-}"
    # 只接受普通用户名字符，避免写进 sudoers 时出问题
    case "$USER_NAME" in
        ""|*[!A-Za-z0-9._-]*) echo "invalid user name" >&2; exit 1 ;;
    esac
    mkdir -p /Library/PrivilegedHelperTools
    install -o root -g wheel -m 755 "$HERE/netbar-pf.sh" "$HELPER"
    TMP=$(mktemp)
    cat > "$TMP" <<EOF
# NetBar 网络组件：允许 $USER_NAME 免密码执行固定的几个 pf 操作（断网、WebRTC 拦截）
$USER_NAME ALL=(root) NOPASSWD: $HELPER block, $HELPER unblock, $HELPER status, \\
    $HELPER webrtc-allow, $HELPER webrtc-bind, $HELPER webrtc-block, $HELPER webrtc-status
EOF
    if visudo -cf "$TMP" >/dev/null; then
        install -o root -g wheel -m 440 "$TMP" "$SUDOERS"
        rm -f "$TMP" "$LEGACY_SUDOERS"
    else
        rm -f "$TMP" "$HELPER"
        echo "sudoers check failed" >&2
        exit 1
    fi
    echo installed
    ;;
uninstall)
    [ -x "$HELPER" ] && "$HELPER" unblock >/dev/null 2>&1 || true
    [ -x "$HELPER" ] && "$HELPER" webrtc-allow >/dev/null 2>&1 || true
    rm -f "$HELPER" "$SUDOERS" "$LEGACY_SUDOERS"
    echo uninstalled
    ;;
*)
    echo "usage: $0 install <user> | uninstall" >&2
    exit 2
    ;;
esac
