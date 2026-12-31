#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}"
source Scripts/setup.zsh
mode=${1:---dry-run}
if (( $# > 1 )) || [[ "$mode" != --dry-run && "$mode" != --apply ]]; then
    problem "用法  ./uninstall.sh [--dry-run | --apply]"; exit 64
fi
(( EUID != 0 )) || { problem "用普通用户执行。不要 sudo 整个脚本。"; exit 1; }
if ! exists "$app" && ! exists "$driver"; then
    note "未安装，无需移除。"; exit 0
fi
check_destinations
check_removal || exit 3
if exists "$app"; then note "将移走 $app"; fi
if exists "$driver"; then note "将移走 $driver，影响本机所有用户。"; fi
note "请先正常退出 Mini2Bar，检查播放与提示音恢复情况，将微信输入法切回原麦克风，移除登录项。"
if [[ "$mode" == --dry-run ]]; then
    note "仅预览。确认后执行 ./uninstall.sh --apply。"
    exit 0
fi
check_stopped
trap 'rollback || true' EXIT
trap 'exit 130' INT TERM HUP
/usr/bin/sudo -v
check_stopped
remove_pair
note "已移出应用和插件目录，未删除备份或重启音频服务。"
note "请核对登录项与系统权限。如虚拟输入仍显示，保存工作后重启 Mac。"
