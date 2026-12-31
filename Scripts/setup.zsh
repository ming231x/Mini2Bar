# Shared by the three entry points. Only Tests/setup.sh substitutes test paths.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
app=/Applications/Mini2Bar.app
driver=/Library/Audio/Plug-Ins/HAL/Mini2Lab.driver
archive_parent="/Library/Application Support"
app_id=io.github.ming231x.Mini2Bar
driver_id=io.github.ming231x.mini2lab.input
typeset -a admin
admin=(/usr/bin/sudo)

note() { print -r -- "$*"; }
problem() { print -ru2 -- "$*"; }
exists() { [[ -e "$1" || -L "$1" ]]; }

require_host() {
    if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
        problem "需要 Apple Silicon Mac 和原生 arm64 终端。"
        return 1
    fi
    local os="$(sw_vers -productVersion)"
    autoload -Uz is-at-least
    if ! is-at-least 27.0 "$os"; then
        problem "当前系统 $os，应用的部署目标为 macOS 27.0。"
        return 1
    fi
    if ! xcode-select -p >/dev/null 2>&1; then
        problem "没有可用的开发工具，请先检查 Xcode。"
        return 1
    fi
    local sdk tool swiftver
    sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) || {
        problem "无法定位 macOS SDK，请检查当前 Xcode。"; return 1
    }
    for tool in clang swiftc iconutil codesign; do
        xcrun --find "$tool" >/dev/null 2>&1 || {
            problem "找不到 $tool，请检查开发工具。"; return 1
        }
    done
    swiftver=$(xcrun swiftc --version 2>&1 | grep -m 1 "Swift version") || return 1
    note "macOS $os · arm64 · SDK $sdk · $swiftver"
    if ! is-at-least 27.3 "$sdk"; then
        problem "此源码使用 macOS 27.3 SDK 中的控制权限接口，请使用匹配或更新的 SDK。"
        return 1
    fi
}

# This is an identity and integrity check, not a notarization or trust guarantee.
verify_bundle() {
    local bundle="$1" wanted="$2" binary="$3" actual exe links
    [[ -d "$bundle" && ! -L "$bundle" ]] || return 1
    links=$(find "$bundle" -type l -print) || return 1
    [[ -z "$links" ]] || return 1
    actual=$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist" 2>/dev/null) || return 1
    exe=$(plutil -extract CFBundleExecutable raw "$bundle/Contents/Info.plist" 2>/dev/null) || return 1
    [[ "$actual" == "$wanted" && "$exe" == "$binary" && -x "$bundle/Contents/MacOS/$binary" ]] || return 1
    codesign --verify --strict "$bundle" >/dev/null 2>&1
}

check_destinations() {
    local dest
    for dest in "$app" "$driver"; do
        [[ -d "${dest:h}" && ! -L "${dest:h}" && "${dest:h:A}" == "${dest:h}" ]] || {
            problem "安装目录缺失或不是直接路径，停止操作。"; return 1
        }
    done
    [[ -d "$archive_parent" && "${archive_parent:A}" == "$archive_parent" ]] || return 1
}

check_stopped() {
    local result=0
    pgrep -x Mini2Bar >/dev/null || result=$?
    if (( result != 1 )); then
        problem "请先通过菜单正常退出所有 Mini2Bar，确认声音输出与提示音已恢复。"
        return 1
    fi
}

empty_destinations() {
    if exists "$app" || exists "$driver"; then
        problem "已经有同名应用或驱动。不会覆盖，请先核对版本与来源。"
        return 1
    fi
}

check_removal() {
    local ok=0
    if exists "$app" && ! verify_bundle "$app" "$app_id" Mini2Bar; then
        problem "应用来源、签名或结构不匹配，拒绝移走。"; ok=1
    fi
    if exists "$driver" && ! verify_bundle "$driver" "$driver_id" DictationInput; then
        problem "驱动来源、签名或结构不匹配，拒绝移走。"; ok=1
    fi
    return "$ok"
}

# Run only fixed system commands via sudo. Never run the repository as root.
as_admin() { "${admin[@]}" "$@"; }
create_archive() {
    archive=$(as_admin /usr/bin/mktemp -d "$archive_parent/Mini2Bar-disabled.XXXXXXXX") || return 1
    note "保留备份于 $archive"
}

typeset -a created moved
created=()
moved=()
archive=''
rollback() {
    local d
    if (( ${#created} )); then
        problem "安装未完成，正在移走本次新建的组件。"
        create_archive || { problem "无法创建备份目录，请手动核对 $app 和 $driver"; return 1; }
        for d in "${created[@]}"; do
            as_admin /bin/mv -n "$d" "$archive/${d:t}.disabled" || problem "请手动检查 $d"
        done
    fi
    for d in "${moved[@]}"; do
        if exists "$d" || ! as_admin /bin/mv -n "$archive/${d:t}.disabled" "$d"; then
            problem "未恢复 $d，备份仍在 $archive"
        fi
    done
}

copy_one() {
    local src="$1" dest="$2" id="$3" binary="$4"
    # mkdir reserves an empty path and fails on an existing file or symlink.
    as_admin /bin/mkdir -m 755 "$dest" || return 1
    created+=("$dest")
    as_admin /bin/cp -R "$src/Contents" "$dest/Contents" || return 1
    verify_bundle "$dest" "$id" "$binary" || return 1
}

install_pair() {
    local src="$1"
    check_destinations && empty_destinations || return 1
    verify_bundle "$src/Mini2Bar.app" "$app_id" Mini2Bar || return 1
    verify_bundle "$src/Mini2Lab.driver" "$driver_id" DictationInput || return 1
    copy_one "$src/Mini2Bar.app" "$app" "$app_id" Mini2Bar || return 1
    copy_one "$src/Mini2Lab.driver" "$driver" "$driver_id" DictationInput || return 1
    created=()
}

remove_pair() {
    local d
    check_destinations && check_removal || return 1
    if ! exists "$app" && ! exists "$driver"; then return 0; fi
    create_archive || return 1
    for d in "$app" "$driver"; do
        if exists "$d"; then
            as_admin /bin/mv -n "$d" "$archive/${d:t}.disabled" || return 1
            moved+=("$d")
        fi
    done
    moved=()
}
