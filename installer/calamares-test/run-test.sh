#!/usr/bin/env bash
# Flux installer unattended test runner (CI only).
#
# Runs as root in the live ISO when the kernel command line has
# flux.installer_test=1 (flux-installer-launch starts it). It copies the
# test-only settings.conf, users.conf and partition.conf from
# /etc/calamares-test over the real /etc/calamares files, then starts the real
# Calamares with the real Flux branding, pages and install jobs. The pages
# click Next by themselves (autoProceed) and Calamares quits at the end
# (quit-at-end), so a full install runs without a mouse or keyboard.
#
# It reports on /dev/ttyS0, which tests/test-installer-qemu.sh reads:
#   FLUX_INSTALL_TEST: INSTALL RESULT=PASS|FAIL|TIMEOUT
#   FLUX_INSTALL_TEST: FAIL-LOG-CHECK=PASS|FAIL|SKIP
#   FLUX_INSTALL_TEST: RESULT=PASS|FAIL
#   FLUX_INSTALL_TEST: heartbeat <seconds> (Calamares running)  (every 20 s)
#   FLUXCALLOG64-BEGIN <name> ... FLUXCALLOG64-END <name>   (gzip+base64 log)
#
# Pass means: Calamares exited 0, the install log has no failure, no failure
# log was written, and a second Calamares run that fails on purpose wrote
# /var/log/flux/calamares-failed.log (world-readable, with the failure in it).
set -uo pipefail

SERIAL=/dev/ttyS0
FAILED_LOG=/var/log/flux/calamares-failed.log
SESSION_LOG=/root/.cache/calamares/session.log
STDOUT_LOG=/run/flux-calamares-test.log
INSTALL_TIMEOUT=3000
FAIL_TIMEOUT=300

PASS=1
INSTALL_RESULT=""
FAIL_LOG_CHECK=SKIP
HB_STOP=/run/flux-hb.stop
HB_JOB=""

say() {
    printf 'FLUX_INSTALL_TEST: %s\n' "$*"
    printf 'FLUX_INSTALL_TEST: %s\n' "$*" > "$SERIAL" 2>/dev/null || true
}

# Write a serial heartbeat every 20 s while Calamares runs. This lets the host
# test tell a slow install from a stopped VM or a console prompt that waits for
# a key press (the host gives up when the serial log stops growing).
heartbeat_start() {
    local pid="$1"
    rm -f "$HB_STOP"
    (
        while kill -0 "$pid" 2>/dev/null; do
            sleep 20
            [ -e "$HB_STOP" ] && break
            kill -0 "$pid" 2>/dev/null || break
            printf 'FLUX_INSTALL_TEST: heartbeat %ss (Calamares running)\n' "$SECONDS" > "$SERIAL" 2>/dev/null || break
        done
    ) &
    HB_JOB=$!
}

heartbeat_stop() {
    : > "$HB_STOP"
    if [ -n "$HB_JOB" ]; then
        kill "$HB_JOB" 2>/dev/null || true
        HB_JOB=""
    fi
}

# Send a whole file to the serial port, gzip+base64, one prefixed line per
# 64 base64 characters. Other serial output (kernel, getty) is ignored by the
# reader because it has no FLUXCALLOG64: prefix.
dump_log() {
    local file="$1" name="$2"
    if [ ! -s "$file" ]; then
        say "no log to dump: $file"
        return 0
    fi
    {
        printf 'FLUXCALLOG64-BEGIN %s\n' "$name"
        gzip -c "$file" | base64 -w 64 | sed 's/^/FLUXCALLOG64: /'
        printf 'FLUXCALLOG64-END %s\n' "$name"
    } > "$SERIAL" 2>/dev/null || say "could not write $name to $SERIAL"
}

for _ in $(seq 1 20); do
    [ -w "$SERIAL" ] && break
    sleep 0.5
done

say "runner started: $(uname -r) on $(cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown)"
say "copying the test config over the real /etc/calamares config"
cp -f /etc/calamares-test/settings.conf /etc/calamares/settings.conf || { say "cannot copy test settings.conf"; PASS=0; }
cp -f /etc/calamares-test/users.conf /etc/calamares/modules/users.conf || { say "cannot copy test users.conf"; PASS=0; }
cp -f /etc/calamares-test/partition.conf /etc/calamares/modules/partition.conf || { say "cannot copy test partition.conf"; PASS=0; }
rm -f "$FAILED_LOG" "$SESSION_LOG" "$STDOUT_LOG"

# ── 1. Real Calamares, full unattended install ──────────────────────────────
say "starting Calamares unattended install (real branding, pages and configs)"
env HOME=/root XDG_CACHE_HOME=/root/.cache calamares -d >"$STDOUT_LOG" 2>&1 &
CAL_PID=$!
heartbeat_start "$CAL_PID"

DEADLINE=$((SECONDS + INSTALL_TIMEOUT))
while kill -0 "$CAL_PID" 2>/dev/null; do
    if [ -f "$FAILED_LOG" ]; then
        INSTALL_RESULT=FAIL
        say "Calamares failed and wrote $FAILED_LOG"
        break
    fi
    if [ "$SECONDS" -ge "$DEADLINE" ]; then
        INSTALL_RESULT=TIMEOUT
        say "Calamares did not finish in $INSTALL_TIMEOUT seconds"
        break
    fi
    sleep 2
done
heartbeat_stop

CAL_RC=""
if [ -z "$INSTALL_RESULT" ]; then
    wait "$CAL_PID"
    CAL_RC=$?
    if [ "$CAL_RC" -eq 0 ] && ! grep -q 'Installation failed:' "$SESSION_LOG" 2>/dev/null; then
        INSTALL_RESULT=PASS
    else
        INSTALL_RESULT=FAIL
    fi
else
    kill "$CAL_PID" 2>/dev/null || true
    sleep 2
    kill -9 "$CAL_PID" 2>/dev/null || true
    wait "$CAL_PID" 2>/dev/null || true
fi
say "INSTALL RESULT=$INSTALL_RESULT (calamares exit ${CAL_RC:-killed}, log $SESSION_LOG)"

if [ "$INSTALL_RESULT" != PASS ]; then
    PASS=0
    grep -m1 'Installation failed:' "$SESSION_LOG" 2>/dev/null | while IFS= read -r line; do say "log: $line"; done
    if [ -f "$SESSION_LOG" ]; then
        say "last 30 log lines:"
        tail -30 "$SESSION_LOG" | while IFS= read -r line; do say "log: $line"; done
    fi
    if [ -f "$FAILED_LOG" ]; then
        say "failure log saved: $(stat -c '%a %s bytes' "$FAILED_LOG" 2>/dev/null)"
    fi
else
    if [ -e "$FAILED_LOG" ]; then
        say "unexpected $FAILED_LOG after a successful install"
        PASS=0
    else
        say "no failure log after the successful install (expected)"
    fi
fi
dump_log "$SESSION_LOG" install-session
dump_log "$STDOUT_LOG" install-stdout

# ── 2. Failure-log check: real Calamares, one job that fails on purpose ─────
if [ "$INSTALL_RESULT" = PASS ]; then
    say "starting a failing Calamares run to check the saved failure log"
    cp -f /etc/calamares-test/fail/settings.conf /etc/calamares/settings.conf || PASS=0
    cp -f /etc/calamares-test/fail/shellprocess.conf /etc/calamares/modules/shellprocess.conf || PASS=0
    rm -f "$FAILED_LOG" "$SESSION_LOG" "$STDOUT_LOG"
    env HOME=/root XDG_CACHE_HOME=/root/.cache calamares -d >"$STDOUT_LOG" 2>&1 &
    CAL_PID=$!
    heartbeat_start "$CAL_PID"
    LOG_SEEN=0
    DEADLINE=$((SECONDS + FAIL_TIMEOUT))
    while kill -0 "$CAL_PID" 2>/dev/null; do
        if [ -s "$FAILED_LOG" ]; then
            LOG_SEEN=1
            break
        fi
        if [ "$SECONDS" -ge "$DEADLINE" ]; then
            break
        fi
        sleep 1
    done
    heartbeat_stop
    sleep 1
    if [ "$LOG_SEEN" -eq 1 ] \
       && grep -q 'Installation failed:' "$FAILED_LOG" \
       && [ "$(stat -c '%a' "$FAILED_LOG" 2>/dev/null)" = "644" ] \
       && runuser -u flux -- test -r "$FAILED_LOG"; then
        FAIL_LOG_CHECK=PASS
        say "failure log saved and readable by flux: $(stat -c '%a %s bytes' "$FAILED_LOG" 2>/dev/null)"
    else
        FAIL_LOG_CHECK=FAIL
        PASS=0
        say "failure log check failed (file seen: $LOG_SEEN, exists: $([ -e "$FAILED_LOG" ] && echo yes || echo no))"
        [ -f "$SESSION_LOG" ] && tail -20 "$SESSION_LOG" | while IFS= read -r line; do say "log: $line"; done
    fi
    say "FAIL-LOG-CHECK=$FAIL_LOG_CHECK"
    kill "$CAL_PID" 2>/dev/null || true
    sleep 1
    kill -9 "$CAL_PID" 2>/dev/null || true
    wait "$CAL_PID" 2>/dev/null || true
    dump_log "$FAILED_LOG" failed-log
    dump_log "$SESSION_LOG" fail-session
else
    say "FAIL-LOG-CHECK=SKIP"
fi

if [ "$PASS" -eq 1 ]; then
    say "RESULT=PASS"
else
    say "RESULT=FAIL"
fi
sync
sleep 1
poweroff -f >/dev/null 2>&1 || true
