#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h}"
source Scripts/setup.zsh
(( $# == 0 && EUID != 0 )) || { problem "请用普通用户执行 ./doctor.sh，无需参数。"; exit 64; }
result=0
require_host || result=1
if [[ -d "/Library/Input Methods/WeType.app" ]]; then
    note "已找到微信输入法。请在语音输入里核对 Mini2 Lab Input 与 Fn + 空格。"
else
    problem "标准路径未找到微信输入法，请确认安装位置。"
    (( result != 0 )) || result=2
fi
if [[ ! -d /Applications/WeChat.app ]]; then
    note "微信聊天兼容模式要求 /Applications/WeChat.app，其他输入框可独立使用。"
fi
if (( result != 1 )); then
    if ! /usr/bin/python3 -I Tests/routes.py --doctor; then
        problem "声音设置仍需检查。"
        result=2
    fi
fi
check_destinations || exit 3
if ! check_removal; then
    problem "发现非匹配版本或损坏的组件，不执行它，也不自动覆盖或移除。"; exit 3
fi
if ! exists "$app" || ! exists "$driver"; then
    problem "未同时找到公开版应用与驱动，请检查安装步骤。"
    (( result != 0 )) || result=2
else
    note "已找到公开版应用与驱动，签名完整。以下检查不会请求新授权。"
    report=$("$app/Contents/MacOS/Mini2Bar" --check --diagnostics) || {
        (( result != 0 )) || result=2
    }
    note "$report"
    if [[ "$report" != *'"bt":3'* || "$report" != *'"ax":true'* || "$report" != *'"post":true'* ]]; then
        problem "需在已安装的应用中核对蓝牙、辅助功能和发键权限。"
        (( result != 0 )) || result=2
    fi
    if [[ "$report" != *'"driver":true'* ]]; then
        problem "虚拟输入未加载或标识不符。请核对配套驱动。"
        (( result != 0 )) || result=2
    fi
fi
if (( result == 0 )); then
    note "预检通过。请另外验证菜单栏「就绪」和微信两按出字，勿发送。"
fi
exit "$result"
