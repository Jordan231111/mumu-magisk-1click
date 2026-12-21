# Sourced after the real guest functions by GuestRecovery.Tests.ps1.
# Android commands use files so writes in subshells persist across attempts.
base="$1"
scenario() {
    work="$base/privacy-$1"
    RECOVERY="$work/recovery"
    HOSTS="$work/hosts"
    mkdir -p "$RECOVERY"
    printf '127.0.0.1 localhost\n::1 ip6-localhost\n' > "$HOSTS"
    cp "$HOSTS" "$work/original"
    echo 'package:/system/priv-app/app.lawnchair_overseas/app.lawnchair_overseas.apk' > "$work/launcher"
    echo 'GET_USAGE_STATS: default' > "$work/usage"
    : > "$work/writes"
}
ensure_system_writable() { :; }
flock() { test ! -f "$work/locked"; }
sync() { :; }
restriction_stamp() { cat "$work/stamp"; }
sleep() {
    if ! test -e "$work/stalled"; then echo saved > "$work/stamp"; fi
}
stat() {
    if test "$2" = '%u:%g:%a:%h'; then echo 0:0:644:1
    elif test "$2" = '%u:%h'; then echo "$(id -u):1"
    else command stat "$@"; fi
}
settings() {
    test "$*" = '--user 0 get secure always_on_vpn_app' || exit 91
    cat "$work/always_on"
}
dumpsys() {
    case "$3 $4" in
        'package com.mumu.store') state="$(cat "$work/state")" ;;
        'package com.mumu.acc') state="$(cat "$work/acc-state")" ;;
        'activity services') cat "$work/services"; return ;;
        *) exit 99 ;;
    esac
    printf '    User 0: ceDataInode=111 installed=true hidden=false enabled=%s instant=false\n' "$state"
    echo '    User 10: ceDataInode=222 installed=true hidden=false enabled=0 instant=false'
}

pm() {
    case "$*" in
        'path --user 0 com.mumu.store')
            test -e "$work/store" || return 1
            cat "$work/store"
            if test -e "$work/fail-store"; then return 2; fi ;;
        'path --user 0 app.lawnchair') cat "$work/launcher" ;;
        'path --user 0 com.mumu.acc') test -e "$work/acc" && cat "$work/acc" ;;
        'disable-user --user 0 com.mumu.acc')
            echo "$*" >> "$work/writes"
            echo 3 > "$work/acc-state" ;;
        'disable-user --user 0 com.mumu.store')
            echo "$*" >> "$work/writes"
            echo 3 > "$work/state" ;;
        *) exit 95 ;;
    esac
}
cmd() {
    case "$*" in
        'appops get --user 0 com.mumu.acc ACTIVATE_'*) cat "$work/permission" ;;
        'appops get --uid --user 0 com.mumu.acc ACTIVATE_'*) cat "$work/uid-permission" ;;
        'appops get --user 0 app.lawnchair GET_USAGE_STATS') cat "$work/usage" ;;
        'appops set --user 0 app.lawnchair GET_USAGE_STATS ignore')
            echo "$*" >> "$work/writes"
            echo 'GET_USAGE_STATS: ignore' > "$work/usage.pending" ;;
        'appops write-settings')
            echo "$*" >> "$work/writes"
            mv "$work/usage.pending" "$work/usage" ;;
        *) exit 96 ;;
    esac
}
check_privacy() {
    (apply_privacy) > "$work/result"
    grep -Fxq "PRIVACY_OK $1" "$work/result"
}

scenario clean
check_privacy 'hosts=filtered store=unchanged accelerator=unchanged usage=restricted'
cmp -s "$RECOVERY/hosts.before" "$work/original"
# Check the complete effective set. A broad ad network or a shared publisher
# endpoint here can break rewarded ads in unrelated games.
cat > "$work/expected" <<'DOMAINS'
api.mumuglobal.com
api.mumu.nie.netease.com
store-api.mumu.163.com
store-api.mumuglobal.com
report-api.mumuplayer.com
report.mumu.nie.netease.com
DOMAINS
awk '$1 == "0.0.0.0" && NF == 2 {print $2; next}
     $1 == "127.0.0.1" || $1 == "::1" || /^#/ || NF == 0 {next}
     {exit 1}' "$HOSTS" > "$work/domains"
sort "$work/domains" > "$work/sorted"
sort "$work/expected" | cmp -s - "$work/sorted"
grep -Fxq '127.0.0.1 localhost' "$HOSTS"
cp "$HOSTS" "$work/filtered"
: > "$work/writes"
check_privacy 'hosts=filtered store=unchanged accelerator=unchanged usage=restricted'
cmp -s "$work/filtered" "$HOSTS"
test ! -s "$work/writes"

echo '# local edit' >> "$HOSTS"
cp "$HOSTS" "$work/edited"
check_privacy 'hosts=custom store=unchanged accelerator=unchanged usage=restricted'
cmp -s "$work/edited" "$HOSTS"

scenario custom
echo '192.0.2.1 my.test' >> "$HOSTS"
cp "$HOSTS" "$work/edited"
echo 'package:/data/app/something/base.apk' > "$work/store"
echo 'package:/data/app/lawnchair/base.apk' > "$work/launcher"
check_privacy 'hosts=custom store=unchanged accelerator=unchanged usage=unchanged'
cmp -s "$HOSTS" "$work/edited"
test ! -e "$RECOVERY/hosts.before"
test ! -s "$work/writes"

scenario store
echo initial > "$work/stamp"
echo 'package:/system/priv-app/com.mumu.store_overseas/com.mumu.store_overseas.apk' > "$work/store"
echo 0 > "$work/state"
check_privacy 'hosts=filtered store=disabled accelerator=unchanged usage=restricted'
test "$(cat "$work/stamp")" = saved
grep -Fxq 'disable-user --user 0 com.mumu.store' "$work/writes"
: > "$work/writes"
check_privacy 'hosts=filtered store=disabled accelerator=unchanged usage=restricted'
test ! -s "$work/writes"

scenario delayed
echo 'package:/system/priv-app/com.mumu.store/com.mumu.store.apk' > "$work/store"
echo 0 > "$work/state"
echo initial > "$work/stamp"
touch "$work/stalled"
if (apply_privacy) > "$work/output" 2>&1; then exit 101; fi
grep -q 'did not confirm the package save' "$work/output"

for variant in fresh user-enabled granted uid-granted vpn active unknown; do
    scenario "accelerator-$variant"
    echo 'package:/system/priv-app/com.mumu.acc_overseas/com.mumu.acc_overseas.apk' > "$work/acc"
    echo initial > "$work/stamp"
    echo 0 > "$work/acc-state"
    echo null > "$work/always_on"
    printf 'No operations.\nDefault mode: ignore\n' > "$work/permission"
    cp "$work/permission" "$work/uid-permission"
    printf 'ACTIVITY MANAGER SERVICES (dumpsys activity services)\n  (nothing)\n' > "$work/services"
    case "$variant" in
        user-enabled) echo 1 > "$work/acc-state" ;;
        granted) echo 'ACTIVATE_VPN: allow' > "$work/permission" ;;
        uid-granted) echo 'ACTIVATE_VPN: allow' > "$work/uid-permission" ;;
        vpn) echo com.mumu.acc > "$work/always_on" ;;
        active) echo 'ServiceRecord com.mumu.acc/.SdkVpnService' >> "$work/services" ;;
        unknown) echo 'unrecognized' > "$work/services" ;;
    esac
    if test "$variant" = fresh; then
        check_privacy 'hosts=filtered store=unchanged accelerator=disabled usage=restricted'
        test "$(cat "$work/acc-state")" = 3
        : > "$work/writes"
        check_privacy 'hosts=filtered store=unchanged accelerator=disabled usage=restricted'
        test ! -s "$work/writes"
    else
        check_privacy 'hosts=filtered store=unchanged accelerator=preserved usage=restricted'
        if grep -q 'disable-user' "$work/writes"; then exit 102; fi
    fi
done

scenario failed-package-query
echo 'package:/system/priv-app/com.mumu.store_overseas/com.mumu.store_overseas.apk' > "$work/store"
touch "$work/fail-store"
set +e
(set -e; apply_privacy) > "$work/result" 2>&1
status=$?
set -e
test "$status" != 0
test ! -f "$work/state"
test ! -s "$work/writes"
cmp -s "$HOSTS" "$work/original"
grep -q 'cannot query com.mumu.store' "$work/result"

scenario interrupted
cp "$HOSTS" "$RECOVERY/hosts.before"
check_privacy 'hosts=filtered store=unchanged accelerator=unchanged usage=restricted'
cmp -s "$RECOVERY/hosts.before" "$work/original"

scenario concurrent
touch "$work/locked"
if (apply_privacy) > "$work/output" 2>&1; then exit 97; fi
grep -q 'another privacy operation' "$work/output"
test ! -s "$work/writes"

scenario corrupt
echo unexpected > "$RECOVERY/hosts.before"
if (apply_privacy) > "$work/output" 2>&1; then exit 98; fi
grep -q 'unsafe hosts backup' "$work/output"
test ! -s "$work/writes"
cmp -s "$HOSTS" "$work/original"
echo 'Guest privacy tests passed.'
