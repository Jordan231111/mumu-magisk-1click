#!/system/bin/sh
set -eu

MODE="${1:-init-only}"
EXPECTED_VENDOR_SHA256="${2:-}"
RECOVERY=/data/local/tmp/mumu-magisk-vendor-backup
TMP="$RECOVERY/init.rc.new"
PROBE_DIR=/data/local/tmp/mumu-magisk-namespace-probe

fail() {
    echo "SANITIZE_REFUSED: $*" >&2
    exit 1
}

find_magisk_busybox() {
    for CANDIDATE in /data/adb/magisk/busybox /sbin/.magisk/busybox/busybox; do
        if test -x "$CANDIDATE"; then
            echo "$CANDIDATE"
            return 0
        fi
    done
    fail "Kitsune BusyBox was not found"
}

find_unshare() {
    for CANDIDATE in /system/bin/unshare /system/xbin/unshare; do
        if test -x "$CANDIDATE"; then
            echo "$CANDIDATE"
            return 0
        fi
    done
    fail "unshare was not found"
}

ensure_recovery_dir() {
    test ! -L "$RECOVERY" || fail "recovery directory is a symlink"
    if ! test -d "$RECOVERY"; then
        (umask 077; mkdir "$RECOVERY") || fail "cannot create recovery directory"
    fi
    test "$(stat -c %u "$RECOVERY")" = "$(id -u)" || fail "unexpected recovery owner"
    chmod 700 "$RECOVERY"
    for ENTRY in init.rc.before init.rc.new vendor.sha256 vendor.sha256.new _system_bin_su.before _system_xbin_su.before; do
        test ! -L "$RECOVERY/$ENTRY" || fail "linked recovery file: $ENTRY"
        if test -e "$RECOVERY/$ENTRY"; then
            test -f "$RECOVERY/$ENTRY" || fail "unexpected recovery entry: $ENTRY"
            test "$(stat -c %h "$RECOVERY/$ENTRY")" = 1 || fail "multiple links to $ENTRY"
        fi
    done
}

save_original() {
    test ! -L "$2" || fail "linked backup $2"
    if ! test -e "$2"; then
        STAGE="$(mktemp "$RECOVERY/original.XXXXXX")" || fail "cannot stage backup"
        if ! cp -p "$1" "$STAGE" || ! cmp -s "$1" "$STAGE"; then
            rm -f "$STAGE"
            fail "cannot verify backup for $1"
        fi
        mv "$STAGE" "$2" || fail "cannot save backup $2"
    fi
}

validate_vendor_hash() {
    ensure_recovery_dir
    if test -z "$EXPECTED_VENDOR_SHA256" && test -f "$RECOVERY/vendor.sha256"; then
        EXPECTED_VENDOR_SHA256="$(sed -n '1p' "$RECOVERY/vendor.sha256")"
    fi
    test "${#EXPECTED_VENDOR_SHA256}" -eq 64 ||
        fail "a captured 64-character vendor SHA-256 is required"
    echo "$EXPECTED_VENDOR_SHA256" | grep -qE '^[0-9A-Fa-f]{64}$' ||
        fail "vendor SHA-256 is not hexadecimal"
    EXPECTED_VENDOR_SHA256="$(echo "$EXPECTED_VENDOR_SHA256" | tr A-F a-f)"
    if test -f "$RECOVERY/vendor.sha256"; then
        test "$(cat "$RECOVERY/vendor.sha256")" = "$EXPECTED_VENDOR_SHA256" ||
            fail "stored vendor identity differs from this build"
    fi
}

capture_vendor_clients() {
    validate_vendor_hash

    FOUND=0
    for CANDIDATE in /system/bin/su /system/xbin/su; do
        if test -e "$CANDIDATE" || test -L "$CANDIDATE"; then
            test -f "$CANDIDATE" && test ! -L "$CANDIDATE" || fail "unexpected vendor client type"
            set -- $(sha256sum "$CANDIDATE")
            CANDIDATE_SHA256="$(echo "$1" | tr A-F a-f)"
            test "$CANDIDATE_SHA256" = "$EXPECTED_VENDOR_SHA256" ||
                fail "$CANDIDATE does not match the captured MuMu vendor binary"
            NAME="$(echo "$CANDIDATE" | tr / _)"
            save_original "$CANDIDATE" "$RECOVERY/$NAME.before"
            set -- $(sha256sum "$RECOVERY/$NAME.before")
            BACKUP_SHA256="$(echo "$1" | tr A-F a-f)"
            test "$BACKUP_SHA256" = "$EXPECTED_VENDOR_SHA256" ||
                fail "recovery copy for $CANDIDATE failed verification"
            FOUND=$((FOUND + 1))
            echo "CAPTURED_VENDOR_CLIENT path=$CANDIDATE sha256=$CANDIDATE_SHA256"
        fi
    done
    test "$FOUND" -gt 0 || fail "no visible MuMu vendor su client was found"

    printf '%s\n' "$EXPECTED_VENDOR_SHA256" > "$RECOVERY/vendor.sha256.new"
    chmod 600 "$RECOVERY/vendor.sha256.new"
    mv -f "$RECOVERY/vendor.sha256.new" "$RECOVERY/vendor.sha256"
    sync
    echo "VENDOR_CAPTURE_OK count=$FOUND sha256=$EXPECTED_VENDOR_SHA256 recovery=$RECOVERY"
}

print_vendor_clients() {
    FOUND=0
    for CANDIDATE in /system/bin/su /system/xbin/su; do
        if test -e "$CANDIDATE" || test -L "$CANDIDATE"; then
            test -f "$CANDIDATE" && test ! -L "$CANDIDATE" || fail "unexpected vendor client type"
            sha256sum "$CANDIDATE"
            FOUND=$((FOUND + 1))
        fi
    done
    test "$FOUND" -gt 0 || fail "no visible MuMu vendor su client was found"
    echo "VENDOR_HASH_SCAN_OK count=$FOUND"
}

assert_system_install() {
    test -f /system/etc/init/magisk/config || fail "Kitsune system config is missing"
    grep -qx 'SYSTEMMODE=true' /system/etc/init/magisk/config ||
        fail "Kitsune is not configured for System Mode"
    test -f /system/etc/init/magisk.rc || fail "Kitsune init RC is missing"
    test -x /system/etc/init/magisk/magisk64 || fail "Kitsune magisk64 is missing"
    # -V queries the running daemon and is unavailable before the first
    # System Mode boot.  -c reports the version embedded in this exact binary.
    test "$(/system/etc/init/magisk/magisk64 -c)" = '31.0-kitsune:MAGISK:R (31000)' ||
        fail "Kitsune system binary is not the pinned 31.0-kitsune (31000) build"
    validate_vendor_hash
    test -s "$RECOVERY/vendor.sha256" || fail "captured vendor hash is missing"
    echo "SYSTEM_INSTALL_GATE_OK"
}

assert_private_namespace() {
    BB="$1"
    test -n "${MUMU_SANITIZE_PARENT_NS:-}" ||
        fail "private mode must be entered by the sanitizer"
    CURRENT_NS="$(readlink /proc/self/ns/mnt)"
    test "$CURRENT_NS" != "$MUMU_SANITIZE_PARENT_NS" ||
        fail "unshare did not create a new mount namespace"

    "$BB" mount --make-rprivate / ||
        fail "could not make the child mount namespace recursively private"
    ROOT_MOUNT_INFO="$(awk '$5 == "/" { print; exit }' /proc/self/mountinfo)"
    test -n "$ROOT_MOUNT_INFO" || fail "root mount was not found"
    if echo "$ROOT_MOUNT_INFO" | grep -q ' shared:'; then
        fail "root mount is still shared in the child namespace"
    fi
}

run_namespace_probe_child() {
    BB="$(find_magisk_busybox)"
    assert_private_namespace "$BB"

    "$BB" mkdir -p "$PROBE_DIR"
    "$BB" mount -t tmpfs tmpfs "$PROBE_DIR" ||
        fail "temporary namespace mount failed"
    echo child-only > "$PROBE_DIR/marker"
    grep -q " $PROBE_DIR " /proc/self/mountinfo ||
        fail "temporary namespace mount was not visible in the child"
    "$BB" umount "$PROBE_DIR" || fail "temporary namespace unmount failed"
    test ! -e "$PROBE_DIR/marker" ||
        fail "temporary child mount remained visible after unmount"
    echo "NAMESPACE_CHILD_OK parent=$MUMU_SANITIZE_PARENT_NS child=$(readlink /proc/self/ns/mnt)"
}

run_namespace_probe() {
    BB="$(find_magisk_busybox)"
    UNSHARE="$(find_unshare)"
    PARENT_NS="$(readlink /proc/self/ns/mnt)"
    if grep -q " $PROBE_DIR " /proc/self/mountinfo; then
        fail "a stale namespace probe mount exists in the parent namespace"
    fi
    test ! -L "$PROBE_DIR" || fail "unexpected namespace probe link"
    if test -d "$PROBE_DIR"; then
        "$BB" rmdir "$PROBE_DIR" || fail "namespace probe directory is not empty"
    fi
    "$BB" mkdir -p "$PROBE_DIR"

    MUMU_SANITIZE_PARENT_NS="$PARENT_NS" \
        "$UNSHARE" -m "$BB" sh "$0" namespace-probe-child

    test ! -e "$PROBE_DIR/marker" ||
        fail "a child-only mount propagated to the parent namespace"
    if grep -q " $PROBE_DIR " /proc/self/mountinfo; then
        fail "the temporary mount propagated to the parent namespace"
    fi
    "$BB" rmdir "$PROBE_DIR"
    echo "NAMESPACE_PROBE_OK parent=$PARENT_NS"
}

select_vendor_daemon() {
    MATCHES="$(grep -R -l -E '^service su_daemon /system/xbin/(mu_bak|su) --daemon$' \
        /system/etc/init /vendor/etc/init 2>/dev/null || true)"
    set -- $MATCHES
    test "$#" -eq 1 || fail "expected one known su_daemon RC file, found $#"
    RC="$1"
    test -f "$RC" && test ! -L "$RC" || fail "unsafe service file"

    SERVICE_LINE="$(grep -E '^service su_daemon /system/xbin/(mu_bak|su) --daemon$' "$RC" || true)"
    case "$SERVICE_LINE" in
        'service su_daemon /system/xbin/mu_bak --daemon')
            SERVICE_PATTERN='^service su_daemon /system/xbin/mu_bak --daemon$'
            SED_SERVICE_PATTERN='^service su_daemon \/system\/xbin\/mu_bak --daemon$'
            ;;
        'service su_daemon /system/xbin/su --daemon')
            SERVICE_PATTERN='^service su_daemon /system/xbin/su --daemon$'
            SED_SERVICE_PATTERN='^service su_daemon \/system\/xbin\/su --daemon$'
            ;;
        *) fail "su_daemon declaration is missing or ambiguous in $RC" ;;
    esac

    test "$(grep -c "$SERVICE_PATTERN" "$RC" || true)" -eq 1 ||
        fail "expected exactly one known su_daemon declaration"
}

ensure_system_writable() {
    if ! grep -qE '^[^ ]+ /system [^ ]+ rw,' /proc/mounts; then
        mount -o rw,remount /system 2>/dev/null ||
            mount -o remount,rw /system 2>/dev/null ||
            fail "/system did not remount read-write"
    fi
}

ensure_init_writable() {
    ensure_system_writable
    test -w "$RC" || fail "$RC is not writable"
}

replace_guest_file() {
    # Keep the existing file intact through construction. Confirm metadata and
    # the security label before renaming on the same filesystem.
    NEW_FILE="$(mktemp "$2.XXXXXX")" || fail "cannot stage $2"
    if ! cp -p "$2" "$NEW_FILE" || ! cat "$1" > "$NEW_FILE" || ! cmp -s "$1" "$NEW_FILE"; then
        rm -f "$NEW_FILE"
        fail "could not stage $2"
    fi
    if test "$(stat -c '%u:%g:%a' "$2")" != "$(stat -c '%u:%g:%a' "$NEW_FILE")" ||
       test "$(ls -Z "$2" | awk '{print $1}')" != "$(ls -Z "$NEW_FILE" | awk '{print $1}')" ||
       test -L "$2" || ! cmp -s "$2" "$3"; then
        rm -f "$NEW_FILE"
        fail "$2 changed or its permissions or security context would change"
    fi
    mv -f "$NEW_FILE" "$2" || { rm -f "$NEW_FILE"; fail "could not publish $2"; }
    cmp -s "$1" "$2" || fail "$2 verification failed"
}

enable_vendor_daemon_for_prepare() {
    # Older versions disabled the daemon during prepare. Undo only that exact
    # recorded edit so an interrupted installation can regain its bootstrap root.
    select_vendor_daemon
    if sed -n "/$SED_SERVICE_PATTERN/,/^service /p" "$RC" |
        grep -qE '^[[:space:]]+disabled([[:space:]]|$)'; then
        test -f "$RECOVERY/init.rc.before" ||
            fail "vendor daemon is disabled without a matching preparation backup"
        if sed -n "/$SED_SERVICE_PATTERN/,/^service /p" "$RECOVERY/init.rc.before" |
            grep -qE '^[[:space:]]+disabled([[:space:]]|$)'; then
            fail "vendor daemon was already disabled in the original backup"
        fi
        ensure_recovery_dir
        trap 'rm -f "$TMP"' EXIT
        sed "/$SED_SERVICE_PATTERN/a\\
    disabled
" "$RECOVERY/init.rc.before" > "$TMP"
        cmp -s "$TMP" "$RC" ||
            fail "vendor init RC differs from the recorded preparation edit"
        ensure_init_writable
        replace_guest_file "$RECOVERY/init.rc.before" "$RC" "$TMP"
        sync
        echo "RESTORED_VENDOR_INIT rc=$RC"
    fi

    if test "$(getprop init.svc.su_daemon)" != running; then
        start su_daemon || fail "could not start the MuMu vendor root daemon"
    fi
    WAIT=0
    while test "$WAIT" -lt 30; do
        WAIT=$((WAIT + 1))
        if test "$(getprop init.svc.su_daemon)" = running; then
            echo "VENDOR_DAEMON_READY"
            return 0
        fi
        sleep 1
    done
    fail "MuMu vendor root daemon did not start (state $(getprop init.svc.su_daemon)); cold-start and retry prepare"
}

disable_vendor_daemon() {
    select_vendor_daemon
    ensure_recovery_dir
    trap 'rm -f "$TMP"' EXIT
    ensure_init_writable

    if sed -n "/$SED_SERVICE_PATTERN/,/^service /p" "$RC" |
        grep -qE '^[[:space:]]+disabled([[:space:]]|$)'; then
        test -f "$RECOVERY/init.rc.before" || fail "disabled daemon has no original backup"
        sed "/$SED_SERVICE_PATTERN/a\\
    disabled
" "$RECOVERY/init.rc.before" > "$TMP"
        cmp -s "$TMP" "$RC" || fail "disabled init file differs from recorded edit"
        echo "su_daemon is already disabled"
    else
        save_original "$RC" "$RECOVERY/init.rc.before"
        cmp -s "$RECOVERY/init.rc.before" "$RC" || fail "unrecognized changes to vendor init"
        sed "/$SED_SERVICE_PATTERN/a\\
    disabled
" "$RC" > "$TMP"
        sed -n "/$SED_SERVICE_PATTERN/,/^service /p" "$TMP" |
            grep -qE '^[[:space:]]+disabled([[:space:]]|$)' ||
            fail "failed to construct the disabled service stanza"
        replace_guest_file "$TMP" "$RC" "$RECOVERY/init.rc.before"
    fi

    sync
    sed -n "/$SED_SERVICE_PATTERN/,/^service /p" "$RC"
    echo "INIT_SANITIZE_OK rc=$RC recovery=$RECOVERY"
}

remove_vendor_clients_private() {
    BB="$(find_magisk_busybox)"
    assert_private_namespace "$BB"

    "$BB" umount -l /system/bin ||
        fail "could not detach the Magisk /system/bin overlay in the private namespace"
    test "$(readlink /system/bin/su 2>/dev/null || true)" != './magisk' ||
        fail "Magisk /system/bin overlay is still visible in the private namespace"

    REMOVED=0
    for CANDIDATE in /system/bin/su /system/xbin/su; do
        if test -e "$CANDIDATE" || test -L "$CANDIDATE"; then
            test -f "$CANDIDATE" && test ! -L "$CANDIDATE" || fail "unexpected vendor client type"
            set -- $("$BB" sha256sum "$CANDIDATE")
            CANDIDATE_SHA256="$(echo "$1" | tr A-F a-f)"
            test "$CANDIDATE_SHA256" = "$EXPECTED_VENDOR_SHA256" ||
                fail "$CANDIDATE does not match the captured MuMu vendor binary"
            NAME="$(echo "$CANDIDATE" | tr / _)"
            test -f "$RECOVERY/$NAME.before" && "$BB" cmp -s "$CANDIDATE" "$RECOVERY/$NAME.before" ||
                fail "missing or different original for $CANDIDATE"
        fi
    done

    # Validate both clients before removing either one.
    for CANDIDATE in /system/bin/su /system/xbin/su; do
        if test -e "$CANDIDATE" || test -L "$CANDIDATE"; then
            NAME="$(echo "$CANDIDATE" | tr / _)"
            "$BB" cmp -s "$CANDIDATE" "$RECOVERY/$NAME.before" || fail "client changed during verification"
            "$BB" rm -f "$CANDIDATE"
            REMOVED=$((REMOVED + 1))
            echo "REMOVED_VENDOR_CLIENT path=$CANDIDATE sha256=$EXPECTED_VENDOR_SHA256"
        else
            echo "VENDOR_CLIENT_ABSENT path=$CANDIDATE"
        fi
    done

    for CANDIDATE in /system/bin/su /system/xbin/su; do
        if test -e "$CANDIDATE" || test -L "$CANDIDATE"; then
            fail "$CANDIDATE still exists after sanitation"
        fi
    done
    "$BB" sync
    echo "CLIENT_SANITIZE_OK removed=$REMOVED recovery=$RECOVERY"
}

# Only MuMu domains used for launcher campaigns, the Store and reporting.
# Keep Android DNS and third-party ad services used by games untouched.
privacy_rules() {
    cat <<'RULES'

# MuMu Magisk 1-Click - MuMu promotions and reporting
0.0.0.0 api.mumuglobal.com
0.0.0.0 api.mumu.nie.netease.com
0.0.0.0 store-api.mumu.163.com
0.0.0.0 store-api.mumuglobal.com
0.0.0.0 report-api.mumuplayer.com
0.0.0.0 report.mumu.nie.netease.com
RULES
}

stock_hosts() {
    # Preserve custom mappings and hosts modules. Accept only the ordinary
    # Android loopback entries, comments and blank lines.
    awk '
        /^[[:space:]]*(#|$)/ { next }
        $1 == "127.0.0.1" && $2 == "localhost" && NF == 2 { local4=1; next }
        $1 == "::1" && ($2 == "ip6-localhost" || $2 == "localhost") && NF == 2 { next }
        { invalid=1 }
        END { exit !(local4 && !invalid) }
    ' "$1"
}

filter_hosts() {
    HOSTS_STATUS=custom
    test ! -L "$HOSTS" && test -f "$HOSTS" &&
        test "$(stat -c '%u:%g:%a:%h' "$HOSTS")" = '0:0:644:1' || return 0
    if grep -qF " $HOSTS " /proc/self/mounts; then return 0; fi
    if ! test -e "$original"; then
        stock_hosts "$HOSTS" || return 0
        save_original "$HOSTS" "$original"
    fi
    TEMP_HOSTS="$(mktemp "$RECOVERY/hosts.XXXXXX")"
    cat "$original" > "$TEMP_HOSTS"
    privacy_rules >> "$TEMP_HOSTS"
    if ! cmp -s "$TEMP_HOSTS" "$HOSTS"; then
        cmp -s "$original" "$HOSTS" || return 0
        ensure_system_writable
        replace_guest_file "$TEMP_HOSTS" "$HOSTS" "$original"
    fi
    HOSTS_STATUS=filtered
}

package_path() {
    # A missing package returns 1 with empty output. Reject transport
    # errors even if they also printed what looks like a valid path.
    if path_result="$(pm path --user 0 "$1" 2>&1)"; then
        printf '%s\n' "$path_result"
    else
        test "$?" = 1 && test -z "$path_result" || fail "cannot query $1"
    fi
}

package_user_state() {
    snapshot="$(dumpsys -t 4 package "$1")" || fail "could not inspect $1"
    printf '%s\n' "$snapshot" | awk '
        /^    User 0: .* installed=true / {
            for (i=1; i<=NF; i++) if ($i ~ /^enabled=[0-4]$/) print substr($i,9)
        }
    '
}

restriction_stamp() {
    # Android 12 can store the per-user state as binary XML. Observe
    # publication without parsing or writing Android's package database.
    restrictions=/data/system/users/0/package-restrictions.xml
    test -s "$restrictions" && test ! -L "$restrictions" &&
        test ! -e /data/system/users/0/package-restrictions-backup.xml &&
        stat -c '%i:%s:%y' "$restrictions"
}

unused_accelerator() {
    # This optional service can be a user's VPN. Only the factory default,
    # with no VPN grant or history at either app or UID level, is eligible.
    always_on="$(settings --user 0 get secure always_on_vpn_app)" || return 1
    test "$always_on" = null || return 1
    for op in ACTIVATE_VPN ACTIVATE_PLATFORM_VPN; do
        default_mode='No operations.
Default mode: ignore'
        app_mode="$(cmd appops get --user 0 com.mumu.acc "$op")" || return 1
        uid_mode="$(cmd appops get --uid --user 0 com.mumu.acc "$op")" || return 1
        test "$app_mode" = "$default_mode" && test "$uid_mode" = "$default_mode" || return 1
    done
    services="$(dumpsys -t 3 activity services com.mumu.acc)" || return 1
    case "$services" in
        *VpnService*|*isForeground=true*) return 1 ;;
        'ACTIVITY MANAGER SERVICES '*) return 0 ;;
        *) return 1 ;;
    esac
}

disable_factory_package() {
    before="$(restriction_stamp)" || fail "Android package settings are busy. Retry debloat."
    pm disable-user --user 0 "$1" >/dev/null
    test "$(package_user_state "$1")" = 3 || fail "could not verify $1 is disabled"
}

wait_for_package_save() {
    # The in-memory flag changes before PackageManager writes it. A cold
    # shutdown in this window can silently re-enable disabled packages.
    attempts=0
    while test "$attempts" -lt 20; do
        if after="$(restriction_stamp)" && test -n "$after" && test "$after" != "$before"; then
            sync
            return 0
        fi
        attempts=$((attempts + 1))
        sleep 1
    done
    fail "Android did not confirm the package save. Keep the instance open and retry debloat."
}

restrict_promotions() {
    STORE_STATUS=unchanged
    ACC_STATUS=unchanged
    USAGE_STATUS=unchanged
    before=''
    # MuMu omits its Store from 'pm list packages', even while serving
    # widgets. Ask the package manager directly and require a factory path.
    case "$store_path" in
        package:/system/priv-app/com.mumu.store_overseas/com.mumu.store_overseas.apk|\
        package:/system/priv-app/com.mumu.store/com.mumu.store.apk)
            case "$(package_user_state com.mumu.store)" in
                0|1)
                    disable_factory_package com.mumu.store
                    STORE_STATUS=disabled ;;
                2|3|4) STORE_STATUS=disabled ;;
                *) fail "could not determine the MuMu Store state for user 0" ;;
            esac
            ;;
    esac
    case "$acc_path" in
        package:/system/priv-app/com.mumu.acc_overseas/com.mumu.acc_overseas.apk|\
        package:/system/priv-app/com.mumu.acc/com.mumu.acc.apk)
            case "$(package_user_state com.mumu.acc)" in
                0)
                    if unused_accelerator; then
                        disable_factory_package com.mumu.acc
                        ACC_STATUS=disabled
                    else
                        ACC_STATUS=preserved
                    fi ;;
                2|3|4) ACC_STATUS=disabled ;;
                *) ACC_STATUS=preserved ;;
            esac
            ;;
    esac
    case "$launcher" in
        package:/system/priv-app/app.lawnchair_overseas/app.lawnchair_overseas.apk|\
        package:/system/priv-app/app.lawnchair/app.lawnchair.apk)
            usage="$(cmd appops get --user 0 app.lawnchair GET_USAGE_STATS)"
            case "$usage" in
                'GET_USAGE_STATS: ignore'*) USAGE_STATUS=restricted ;;
                'No operations.
Default mode: default'|'GET_USAGE_STATS: default'*|'GET_USAGE_STATS: allow'*)
                    cmd appops set --user 0 app.lawnchair GET_USAGE_STATS ignore
                    # MuMu can power off before Android's deferred write.
                    cmd appops write-settings >/dev/null
                    usage="$(cmd appops get --user 0 app.lawnchair GET_USAGE_STATS)"
                    case "$usage" in
                        'GET_USAGE_STATS: ignore'*) USAGE_STATUS=restricted ;;
                        *) fail "could not verify the MuMu launcher usage restriction" ;;
                    esac
                    ;;
            esac
            ;;
    esac
    # Both settings use the same primary-user database. Wait once, after
    # the last change, while the launcher settings are already being saved.
    if test -n "$before"; then wait_for_package_save; fi
    if test "$STORE_STATUS" = disabled; then
        case "$(package_user_state com.mumu.store)" in 2|3|4) ;; *) fail "MuMu Store was re-enabled" ;; esac
    fi
    if test "$ACC_STATUS" = disabled; then
        case "$(package_user_state com.mumu.acc)" in 2|3|4) ;; *) fail "MuMu accelerator was re-enabled" ;; esac
    fi
}

apply_privacy() {
    ensure_recovery_dir
    exec 9<"$RECOVERY"
    flock -n 0 <&9 || fail "another privacy operation is running"
    original="$RECOVERY/hosts.before"
    test ! -L "$original" || fail "linked hosts backup"
    if test -e "$original"; then
        test -f "$original" && test "$(stat -c '%u:%h' "$original")" = "$(id -u):1" &&
            stock_hosts "$original" || fail "unsafe hosts backup"
    fi
    TEMP_HOSTS=''
    trap 'if test -n "$TEMP_HOSTS"; then rm -f "$TEMP_HOSTS"; fi' EXIT
    trap 'exit 1' HUP INT TERM
    store_path="$(package_path com.mumu.store)"
    acc_path="$(package_path com.mumu.acc)"
    launcher="$(package_path app.lawnchair)"
    filter_hosts
    restrict_promotions
    echo "PRIVACY_OK hosts=$HOSTS_STATUS store=$STORE_STATUS accelerator=$ACC_STATUS usage=$USAGE_STATUS"
}

case "$MODE" in
    privacy)
        test "$(id -u)" = 0 && test "$(id -Z)" = u:r:magisk:s0 &&
            test "$(/sbin/magisk -V)" = 31000 || fail "Kitsune authorization is required"
        case "$(getprop ro.build.version.sdk)" in 31|32) ;; *) fail "Android 12 is required" ;; esac
        HOSTS=/system/etc/hosts
        apply_privacy
        ;;
    vendor-hash)
        print_vendor_clients
        ;;
    system-gate)
        assert_system_install
        ;;
    prepare)
        test -n "$EXPECTED_VENDOR_SHA256" ||
            fail "prepare mode requires the currently visible vendor su SHA-256"
        if test -e /system/etc/init/magisk || test -L /system/etc/init/magisk || test -e /system/etc/init/magisk.rc || test -L /system/etc/init/magisk.rc; then
            fail "System Mode files already exist; use finalize instead of preparing again"
        fi
        capture_vendor_clients
        enable_vendor_daemon_for_prepare
        echo "SANITIZE_OK mode=prepare recovery=$RECOVERY"
        ;;
    init-only)
        assert_system_install
        disable_vendor_daemon
        echo "SANITIZE_OK mode=init-only recovery=$RECOVERY"
        ;;
    namespace-probe)
        run_namespace_probe
        echo "SANITIZE_OK mode=namespace-probe"
        ;;
    namespace-probe-child)
        run_namespace_probe_child
        ;;
    all)
        assert_system_install
        disable_vendor_daemon
        run_namespace_probe
        BB="$(find_magisk_busybox)"
        UNSHARE="$(find_unshare)"
        PARENT_NS="$(readlink /proc/self/ns/mnt)"
        MUMU_SANITIZE_PARENT_NS="$PARENT_NS" \
            "$UNSHARE" -m "$BB" sh "$0" all-private "$EXPECTED_VENDOR_SHA256"
        echo "SANITIZE_OK mode=all recovery=$RECOVERY"
        ;;
    all-private)
        validate_vendor_hash
        remove_vendor_clients_private
        ;;
    *) fail "mode must be vendor-hash, system-gate, prepare, init-only, namespace-probe, all, or privacy" ;;
esac
