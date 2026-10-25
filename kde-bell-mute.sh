#!/bin/bash
# kde-bell-mute.sh - Silence the KWin system bell when KDE's own switches don't
#
# On Plasma 6 under X11, KWin turns every X bell (XBell, Wine's MessageBeep,
# a terminal's BEL) into a short sound stream tagged event.id="bell". On
# KWin 6.3.6 that stream kept playing with every documented off-switch set:
# kaccessrc SystemBell=false, notifyrc sounds off, and `xset b off`.
#
# This script watches the audio server and mutes each bell stream the moment
# it appears. Nothing else is touched: other notification sounds still play.
#
#   bare run      watch and mute in the foreground (Ctrl-C to stop)
#   --install     copy to ~/.local/bin, add a KDE autostart entry, start now
#   --status      installed? running? recent mutes
#   --remove      stop it, delete the autostart entry and the copy
#
# Full write-up: kde-kwin-bell-mute.md

set -euo pipefail

VERSION="1.0.0"
PROG="$(basename "$0")"
BIN="$HOME/.local/bin/kde-bell-mute.sh"
AUTOSTART="$HOME/.config/autostart/kde-bell-mute.desktop"
LOG="$HOME/.cache/kde-bell-mute.log"
LOG_MAX_BYTES=1048576   # trim to the last LOG_KEEP lines past this size
LOG_KEEP=1000

# ---------------------------------------------------------------- output ----
if [[ -t 1 ]]; then
    C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'; C_OFF=$'\033[0m'
else
    C_RED=""; C_GRN=""; C_YEL=""; C_OFF=""
fi

info() { printf '%s\n' "$*"; }
ok()   { printf '%s[ OK ]%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_YEL" "$C_OFF" "$*" >&2; }
die()  { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_OFF" "$1" >&2; exit "${2:-2}"; }

usage() {
    cat <<EOF
Usage: $PROG [--install | --status | --remove | --help | --version]

Mute the KWin system bell by muting each bell stream as it starts.

  (no option)   watch and mute in the foreground; Ctrl-C stops it
  --install     copy to $BIN, autostart at login, start now
  --status      installed? running? last few mutes
  --remove      stop the watcher, delete the autostart entry and the copy

Mutes are logged to $LOG.
EOF
}

# PIDs of running watchers (bare run or --watch), never this process.
watcher_pids() {
    pgrep -f 'kde-bell-mute\.sh( --watch)?$' | grep -vx "$$" || true
}

log() {
    printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$LOG"
    if (( $(stat -c %s "$LOG" 2>/dev/null || echo 0) > LOG_MAX_BYTES )); then
        tail -n "$LOG_KEEP" "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
}

# Print the property block of one sink-input.
stream_props() {
    pactl list sink-inputs | awk -v id="Sink Input #$1" \
        '$0==id{f=1;next} /^Sink Input #/{f=0} f'
}

watch_and_mute() {
    command -v pactl >/dev/null || die "pactl not found (install pulseaudio-utils)"
    mkdir -p "$(dirname "$LOG")"
    log "watcher started (pid $$)"
    # `pactl subscribe` ends when the audio server restarts; reconnect.
    while true; do
        if pactl info >/dev/null 2>&1; then
            # A bell stream lives well under a second: look it up and mute it
            # the instant the server announces it.
            pactl subscribe | while read -r line; do
                case "$line" in
                    *"'new' on sink-input #"*)
                        id=${line##*#}
                        if stream_props "$id" | grep -q 'event.id = "bell"'; then
                            pactl set-sink-input-mute "$id" 1 2>/dev/null \
                                && log "muted bell #$id"
                        fi
                        ;;
                esac
            done
            log "audio server connection lost; reconnecting"
        fi
        sleep 2
    done
}

do_install() {
    mkdir -p "$(dirname "$BIN")" "$(dirname "$AUTOSTART")"
    install -m 755 "$0" "$BIN"
    cat >"$AUTOSTART" <<EOF
[Desktop Entry]
Type=Application
Name=KDE bell mute
Comment=Mute the KWin system bell (kde-bell-mute.sh)
Exec=$BIN --watch
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
    ok "installed $BIN"
    ok "autostart entry $AUTOSTART"
    if [[ -n "$(watcher_pids)" ]]; then
        ok "already running (pid $(watcher_pids | tr '\n' ' '))"
        return
    fi
    nohup "$BIN" --watch >/dev/null 2>&1 &
    disown
    sleep 1
    [[ -n "$(watcher_pids)" ]] || die "watcher did not start; run $BIN by hand to see why"
    ok "started"
}

do_status() {
    local rc=0 pids
    if [[ -x "$BIN" ]]; then ok "installed: $BIN"; else warn "not installed in $BIN"; rc=1; fi
    if [[ -f "$AUTOSTART" ]]; then ok "autostart: $AUTOSTART"; else warn "no autostart entry"; rc=1; fi
    pids="$(watcher_pids)"
    if [[ -n "$pids" ]]; then ok "running (pid $(tr '\n' ' ' <<<"$pids"))"; else warn "not running"; rc=1; fi
    if [[ -s "$LOG" ]]; then
        info "Last log lines ($LOG):"
        tail -n 5 "$LOG"
    else
        info "Nothing logged yet."
    fi
    return "$rc"
}

do_remove() {
    local pids p
    pids="$(watcher_pids)"
    if [[ -n "$pids" ]]; then
        # Take down each watcher's pipeline (pactl subscribe and the loop) too.
        for p in $pids; do
            pkill -P "$p" 2>/dev/null || true
            kill "$p" 2>/dev/null || true
        done
        ok "stopped"
    fi
    rm -f "$AUTOSTART" "$BIN"
    ok "removed $AUTOSTART and $BIN (log kept: $LOG)"
}

case "${1:-}" in
    ""|--watch)   watch_and_mute ;;
    --install)    do_install ;;
    --status)     do_status ;;
    --remove)     do_remove ;;
    -h|--help)    usage ;;
    -V|--version) info "$PROG $VERSION" ;;
    *)            usage >&2; exit 2 ;;
esac
