#!/bin/bash
# kde-bell-mute.sh - Turn the KWin system bell off (or back on) for good
#
# On Plasma 6 under X11, KWin plays every X bell (XBell, Wine's MessageBeep,
# a terminal's BEL) through its built-in "System Bell" desktop effect
# (systembell). On KWin 6.3.6 the usual switches don't stop it: kaccessrc
# SystemBell=false, notifyrc sounds off and `xset b off` all leave it ringing.
# Disabling the effect does. It's an ordinary saved setting in ~/.config/kwinrc
# ([Plugins] systembellEnabled=false), so it survives logout and reboot, and
# nothing has to keep running.
#
#   --off       disable the effect now and at every login
#   --on        re-enable it
#   --status    show the saved setting and whether KWin has the effect loaded
#
# Full write-up: kde-kwin-bell-mute.md

set -euo pipefail

VERSION="2.0.0"
PROG="$(basename "$0")"
EFFECT="systembell"
# Left behind by 1.0.0, which muted bells with an always-running watcher.
V1_BIN="$HOME/.local/bin/kde-bell-mute.sh"
V1_AUTOSTART="$HOME/.config/autostart/kde-bell-mute.desktop"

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
Usage: $PROG --off | --on | --status | --help | --version

Turn KWin's System Bell effect off or on. The choice is saved in
~/.config/kwinrc and applied to the running session straight away.

  --off      no bell sound, now and after every login
  --on       bell sound back
  --status   saved setting and live state (exit 1 if the bell is on)
EOF
}

KWRITE=$(command -v kwriteconfig6 || command -v kwriteconfig5 || true)
KREAD=$(command -v kreadconfig6 || command -v kreadconfig5 || true)
QDBUS=$(command -v qdbus6 || command -v qdbus || true)

need_tools() {
    [[ -n "$KWRITE" && -n "$KREAD" ]] || die "kwriteconfig6/kreadconfig6 not found (are you on KDE Plasma?)"
}

# Talk to the running KWin; quietly does nothing if KWin isn't reachable.
effects() {
    [[ -n "$QDBUS" ]] || return 1
    "$QDBUS" org.kde.KWin /Effects "org.kde.kwin.Effects.$1" "$EFFECT" 2>/dev/null
}

saved() { "$KREAD" --file kwinrc --group Plugins --key "${EFFECT}Enabled"; }

remove_v1_watcher() {
    local p
    for p in $(pgrep -f 'kde-bell-mute\.sh --watch$' || true); do
        pkill -P "$p" 2>/dev/null || true
        kill "$p" 2>/dev/null || true
    done
    if [[ -e "$V1_BIN" || -e "$V1_AUTOSTART" ]]; then
        rm -f "$V1_BIN" "$V1_AUTOSTART"
        ok "removed the 1.0.0 watcher ($V1_AUTOSTART, $V1_BIN)"
    fi
}

do_off() {
    need_tools
    "$KWRITE" --file kwinrc --group Plugins --key "${EFFECT}Enabled" false
    ok "saved: [Plugins] ${EFFECT}Enabled=false in ~/.config/kwinrc"
    if effects unloadEffect >/dev/null; then
        ok "unloaded from the running KWin"
    else
        warn "couldn't reach KWin over D-Bus; the setting applies at next login"
    fi
    remove_v1_watcher
}

do_on() {
    need_tools
    "$KWRITE" --file kwinrc --group Plugins --key "${EFFECT}Enabled" true
    ok "saved: [Plugins] ${EFFECT}Enabled=true in ~/.config/kwinrc"
    if effects loadEffect >/dev/null; then
        ok "loaded in the running KWin"
    else
        warn "couldn't reach KWin over D-Bus; the setting applies at next login"
    fi
}

do_status() {
    need_tools
    local s live
    s=$(saved)
    live=$(effects isEffectLoaded || echo "unknown")
    info "saved setting:  ${EFFECT}Enabled=${s:-<unset, KWin default: on>}"
    info "loaded in KWin: $live"
    if [[ "$s" == "false" && "$live" != "true" ]]; then
        ok "bell is off"
    else
        warn "bell is on"
        return 1
    fi
}

case "${1:-}" in
    --off)        do_off ;;
    --on)         do_on ;;
    --status)     do_status ;;
    -h|--help)    usage ;;
    -V|--version) info "$PROG $VERSION" ;;
    *)            usage >&2; exit 2 ;;
esac
