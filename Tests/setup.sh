#!/bin/zsh -f
# Real signed builds and the same copy/move routines, under private temp paths.
# No sudo, HAL installation, application launch, or audio/keyboard interaction.
set -euo pipefail
cd "${0:A:h:h}"
source Scripts/setup.zsh
admin=()
sandbox=$(mktemp -d /private/tmp/Mini2Bar-test.XXXXXXXX)
trap 'if [[ "$sandbox" == /private/tmp/Mini2Bar-test.???????? ]]; then /bin/rm -rf -- "$sandbox"; fi' EXIT
app="$sandbox/Applications/Mini2Bar.app"
driver="$sandbox/HAL/Mini2Lab.driver"
archive_parent="$sandbox/Application Support"
mkdir -p "${app:h}" "${driver:h}" "$archive_parent"
src="$sandbox/build with spaces"
./build.sh "$src"

pass() { note "PASS $1"; }
fail() { problem "FAIL $1"; exit 1; }
# Inject failures only in the isolated copies. Forbid system targets even if
# entry point paths are changed accidentally.
fail_operation=''
as_admin() {
    [[ $# -ge 2 && "${argv[-1]}" == "$sandbox/"* ]] || fail "out-of-sandbox target"
    if [[ "$1" == /bin/mv ]]; then
        [[ "$3" == "$sandbox/"* ]] || fail "out-of-sandbox move"
    fi
    case "$fail_operation:$1" in
        copy:/bin/cp) [[ "$4" != "$driver/Contents" ]] || return 1 ;;
        move:/bin/mv) [[ "$3" != "$driver" ]] || return 1 ;;
    esac
    "$@"
}
[[ ! -e "$app" && ! -e "$driver" ]] || fail "initial state"
install_pair "$src"
check_removal
pass "install two signed bundles, including paths with spaces"
if install_pair "$src" 2>/dev/null; then fail "overwrite"; fi
pass "second installation refused"
fail_operation=move
if remove_pair; then fail "expected simulated removal error"; fi
rollback
moved=()
[[ -d "$app" && -d "$driver" ]] || fail "restore missing objects"
check_removal
pass "second move failure restores first bundle"
fail_operation=''
remove_pair
[[ ! -e "$app" && ! -e "$driver" ]] || fail "uninstall"
verify_bundle "$archive/Mini2Bar.app.disabled" "$app_id" Mini2Bar
verify_bundle "$archive/Mini2Lab.driver.disabled" "$driver_id" DictationInput
pass "uninstall keeps both signed backups"
remove_pair
pass "uninstall from empty destination is safe"
fail_operation=copy
if install_pair "$src"; then fail "expected simulated driver error"; fi
rollback
created=()
[[ ! -e "$app" && ! -e "$driver" ]] || fail "partial installation remained"
pass "second copy failure clears only newly reserved paths"
fail_operation=''
ln -s "$sandbox/missing" "$driver"
if install_pair "$src" 2>/dev/null || remove_pair 2>/dev/null; then fail "symlink"; fi
[[ -L "$driver" && ! -e "$app" ]] || fail "changed symlink"
unlink "$driver"
pass "dangling destination symlink refused"
install_pair "$src"
ln -s "$sandbox/missing" "$driver/Contents/invalid"
if remove_pair 2>/dev/null; then fail "nested symlink"; fi
[[ -d "$app" ]] || fail "unexpected partial removal"
unlink "$driver/Contents/invalid"
pass "nested symlink prevents removal"
plutil -replace CFBundleIdentifier -string example.unrelated "$driver/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$driver"
if remove_pair 2>/dev/null; then fail "unrelated driver"; fi
[[ -d "$app" && -d "$driver" ]] || fail "partially removed a mismatched pair"
pass "foreign signed driver protects both paths"
if ./install.sh --bad-option >/dev/null 2>&1 || ./uninstall.sh --bad-option >/dev/null 2>&1; then
    fail "accepts unknown option"
fi
pass "unknown options rejected"
