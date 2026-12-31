#!/bin/zsh -f
set -euo pipefail
umask 022
cd "${0:A:h}"
source Scripts/setup.zsh
mode=${1:---dry-run}
if (( $# > 1 )) || [[ "$mode" != --dry-run && "$mode" != --apply ]]; then
    problem "用法  ./install.sh [--dry-run | --apply]"; exit 64
fi
(( EUID != 0 )) || { problem "用普通用户执行。不要 sudo 整个脚本。"; exit 1; }
require_host
note "目标为 $app 和 $driver，驱动对本机所有用户可见。"
if [[ "$mode" == --apply ]]; then
    check_destinations
    empty_destinations
    check_stopped
else
    note "演练模式，只在临时目录运行测试、编译并校验签名。"
fi
stage=$(mktemp -d /private/tmp/Mini2Bar-build.XXXXXXXX)
cleanup() {
    local rc=$?
    if (( rc != 0 )); then rollback || true; fi
    if [[ "$stage" == /private/tmp/Mini2Bar-build.???????? ]]; then
        /bin/rm -rf -- "$stage"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
./Tests/test.sh "$stage"
./build.sh "$stage"
verify_bundle "$stage/Mini2Bar.app" "$app_id" Mini2Bar
verify_bundle "$stage/Mini2Lab.driver" "$driver_id" DictationInput
if [[ "$mode" == --dry-run ]]; then
    note "测试、构建和签名检查通过，未安装。"
    if ! check_destinations || ! empty_destinations; then
        problem "当前目标路径不可用于新装。"; exit 3
    fi
    note "确认要安装时执行 ./install.sh --apply"
    exit 0
fi
note "即将安装应用与系统音频插件。仅在本机终端验证管理员身份。"
check_stopped
/usr/bin/sudo -v
check_stopped
install_pair "$stage"
note "已复制并验证两个组件。未启动程序，未修改声音、登录项或权限。"
note "请按 docs/setup.md 启动已安装的应用并完成授权，再执行 ./doctor.sh。"
note "若看不到虚拟输入，请先保存工作并在方便时重启 Mac。"
