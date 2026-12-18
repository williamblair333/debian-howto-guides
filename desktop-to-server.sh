#!/bin/bash
# desktop-to-server.sh - Turn a desktop, laptop or Raspberry Pi into an always-on server
#
# Runs ON the machine being converted, at its console or over SSH. Automates
# debian-desktop-to-server.md §2–§13 and its §14 checks, on systemd (Debian 13,
# Raspberry Pi OS, MX booted with systemd) and on MX's sysVinit + elogind:
#
#   --check   (default) report every server setting as OK / FAIL / n/a
#   --apply   fix what --check reports, one step at a time, asking first
#   --undo    put back every file and setting --apply changed
#
# Diagnose-first: each step shows what it will change and asks. -n prints the
# commands and writes nothing. Nothing here reboots: the summary says when a
# reboot is needed, and you do it.
#
# Full write-up: debian-desktop-to-server.md

set -euo pipefail
# 'cmd | write_file' must run write_file in this shell, or the CHANGED flag it
# sets is lost and reloads that depend on it are skipped. (Scripts run without
# job control, which lastpipe needs.)
shopt -s lastpipe

VERSION="1.1.1"
PROG="$(basename "$0")"
# Test hooks. D2S_ROOT prefixes every file path, D2S_INIT forces the init
# system, D2S_SUDO replaces "sudo" (empty = run as is). Unset in real use.
ROOT="${D2S_ROOT:-}"
# sudo has these on its secure_path; a normal user's PATH may not. Tests
# (D2S_ROOT set) keep their PATH sealed, so no real admin tool can run.
[[ -n "$ROOT" ]] || PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
STATE_DIR="$ROOT/var/lib/desktop-to-server"
MANIFEST="$STATE_DIR/manifest"
MARK="# Written by desktop-to-server.sh"

STEPS=(hostname time mdns address sleep headless ssh updates firewall wifi wol battery pi logs watchdog)

# ---------------------------------------------------------------- output ----
if [[ -t 1 ]]; then
    C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
    C_BLD=$'\033[1m';  C_DIM=$'\033[2m';  C_OFF=$'\033[0m'
else
    C_RED=""; C_GRN=""; C_YEL=""; C_BLD=""; C_DIM=""; C_OFF=""
fi

info()  { printf '%s\n' "$*"; }
ok()    { printf '%s[ OK ]%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$C_YEL" "$C_OFF" "$*" >&2; }
die()   { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_OFF" "$1" >&2; exit "${2:-2}"; }
title() { printf '\n%s== %s ==%s\n' "$C_BLD" "$*" "$C_OFF"; }

usage() {
    cat <<EOF
Usage: $PROG [MODE] [OPTIONS]

Run on the machine you're turning into a server. Without a mode: --check.

Modes:
      --check            Report each server setting: OK, FAIL or n/a.
                         Exit 0 when nothing FAILs, 1 otherwise
      --apply            Fix each step, showing the change and asking first
      --undo             Restore every file and setting --apply changed
                         (installed packages stay; they're listed)

Step selection (--apply):
      --only LIST        Only these steps, comma-separated
      --skip LIST        All steps but these
      Steps: ${STEPS[*]}

Settings (--apply):
      --hostname NAME    Set the hostname (§2). Short, lowercase, no dots
      --timezone ZONE    Set the time zone, e.g. America/New_York (§2)
      --static ADDR/PFX  Fixed address via NetworkManager (§3); needs
                         --gateway. Refused over SSH unless --force.
                         Without it, §3 prints the MAC for a DHCP reservation
      --gateway IP       Gateway for --static
      --dns IP[,IP]      DNS servers for --static (default: the gateway)
      --con NAME         NetworkManager connection (default: the one
                         carrying the default route)
      --console-blank S  Blank the text console after S seconds (§5)
      --harden-ssh       Turn off password and root login over SSH (§6).
                         Refused unless the SSH user has an authorized key
      --ssh-user USER    Account whose key --harden-ssh looks for
                         (default: the user who ran sudo)
      --new-host-keys    Replace the SSH host keys (§6). For a machine
                         cloned from an image: clones share one key, so
                         clients can't tell them apart
      --fail2ban         Install fail2ban for sshd (§6)
      --lan CIDR         Network allowed to reach SSH through the firewall
                         (§8; default: the network of the default route)
      --wol              Turn on Wake-on-LAN for the wired connection (§10)
      --charge-limit PCT Laptop battery charge cap, 50-100 (§11; default 80)

General:
  -y, --yes              Don't ask; apply every selected step
  -n, --dry-run          Print what would change; change nothing
      --force            Allow --static over SSH, a firewall that doesn't
                         cover your SSH session, and --harden-ssh without
                         a key found. Use it at the console only
  -h, --help             Show this help
  -V, --version          Show version

Examples:
  $PROG                                  # what's still missing
  $PROG --apply -n                       # what --apply would do
  $PROG --apply --hostname pi5 --timezone America/New_York
  $PROG --apply --only ssh --harden-ssh  # after key login works
  $PROG --undo
EOF
}

# ------------------------------------------------------------------ args ----
MODE=check
DRY_RUN=false
ASSUME_YES=false
FORCE=false
ONLY=""
SKIP=""
HOSTNAME_NEW=""
TIMEZONE=""
STATIC=""
GATEWAY=""
DNS=""
CON=""
CONSOLE_BLANK=""
HARDEN=false
SSH_USER=""
FAIL2BAN=false
NEW_HOST_KEYS=false
LAN=""
WOL=false
CHARGE=80

need() { [[ $# -ge 2 && -n "$2" ]] || die "$1 needs a value (see --help)"; }

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --check)         MODE=check; shift ;;
            --apply)         MODE=apply; shift ;;
            --undo)          MODE=undo; shift ;;
            --only)          need "$@"; ONLY="$2"; shift 2 ;;
            --skip)          need "$@"; SKIP="$2"; shift 2 ;;
            --hostname)      need "$@"; HOSTNAME_NEW="$2"; shift 2 ;;
            --timezone)      need "$@"; TIMEZONE="$2"; shift 2 ;;
            --static)        need "$@"; STATIC="$2"; shift 2 ;;
            --gateway)       need "$@"; GATEWAY="$2"; shift 2 ;;
            --dns)           need "$@"; DNS="$2"; shift 2 ;;
            --con)           need "$@"; CON="$2"; shift 2 ;;
            --console-blank) need "$@"; CONSOLE_BLANK="$2"; shift 2 ;;
            --harden-ssh)    HARDEN=true; shift ;;
            --ssh-user)      need "$@"; SSH_USER="$2"; shift 2 ;;
            --fail2ban)      FAIL2BAN=true; shift ;;
            --new-host-keys) NEW_HOST_KEYS=true; shift ;;
            --lan)           need "$@"; LAN="$2"; shift 2 ;;
            --wol)           WOL=true; shift ;;
            --charge-limit)  need "$@"; CHARGE="$2"; shift 2 ;;
            -y|--yes)        ASSUME_YES=true; shift ;;
            -n|--dry-run)    DRY_RUN=true; shift ;;
            --force)         FORCE=true; shift ;;
            -h|--help)       usage; exit 0 ;;
            -V|--version)    echo "$PROG $VERSION"; exit 0 ;;
            *)               die "Unknown argument: $1 (see --help)" ;;
        esac
    done
}

# ------------------------------------------------------------ validation ----
valid_ipv4() {
    local o
    [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    for o in "${BASH_REMATCH[@]:1}"; do (( 10#$o <= 255 )) || return 1; done
}
valid_cidr() {
    [[ "$1" == */* ]] || return 1
    local pfx="${1#*/}"
    valid_ipv4 "${1%/*}" && [[ "$pfx" =~ ^[0-9]{1,2}$ ]] && (( 10#$pfx <= 32 ))
}
ip_to_int() {
    local IFS=. a b c d
    read -r a b c d <<<"$1"
    echo $(( (10#$a << 24) | (10#$b << 16) | (10#$c << 8) | 10#$d ))
}
# ip_in_cidr 192.168.1.7 192.168.1.0/24 -> 0 (inside) / 1 (outside)
ip_in_cidr() {
    local ip net pfx mask
    ip=$(ip_to_int "$1"); net=$(ip_to_int "${2%/*}"); pfx=$((10#${2#*/}))
    (( pfx == 0 )) && return 0
    mask=$(( (0xFFFFFFFF << (32 - pfx)) & 0xFFFFFFFF ))
    (( (ip & mask) == (net & mask) ))
}
valid_hostname() { [[ "$1" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }
in_list() { [[ ",$2," == *",$1,"* ]]; }

validate_args() {
    local s all
    all="$(IFS=,; echo "${STEPS[*]}")"
    for s in ${ONLY//,/ } ${SKIP//,/ }; do
        in_list "$s" "$all" || die "Unknown step '$s'. Steps: ${STEPS[*]}"
    done
    [[ -z "$ONLY" || -z "$SKIP" ]] || die "Use --only or --skip, not both"
    [[ -z "$HOSTNAME_NEW" ]] || valid_hostname "$HOSTNAME_NEW" \
        || die "Bad hostname '$HOSTNAME_NEW': lowercase letters, digits and '-', no dots"
    if [[ -n "$TIMEZONE" ]]; then
        [[ "$TIMEZONE" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ && -f "$ROOT/usr/share/zoneinfo/$TIMEZONE" ]] \
            || die "Unknown time zone '$TIMEZONE' (list them: timedatectl list-timezones)"
    fi
    if [[ -n "$STATIC" ]]; then
        valid_cidr "$STATIC" || die "--static wants ADDRESS/PREFIX, e.g. 192.168.1.50/24"
        valid_ipv4 "$GATEWAY" || die "--static needs --gateway with an IPv4 address"
        ip_in_cidr "$GATEWAY" "$STATIC" || die "Gateway $GATEWAY is outside $STATIC"
        DNS="${DNS:-$GATEWAY}"
        for s in ${DNS//,/ }; do valid_ipv4 "$s" || die "Bad DNS server '$s'"; done
    elif [[ -n "$GATEWAY$DNS" ]]; then
        die "--gateway and --dns only go with --static"
    fi
    [[ -z "$LAN" ]] || valid_cidr "$LAN" || die "--lan wants a network like 192.168.1.0/24"
    [[ -z "$CONSOLE_BLANK" ]] || [[ "$CONSOLE_BLANK" =~ ^[0-9]+$ ]] || die "--console-blank wants seconds"
    { [[ "$CHARGE" =~ ^[0-9]+$ ]] && (( 10#$CHARGE >= 50 && 10#$CHARGE <= 100 )); } \
        || die "--charge-limit wants 50-100"
    [[ -z "$SSH_USER" ]] || [[ "$SSH_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "Bad user name '$SSH_USER'"
}

# ------------------------------------------------------------ privileges ----
if [[ -n "${D2S_SUDO+x}" ]]; then
    read -r -a SUDO <<<"$D2S_SUDO"
elif (( EUID == 0 )); then
    SUDO=()
else
    SUDO=(sudo)
fi

as_root() { "${SUDO[@]}" "$@"; }

log() {
    $DRY_RUN && return 0
    [[ -d "$STATE_DIR" ]] || as_root mkdir -p "$STATE_DIR"
    printf '%s %s\n' "$(date '+%F %T')" "$*" | as_root tee -a "$STATE_DIR/log" >/dev/null
}

# run CMD... : as root; in dry-run, print it instead
run() {
    if $DRY_RUN; then
        printf '%s+ %s%s\n' "$C_BLD" "$*" "$C_OFF"
        return 0
    fi
    log "run: $*"
    as_root "$@"
}

confirm() {   # confirm "Question" -> 0 yes, 1 no
    $ASSUME_YES && return 0
    $DRY_RUN && return 0
    local ans
    read -r -p "$1 [y/N]: " ans || return 1
    [[ "$ans" =~ ^[Yy]$ ]]
}

# ------------------------------------------------------- change tracking ----
# The manifest says how to put back everything --apply touched, one action a
# line. --undo replays it newest first.
manifest_add() {
    $DRY_RUN && return 0
    manifest_has "$*" && return 0
    as_root mkdir -p "$STATE_DIR"
    printf '%s\n' "$*" | as_root tee -a "$MANIFEST" >/dev/null
}
manifest_has() { [[ -f "$MANIFEST" ]] && grep -qxF -- "$*" "$MANIFEST"; }

# First time a file is touched: keep a copy (restore) or note it's new (remove).
record_original() {
    local path="$1"
    $DRY_RUN && return 0
    manifest_has "restore $path" && return 0
    manifest_has "remove $path" && return 0
    if [[ -e "$ROOT$path" || -L "$ROOT$path" ]]; then
        as_root mkdir -p "$STATE_DIR/backup$(dirname "$path")"
        as_root cp -a "$ROOT$path" "$STATE_DIR/backup$path"
        manifest_add "restore $path"
    else
        manifest_add "remove $path"
    fi
}

# write_file PATH [MODE] <content : writes only when the content differs.
# Sets CHANGED=true when it wrote (or would write, in dry-run).
CHANGED=false
write_file() {
    local path="$1" mode="${2:-644}" tmp
    tmp="$(mktemp)"
    cat >"$tmp"
    if [[ -f "$ROOT$path" ]] && cmp -s "$tmp" "$ROOT$path"; then
        rm -f "$tmp"
        return 0
    fi
    CHANGED=true
    if $DRY_RUN; then
        printf '%s+ write %s:%s\n' "$C_BLD" "$path" "$C_OFF"
        sed 's/^/    | /' "$tmp"
        rm -f "$tmp"
        return 0
    fi
    record_original "$path"
    as_root mkdir -p "$(dirname "$ROOT$path")"
    as_root install -m "$mode" "$tmp" "$ROOT$path"
    rm -f "$tmp"
    log "wrote $path"
}

# set_keys FILE SEP KEY=VAL... -> new content on stdout: every line setting
# KEY (commented out or not) is dropped, then KEY<SEP>VAL is appended. For
# the two files with no drop-in folder: /etc/default/grub, /etc/watchdog.conf.
set_keys() {
    local file="$1" sep="$2"; shift 2
    local keys=() kv
    for kv in "$@"; do keys+=("${kv%%=*}"); done
    if [[ -f "$ROOT$file" ]]; then
        awk -v keys="${keys[*]}" '
            BEGIN { n = split(keys, k, " ") }
            {
                line = $0; sub(/^[[:space:]]*#?[[:space:]]*/, "", line)
                for (i = 1; i <= n; i++)
                    if (index(line, k[i]) == 1 && substr(line, length(k[i]) + 1) ~ /^[[:space:]]*=/) next
                print
            }' "$ROOT$file"
    fi
    for kv in "$@"; do printf '%s%s%s\n' "${kv%%=*}" "$sep" "${kv#*=}"; done
}

# ------------------------------------------------------------- detection ----
detect_init() {
    if [[ -n "${D2S_INIT:-}" ]]; then echo "$D2S_INIT"; return; fi
    case "$(ps -p 1 -o comm= 2>/dev/null)" in
        systemd) echo systemd ;;
        init)    echo sysvinit ;;
        *)       echo other ;;
    esac
}

is_pi() { grep -qa 'Raspberry Pi' "$ROOT/proc/device-tree/model" 2>/dev/null; }

is_laptop() {
    local t
    [[ -d "$ROOT/proc/acpi/button/lid" ]] && return 0
    t="$(cat "$ROOT/sys/class/dmi/id/chassis_type" 2>/dev/null || true)"
    # SMBIOS chassis types: portable, laptop, notebook, sub-notebook, convertible, detachable
    [[ " 8 9 10 14 31 32 " == *" $t "* ]]
}

wifi_ifaces() {
    local d
    for d in "$ROOT"/sys/class/net/*/wireless; do
        [[ -d "$d" ]] && basename "$(dirname "$d")"
    done
    return 0
}

iface_driver() {
    local link
    link="$(readlink -f "$ROOT/sys/class/net/$1/device/driver" 2>/dev/null || true)"
    [[ -n "$link" ]] && basename "$link"
    return 0
}

battery_files() {
    local f
    for f in "$ROOT"/sys/class/power_supply/BAT*/charge_control_end_threshold; do
        [[ -e "$f" ]] && printf '%s\n' "$f"
    done
    return 0
}

has_pkg() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep 'install ok installed' >/dev/null; }
has_cmd() { command -v "$1" >/dev/null 2>&1; }

default_dev() {
    ip -o -4 route show default 2>/dev/null \
        | awk '{for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit }}'
}

lan_of_default() {
    local dev
    dev="$(default_dev)"
    [[ -n "$dev" ]] || return 0
    ip -o -4 route show dev "$dev" scope link 2>/dev/null \
        | awk '$1 ~ /\// && $1 !~ /^169\.254\./ { print $1; exit }'
}

nm_con_of_default() {
    local dev
    dev="$(default_dev)"
    [[ -n "$dev" ]] || return 0
    { nmcli -g GENERAL.CONNECTION device show "$dev" 2>/dev/null || true; } | head -1
}

ssh_client_ip() { [[ -n "${SSH_CONNECTION:-}" ]] && echo "${SSH_CONNECTION%% *}"; }

display_manager() {
    local dm
    dm="$(cat "$ROOT/etc/X11/default-display-manager" 2>/dev/null || true)"
    [[ -n "$dm" ]] && basename "$dm"
    return 0
}

sshd_bin() { if has_cmd sshd; then echo sshd; else echo /usr/sbin/sshd; fi; }
sshd_T() { as_root "$(sshd_bin)" -T 2>/dev/null; }
sshd_port() {
    local p
    p="$({ sshd_T || true; } | awk '$1 == "port" { print $2; exit }')"
    echo "${p:-22}"
}

# pgrep -x patterns are capped at 15 characters, so no 'elogind(-daemon)?'.
elogind_name() {
    if pgrep -x elogind-daemon >/dev/null; then echo elogind-daemon
    elif pgrep -x elogind >/dev/null; then echo elogind; fi
    return 0
}

# Who decides on sleep, lid and idle:
#   systemd     systemd is PID 1
#   standalone  sysVinit, with systemd-logind running on its own. MX 23 KDE
#               does this (/lib/systemd/systemd-logind, PR #16, 2026-12-05)
#   elogind     sysVinit + elogind (from its man pages; not yet seen running on MX here)
#   none        neither: acpid or the desktop decide
# MX ships the systemd package even when booted with sysVinit, so the logind
# binary alone proves nothing. The running daemon decides first.
logind_kind() {
    if [[ "$INIT" == systemd ]]; then echo systemd
    elif pgrep -x systemd-logind >/dev/null; then echo standalone
    elif [[ -n "$(elogind_name)" ]] || has_pkg elogind; then echo elogind
    elif [[ -x "$ROOT/lib/systemd/systemd-logind" || -x "$ROOT/usr/lib/systemd/systemd-logind" ]]; then echo standalone
    else echo none; fi
}
# The daemon to SIGHUP after a config change, if one is running.
logind_daemon() {
    if pgrep -x systemd-logind >/dev/null; then echo systemd-logind; else elogind_name; fi
}

# ------------------------------------------------------ service handling ----
svc_enable_now() {
    if [[ "$INIT" == systemd ]]; then
        run systemctl enable --now "$1"
    else
        run update-rc.d "$1" defaults
        run update-rc.d "$1" enable
        run service "$1" start
    fi
}
svc_reload() {
    if [[ "$INIT" == systemd ]]; then run systemctl reload "$1"; else run service "$1" reload; fi
}
svc_restart() {
    if [[ "$INIT" == systemd ]]; then run systemctl restart "$1"; else run service "$1" restart; fi
}
svc_active() {
    if [[ "$INIT" == systemd ]]; then
        systemctl is-active --quiet "$1" 2>/dev/null
    else
        as_root service "$1" status >/dev/null 2>&1
    fi
}

APT_UPDATED=false
pkg_install() {
    local missing=() p
    for p in "$@"; do has_pkg "$p" || missing+=("$p"); done
    (( ${#missing[@]} )) || return 0
    if ! $APT_UPDATED; then run apt-get update -qq; APT_UPDATED=true; fi
    run env DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}"
    for p in "${missing[@]}"; do manifest_add "pkg $p"; done
}

# ---------------------------------------------------------------- checks ----
# Each check_* returns 0 OK, 1 FAIL, 2 n/a. --check prints them; --apply uses
# them to skip a step that's already done.
SLEEP_TARGETS=(sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target)
# 90-: drop-ins from every folder sort together by name and the last one
# wins, so this beats any vendor drop-in (those use 10-40).
LOGIND_SYSTEMD=/etc/systemd/logind.conf.d/90-server.conf
SLEEP_SYSTEMD=/etc/systemd/sleep.conf.d/90-server.conf
LOGIND_ELOGIND=/etc/elogind/logind.conf.d/90-server.conf
SLEEP_ELOGIND=/etc/elogind/sleep.conf.d/90-server.conf
LOGIND_KEYS=(HandleLidSwitch=ignore HandleLidSwitchExternalPower=ignore HandleLidSwitchDocked=ignore
             HandleSuspendKey=ignore HandleHibernateKey=ignore IdleAction=ignore)
SLEEP_KEYS=(AllowSuspend=no AllowHibernation=no AllowHybridSleep=no AllowSuspendThenHibernate=no)

# Effective KEY from the main file and every drop-in folder, read the way
# (e)logind does: main file first, then drop-ins sorted by file name (an /etc
# file hides a same-named vendor one), last assignment wins.
ini_value() {
    local main="$1" key="$2" name sub f v="" got
    name="$(basename "$main")"; sub="$(basename "$(dirname "$main")")"
    declare -A drop=()
    for f in "$ROOT/usr/lib/$sub/$name.d"/*.conf "$ROOT/run/$sub/$name.d"/*.conf "$ROOT$main.d"/*.conf; do
        [[ -f "$f" ]] && drop["$(basename "$f")"]="$f"
    done
    local files=("$ROOT$main")
    if (( ${#drop[@]} )); then
        while IFS= read -r name; do files+=("${drop[$name]}"); done < <(printf '%s\n' "${!drop[@]}" | LC_ALL=C sort)
    fi
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        got="$(sed -n "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//p" "$f" | tail -1)"
        [[ -n "$got" ]] && v="$got"
    done
    printf '%s' "$v"
}

# Empty when there's no logind: then no file says anything about the lid or
# idle, and leftovers of a removed elogind must not count.
logind_main() {
    case "$(logind_kind)" in
        systemd|standalone) echo /etc/systemd/logind.conf ;;
        elogind)            echo /etc/elogind/logind.conf ;;
    esac
}

check_sleep() {
    local t kv sleep_main
    case "$(logind_kind)" in
        systemd)
            for t in "${SLEEP_TARGETS[@]}"; do
                [[ "$(systemctl is-enabled "$t" 2>/dev/null)" == masked ]] || return 1
            done
            return 0 ;;
        standalone) sleep_main=/etc/systemd/sleep.conf ;;
        elogind)    sleep_main=/etc/elogind/sleep.conf ;;
        *)          return 1 ;;
    esac
    for kv in "${SLEEP_KEYS[@]}"; do
        [[ "$(ini_value "$sleep_main" "${kv%%=*}")" == no ]] || return 1
    done
}
check_lid() {
    is_laptop || return 2
    local m k
    m="$(logind_main)"
    [[ -n "$m" ]] || return 1    # no logind: nothing ignores the lid for us
    for k in HandleLidSwitch HandleLidSwitchExternalPower HandleLidSwitchDocked; do
        [[ "$(ini_value "$m" "$k")" == ignore ]] || return 1
    done
}
check_idle() {
    local v m
    m="$(logind_main)"
    [[ -n "$m" ]] || return 2    # no logind: no idle action to turn off
    v="$(ini_value "$m" IdleAction)"
    [[ -z "$v" || "$v" == ignore ]]
}
dm_enabled() {   # sysVinit: is there a start link in a multi-user runlevel?
    local l
    for l in "$ROOT"/etc/rc[2345].d/S*"$1"; do [[ -e "$l" || -L "$l" ]] && return 0; done
    return 1
}
check_headless() {
    # A desktop that logs in by itself is kept on purpose (§5): n/a, not FAIL.
    if [[ -n "$(autologin_file)" ]]; then return 2; fi
    if [[ "$INIT" == systemd ]]; then
        [[ "$(systemctl get-default 2>/dev/null)" == multi-user.target ]]
    else
        local dm; dm="$(display_manager)"
        [[ -n "$dm" ]] || return 0
        if dm_enabled "$dm"; then return 1; fi
    fi
}
check_time() {
    if [[ "$INIT" == systemd ]] && has_cmd timedatectl; then
        [[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" == yes ]]
    elif has_cmd chronyc; then
        chronyc tracking 2>/dev/null | grep '^Leap status *: Normal' >/dev/null
    else
        pgrep -x ntpd >/dev/null || pgrep -x openntpd >/dev/null
    fi
}
check_mdns() { has_pkg avahi-daemon && svc_active avahi-daemon; }
check_ssh() {
    has_pkg openssh-server || return 1
    svc_active ssh && return 0
    # Socket-started sshd: ssh.service runs only once someone connects. But a
    # failed ssh.service behind the socket means the next login fails.
    [[ "$INIT" == systemd ]] || return 1
    systemctl is-failed --quiet ssh 2>/dev/null && return 1
    systemctl is-active --quiet ssh.socket 2>/dev/null
}
# Never 'big-producer | grep -q' here: grep -q exits at the first match, the
# producer dies of SIGPIPE, and pipefail turns that into a failed check.
# apt-config dump is big enough to hit it (tc-vmh-01, 2026-12-17). Capture first.
check_ssh_passwd() { local t; t="$(sshd_T || true)"; grep -qx 'passwordauthentication no' <<<"$t"; }
check_ssh_root() { local t; t="$(sshd_T || true)"; grep -qx 'permitrootlogin no' <<<"$t"; }
check_ssh_keepalive() { local t; t="$(sshd_T || true)"; awk '$1 == "clientaliveinterval" { f = ($2 + 0 > 0) } END { exit !f }' <<<"$t"; }
apt_unattended_on() { local t; t="$(apt-config dump 2>/dev/null || true)"; grep -qF 'APT::Periodic::Unattended-Upgrade "1";' <<<"$t"; }
check_updates() {
    has_pkg unattended-upgrades || return 1
    apt_unattended_on || return 1
    # Without systemd, apt's daily run comes from cron (/etc/cron.daily/apt-compat).
    [[ "$INIT" == systemd ]] || { has_pkg cron && pgrep -x cron >/dev/null; }
}
# The sources unattended-upgrades may upgrade from, one a line: its
# Origins-Pattern and Allowed-Origins lists after apt has read every file.
uu_origins() {
    local t
    t="$(apt-config dump 2>/dev/null || true)"
    sed -nE 's/^Unattended-Upgrade::(Origins-Pattern|Allowed-Origins):: "(.*)";$/\2/p' <<<"$t"
}
os_id() { awk -F= '$1 == "ID" { gsub(/"/, "", $2); print $2; exit }' "$ROOT/etc/os-release" 2>/dev/null || true; }
# §7 promises security updates. MX's own origin lists allow every MX repo plus
# Google, Brave, Steam, Dropbox...: tc-vmh-01 upgraded 497 packages on its own,
# wpasupplicant among them, and lost its Wi-Fi (2026-12-18).
check_updates_security() {
    { has_pkg unattended-upgrades && apt_unattended_on; } || return 2
    [[ "$(os_id)" != raspbian ]] || return 2   # Raspbian has no separate security suite
    local o n=0
    while IFS= read -r o; do
        [[ -n "$o" ]] || continue
        n=$((n + 1))
        [[ "${o,,}" == *security* ]] || return 1
    done <<<"$(uu_origins)"
    (( n > 0 ))
}
check_firewall() { has_cmd ufw && as_root ufw status 2>/dev/null | grep '^Status: active' >/dev/null; }
check_wifi() {
    local ifs i
    ifs="$(wifi_ifaces)"
    [[ -n "$ifs" ]] || return 2
    for i in $ifs; do
        iw dev "$i" get power_save 2>/dev/null | grep 'Power save: off' >/dev/null || return 1
    done
}
# Wi-Fi connections §9 looks after: the ones active on a Wi-Fi device, else
# (Wi-Fi down, the case that matters) every saved Wi-Fi connection. A line each.
wifi_cons() {
    has_cmd nmcli || return 0
    local i c line found=false
    for i in $(wifi_ifaces); do
        # -e no: -g escapes ':' and '\' by default (nmcli 1.52), so 'Home:5G' would read 'Home\:5G'
        c="$({ nmcli -e no -g GENERAL.CONNECTION device show "$i" 2>/dev/null || true; } | head -1)"
        if [[ -n "$c" && "$c" != "--" ]]; then printf '%s\n' "$c"; found=true; fi
    done
    $found && return 0
    { nmcli -t -f NAME,TYPE con show 2>/dev/null || true; } | while IFS= read -r line; do
        [[ "${line##*:}" == 802-11-wireless ]] || continue
        line="${line%:*}"; line="${line//\\:/:}"; printf '%s\n' "${line//\\\\/\\}"
    done
    return 0
}
# wifi_con_state CON -> permissions|psk-flags|autoconnect|retries|key-mgmt
# One property a call: asked together, nmcli leaves out the lines of a setting
# the profile doesn't have (an open network has no wireless-security), and the
# fields after it shift. Empty autoconnect means the profile couldn't be read.
wifi_con_state() {
    local f out=()
    for f in connection.permissions 802-11-wireless-security.psk-flags connection.autoconnect \
             connection.autoconnect-retries 802-11-wireless-security.key-mgmt; do
        out+=("$({ nmcli -e no -g "$f" con show "$1" 2>/dev/null || true; } | head -1)")
    done
    (IFS='|'; printf '%s\n' "${out[*]}")
}
# Up with nobody logged in: no user-only permissions, the password kept by
# NetworkManager (psk-flags 0, not a desktop wallet), autoconnect on and
# retried forever. tc-vmh-01 (2026-12-18): a wpasupplicant upgrade dropped
# its user:bill, agent-owned Wi-Fi and nothing brought it back for an hour.
wifi_con_ok() {   # wifi_con_ok STATE
    local perms flags auto retries
    IFS='|' read -r perms flags auto retries _ <<<"$1"
    [[ -z "$perms" && "${flags%% *}" =~ ^0?$ && "$auto" == yes && "$retries" == 0 ]]
}
# Prints the Wi-Fi interfaces systemd-networkd manages (beside NetworkManager,
# two managers fight over them); returns 0 when there is one.
networkd_wifi() {
    has_cmd networkctl || return 1
    local i st rc=1
    for i in $(wifi_ifaces); do
        st="$({ networkctl list --no-legend "$i" 2>/dev/null || true; } | awk '{ print $NF; exit }')"
        if [[ -n "$st" && "$st" != unmanaged ]]; then printf '%s\n' "$i"; rc=0; fi
    done
    return $rc
}
check_wifi_system() {
    [[ -n "$(wifi_ifaces)" ]] && has_cmd nmcli || return 2
    local cons c
    cons="$(wifi_cons)"
    [[ -n "$cons" ]] || return 2
    [[ "$(nmcli radio wifi 2>/dev/null || true)" == enabled ]] || return 1
    while IFS= read -r c; do
        wifi_con_ok "$(wifi_con_state "$c")" || return 1
    done <<<"$cons"
    ! networkd_wifi >/dev/null
}
check_battery() {
    is_laptop || return 2
    local files f
    files="$(battery_files)"
    [[ -n "$files" ]] || return 2
    while read -r f; do (( $(cat "$f") <= 10#$CHARGE )) || return 1; done <<<"$files"
}
check_pi() {
    is_pi || return 2
    has_cmd vcgencmd || return 1
    [[ "$(vcgencmd get_throttled 2>/dev/null)" == throttled=0x0 ]]
}
check_logs() {
    if [[ "$INIT" == systemd ]]; then
        [[ -d "$ROOT/var/log/journal" ]]
    else
        has_pkg rsyslog && pgrep -x rsyslogd >/dev/null
    fi
}
have_watchdog() { compgen -G "$ROOT/dev/watchdog*" >/dev/null; }
check_watchdog() {
    have_watchdog || return 2
    if [[ "$INIT" == systemd ]]; then
        local v; v="$(systemctl show -p RuntimeWatchdogUSec --value 2>/dev/null)"
        [[ -n "$v" && "$v" != 0 && "$v" != infinity ]] && return 0
        # Written but not live yet: systemd reads it at boot.
        [[ -f "$ROOT/etc/systemd/system.conf.d/10-watchdog.conf" ]] && return 3
        return 1
    else
        pgrep -x watchdog >/dev/null
    fi
}
check_reboot() { [[ ! -e "$ROOT/var/run/reboot-required" ]]; }

FAILS=0
PENDS=0
report() {   # report LABEL check_fn
    local rc=0
    "$2" || rc=$?
    case $rc in
        0) printf '%sOK%s    %s\n' "$C_GRN" "$C_OFF" "$1" ;;
        2) printf '%sn/a%s   %s\n' "$C_DIM" "$C_OFF" "$1" ;;
        3) printf '%sPEND%s  %s (set; takes effect at next boot)\n' "$C_YEL" "$C_OFF" "$1"; PENDS=$((PENDS + 1)) ;;
        *) printf '%sFAIL%s  %s\n' "$C_RED" "$C_OFF" "$1"; FAILS=$((FAILS + 1)) ;;
    esac
}

do_check() {
    local hw="desktop"
    is_laptop && hw="laptop"
    is_pi && hw="Raspberry Pi"
    info "${C_BLD}$(hostname 2>/dev/null || echo '?')${C_OFF}: $hw, init: $INIT"
    [[ "$INIT" != other ]] || warn "Unknown init system: checks assume sysVinit + elogind"
    report "sleep blocked (§4)"              check_sleep
    report "lid ignored (§4, laptop)"        check_lid
    report "idle action off (§4)"            check_idle
    report "boots headless (§5)"             check_headless
    report "time synchronized (§2)"          check_time
    report "mDNS name .local (§2)"           check_mdns
    report "ssh server running (§6)"         check_ssh
    report "ssh password login off (§6)"     check_ssh_passwd
    report "ssh root login off (§6)"         check_ssh_root
    report "ssh keepalive on (§6)"           check_ssh_keepalive
    report "unattended upgrades on (§7)"     check_updates
    report "updates security-only (§7)"      check_updates_security
    report "firewall active (§8)"            check_firewall
    report "wifi power save off (§9)"        check_wifi
    report "wifi up with nobody logged in (§9)" check_wifi_system
    report "battery charge capped (§11)"     check_battery
    report "pi not throttled (§12)"          check_pi
    report "logs kept across reboots (§13)"  check_logs
    report "watchdog armed (§13)"            check_watchdog
    report "no reboot pending"               check_reboot
    info ""
    info "Not checkable from here: power-on after a power cut (§10, a BIOS setting)."
    info "Prove it: pull the plug, plug it back in, then ssh in without touching the box."
    if (( PENDS )); then info "$PENDS item(s) PEND: reboot when it suits you, then --check again."; fi
    if (( FAILS )); then
        info "$FAILS item(s) FAIL. Fix them: $PROG --apply   (preview: $PROG --apply -n)"
        return 1
    fi
    info "All checks pass."
}

# ----------------------------------------------------------------- steps ----
REBOOT_FOR=()
want_step() {
    if [[ -n "$ONLY" ]]; then in_list "$1" "$ONLY"; return; fi
    [[ -z "$SKIP" ]] || ! in_list "$1" "$SKIP"
}

step_hostname() {
    title "Hostname (§2)"
    [[ -n "$HOSTNAME_NEW" ]] || { info "Skipped: no --hostname given."; return 0; }
    local cur hosts
    cur="$(cat "$ROOT/etc/hostname" 2>/dev/null || true)"
    hosts="$(cat "$ROOT/etc/hosts" 2>/dev/null || true)"
    if [[ "$cur" == "$HOSTNAME_NEW" ]] && grep -qE "^127\.0\.1\.1[[:space:]]+$HOSTNAME_NEW\$" <<<"$hosts"; then
        ok "Hostname is already $HOSTNAME_NEW"; return 0
    fi
    info "Hostname: '${cur:-?}' -> '$HOSTNAME_NEW', with a 127.0.1.1 line in /etc/hosts."
    confirm "Set the hostname?" || { info "Skipped."; return 0; }
    printf '%s\n' "$HOSTNAME_NEW" | write_file /etc/hostname
    if grep -q '^127\.0\.1\.1' <<<"$hosts"; then
        # shellcheck disable=SC2001  # a regex on a line start, not a plain substitution
        sed "s/^127\.0\.1\.1.*/127.0.1.1\t$HOSTNAME_NEW/" <<<"$hosts" | write_file /etc/hosts
    else
        printf '%s\n127.0.1.1\t%s\n' "$hosts" "$HOSTNAME_NEW" | write_file /etc/hosts
    fi
    if [[ "$INIT" == systemd ]]; then
        run hostnamectl set-hostname "$HOSTNAME_NEW"
    else
        run hostname "$HOSTNAME_NEW"
    fi
    ok "Hostname set. Other machines reach it as $HOSTNAME_NEW.local once mDNS is on."
}

step_time() {
    title "Clock (§2)"
    if [[ -n "$TIMEZONE" ]]; then
        local curtz
        curtz="$(readlink "$ROOT/etc/localtime" 2>/dev/null || true)"
        if [[ "$curtz" == */zoneinfo/"$TIMEZONE" ]]; then
            ok "Time zone is already $TIMEZONE"
        elif confirm "Set the time zone to $TIMEZONE?"; then
            record_original /etc/localtime
            record_original /etc/timezone
            if [[ "$INIT" == systemd ]]; then
                run timedatectl set-timezone "$TIMEZONE"
            else
                run ln -sfn "/usr/share/zoneinfo/$TIMEZONE" "$ROOT/etc/localtime"
                printf '%s\n' "$TIMEZONE" | write_file /etc/timezone
            fi
        fi
    fi
    if check_time; then ok "Clock is synchronized"; return 0; fi
    if has_pkg chrony || has_pkg ntpsec || has_pkg ntp || has_pkg openntpd; then
        warn "An NTP daemon is installed but the clock isn't synchronized: give it a minute, or check its service."
        return 0
    fi
    if [[ "$INIT" == systemd ]]; then
        info "Clock isn't synchronized. Plan: install systemd-timesyncd if missing, turn NTP on."
        confirm "Turn on network time?" || { info "Skipped."; return 0; }
        pkg_install systemd-timesyncd
        run timedatectl set-ntp true
        manifest_add "ntp-enabled"
    else
        info "No NTP daemon. Plan: install chrony (it ships a sysVinit script) and start it."
        confirm "Install chrony?" || { info "Skipped."; return 0; }
        pkg_install chrony
        svc_enable_now chrony
    fi
    ok "Network time on. The first sync can take a minute."
}

step_mdns() {
    title "mDNS: reach it as NAME.local (§2)"
    if check_mdns; then ok "avahi-daemon is running"; return 0; fi
    info "Plan: install and start avahi-daemon. Clients need libnss-mdns to resolve .local."
    confirm "Install avahi-daemon?" || { info "Skipped."; return 0; }
    pkg_install avahi-daemon
    svc_enable_now avahi-daemon
    ok "mDNS on"
}

step_address() {
    title "Fixed address (§3)"
    local dev mac
    dev="$(default_dev)"
    if [[ -z "$STATIC" ]]; then
        if [[ -n "$dev" ]]; then
            mac="$(cat "$ROOT/sys/class/net/$dev/address" 2>/dev/null || echo '?')"
            info "No --static given. Preferred: a DHCP reservation on the router for"
            info "  $dev  MAC $mac"
        else
            warn "No default route: no network to reserve an address on."
        fi
        return 0
    fi
    has_cmd nmcli || die "--static needs NetworkManager (nmcli)"
    if [[ -n "$(ssh_client_ip || true)" ]] && ! $FORCE; then
        warn "Refused: you're connected over SSH, and changing the address drops this session."
        warn "Run '--only address' from the console, or add --force and reconnect to ${STATIC%/*}."
        return 0
    fi
    local con prev
    con="${CON:-$(nm_con_of_default)}"
    [[ -n "$con" ]] || die "Can't tell which connection to change; pass --con NAME (see: nmcli con show)"
    nmcli con show "$con" >/dev/null 2>&1 || die "No NetworkManager connection '$con' (see: nmcli con show)"
    prev="$(nmcli -g ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns con show "$con" 2>/dev/null | paste -sd'|')"
    if [[ "$prev" == "manual|$STATIC|$GATEWAY|$DNS" ]]; then ok "'$con' already has $STATIC"; return 0; fi
    info "Connection '$con': ${prev:-?} -> manual $STATIC, gateway $GATEWAY, DNS $DNS"
    info "Pick an address OUTSIDE the router's DHCP pool."
    confirm "Set the fixed address?" || { info "Skipped."; return 0; }
    manifest_add "nm-ipv4 $con|$prev"
    run nmcli con mod "$con" ipv4.method manual ipv4.addresses "$STATIC" \
        ipv4.gateway "$GATEWAY" ipv4.dns "${DNS//,/ }"
    run nmcli con up "$con"
    ok "Address set to $STATIC"
}

step_sleep() {
    title "Never sleep (§4)"
    local need=false rc=0 DECLINED=false
    check_sleep || need=true
    check_lid || rc=$?
    (( rc == 1 )) && need=true
    check_idle || need=true
    local f
    # acpid can suspend on the lid by itself, bypassing (e)logind: report it.
    for f in "$ROOT"/etc/acpi/events/*; do
        [[ -f "$f" ]] && grep -qi 'lid' "$f" && grep -qiE 'suspend|pm-' "$f" \
            && warn "acpid suspends on lid close by itself: ${f#"$ROOT"}. Comment out its action= line."
    done
    local kind
    kind="$(logind_kind)"
    if [[ "$kind" == none ]]; then
        warn "No logind (neither systemd-logind nor elogind): nothing here can block sleep;"
        warn "lid and power events go to acpid or the desktop. Install elogind, or boot with"
        warn "systemd (MX: the GRUB menu or MX Boot Options)."
        return 0
    fi
    if ! $need; then
        ok "Sleep, lid and idle already handled"
    else
        case "$kind" in
            systemd)
                info "Plan: mask ${SLEEP_TARGETS[*]},"
                info "      and write $LOGIND_SYSTEMD (lid, sleep keys and idle ignored)." ;;
            standalone)
                if pgrep -x systemd-logind >/dev/null; then
                    info "sysVinit with systemd-logind running on its own (as on MX 23)."
                else
                    info "sysVinit with systemd-logind installed but not running: these apply once it starts."
                fi
                info "Plan: write $SLEEP_SYSTEMD (refuse every sleep)"
                info "      and $LOGIND_SYSTEMD (lid, sleep keys and idle ignored)." ;;
            elogind)
                info "Plan: write $SLEEP_ELOGIND (refuse every sleep)"
                info "      and $LOGIND_ELOGIND (lid, sleep keys and idle ignored)." ;;
        esac
        if confirm "Block sleep?"; then
            case "$kind" in
                systemd)    sleep_systemd ;;
                standalone) sleep_dropins "$SLEEP_SYSTEMD" "$LOGIND_SYSTEMD" ;;
                elogind)    sleep_dropins "$SLEEP_ELOGIND" "$LOGIND_ELOGIND" ;;
            esac
            ok "Sleep blocked"
        else
            DECLINED=true
            info "Skipped."
        fi
    fi
    # Xfce's power manager can keep the lid for itself; hand it back to (e)logind.
    # Only after a yes above (need is still true), and only when it's set otherwise.
    if $need && ! $DECLINED && is_laptop && (( EUID != 0 )) && has_cmd xfconf-query && [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]] \
        && [[ "$(xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/logind-handle-lid-switch 2>/dev/null)" != true ]]; then
        if $DRY_RUN; then
            printf '%s+ xfconf-query -c xfce4-power-manager ... logind-handle-lid-switch true%s\n' "$C_BLD" "$C_OFF"
        else
            xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/logind-handle-lid-switch \
                -n -t bool -s true 2>/dev/null && info "Xfce power manager: lid handed to logind."
        fi
    fi
    return 0
}

sleep_systemd() {
    local t masked=()
    for t in "${SLEEP_TARGETS[@]}"; do
        [[ "$(systemctl is-enabled "$t" 2>/dev/null)" == masked ]] || masked+=("$t")
    done
    if (( ${#masked[@]} )); then
        run systemctl mask "${masked[@]}"
        manifest_add "unmask ${masked[*]}"
    fi
    CHANGED=false
    { echo "$MARK (§4)"; echo "[Login]"; printf '%s\n' "${LOGIND_KEYS[@]}"; } | write_file "$LOGIND_SYSTEMD"
    if $CHANGED; then
        # systemd 25x reloads logind in place; older ones refuse, and it applies at boot.
        if ! run systemctl reload systemd-logind 2>/dev/null; then
            warn "logind didn't reload: the lid setting applies at next boot"
            REBOOT_FOR+=("logind settings")
        fi
    fi
}

# sysVinit: no targets to mask, so logind itself must refuse sleep. Used for
# elogind and for a standalone systemd-logind alike: same keys, other folders.
sleep_dropins() {
    CHANGED=false
    { echo "$MARK (§4)"; echo "[Sleep]"; printf '%s\n' "${SLEEP_KEYS[@]}"; } | write_file "$1"
    { echo "$MARK (§4)"; echo "[Login]"; printf '%s\n' "${LOGIND_KEYS[@]}"; } | write_file "$2"
    $CHANGED || return 0
    # SIGHUP re-reads the config. Never restart logind: that ends every session.
    local name
    name="$(logind_daemon)"
    if [[ -n "$name" ]]; then
        run pkill -HUP -x "$name" || true
    else
        warn "logind isn't running: the settings apply when it starts (next boot)"
        REBOOT_FOR+=("logind settings")
    fi
}

# Autologin set up in a display manager means someone wants this desktop up
# unattended (a kiosk, a game box): booting headless would take it away.
autologin_file() {
    local f
    for f in "$ROOT"/etc/sddm.conf "$ROOT"/etc/sddm.conf.d/*.conf \
             "$ROOT"/etc/lightdm/lightdm.conf "$ROOT"/etc/lightdm/lightdm.conf.d/*.conf \
             "$ROOT"/etc/gdm3/daemon.conf "$ROOT"/etc/gdm3/custom.conf; do
        [[ -f "$f" ]] || continue
        if grep -qE '^[[:space:]]*(autologin-user[[:space:]]*=[[:space:]]*[^[:space:]]|AutomaticLoginEnable[[:space:]]*=[[:space:]]*[Tt]rue)' "$f" \
            || awk '/^\[/{s=$0} s=="[Autologin]" && /^[[:space:]]*User[[:space:]]*=[[:space:]]*[^[:space:]]/{f=1} END{exit !f}' "$f"; then
            echo "${f#"$ROOT"}"; return 0
        fi
    done
    return 0
}

step_headless() {
    title "Boot without a desktop (§5)"
    local auto
    auto="$(autologin_file)"
    if [[ -n "$auto" ]] && ! check_headless && ! $FORCE; then
        warn "Skipped: $auto logs a user in automatically, so this desktop is meant to run unattended."
        warn "Booting headless would stop it. Remove the autologin, or add --force, to boot headless."
        return 0
    fi
    if check_headless; then
        ok "Already boots to a text console"
    elif [[ "$INIT" == systemd ]]; then
        local cur
        cur="$(systemctl get-default 2>/dev/null || echo graphical.target)"
        info "Plan: default target $cur -> multi-user.target. The desktop stays installed;"
        info "      'sudo systemctl isolate graphical.target' starts it once."
        if confirm "Boot headless from the next boot?"; then
            manifest_add "default-target $cur"
            run systemctl set-default multi-user.target
            REBOOT_FOR+=("headless boot")
        fi
    else
        local dm
        dm="$(display_manager)"
        info "Plan: stop $dm (the display manager) starting at boot. The desktop stays"
        info "      installed; 'sudo service $dm start' starts it once."
        if confirm "Boot headless from the next boot?"; then
            manifest_add "dm-disabled $dm"
            run update-rc.d "$dm" disable
            REBOOT_FOR+=("headless boot")
        fi
    fi
    [[ -n "$CONSOLE_BLANK" ]] || return 0
    if is_pi; then
        local line
        line="$(cat "$ROOT/boot/firmware/cmdline.txt" 2>/dev/null || true)"
        [[ -n "$line" ]] || { warn "No /boot/firmware/cmdline.txt: set consoleblank= by hand"; return 0; }
        if [[ " $line " == *" consoleblank=$CONSOLE_BLANK "* ]]; then ok "consoleblank=$CONSOLE_BLANK already set"; return 0; fi
        confirm "Blank the console after $CONSOLE_BLANK s?" || return 0
        line="$(sed -E 's/ ?consoleblank=[0-9]+//g' <<<"$line") consoleblank=$CONSOLE_BLANK"
        printf '%s\n' "$line" | write_file /boot/firmware/cmdline.txt
    else
        local g=/etc/default/grub cur
        [[ -f "$ROOT$g" ]] || { warn "No $g: set consoleblank= by hand"; return 0; }
        cur="$(sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"$/\1/p' "$ROOT$g" | tail -1)"
        if [[ " $cur " == *" consoleblank=$CONSOLE_BLANK "* ]]; then ok "consoleblank=$CONSOLE_BLANK already set"; return 0; fi
        confirm "Blank the console after $CONSOLE_BLANK s (edits $g)?" || return 0
        cur="$(sed -E 's/ ?consoleblank=[0-9]+//g; s/^ //' <<<"$cur")"
        cur="${cur:+$cur }consoleblank=$CONSOLE_BLANK"
        set_keys "$g" = "GRUB_CMDLINE_LINUX_DEFAULT=\"$cur\"" | write_file "$g"
        run update-grub
    fi
    REBOOT_FOR+=("console blanking")
}

SSH_DIRTY=false   # set when an sshd change waits to be applied (step_ssh applies it once)
SSH_KEEPALIVE=/etc/ssh/sshd_config.d/10-server-keepalive.conf
SSH_HARDEN=/etc/ssh/sshd_config.d/10-keys-only.conf   # the file ssh-add-host.sh --harden writes
# sshd keeps the FIRST value it reads, so 10- beats later drop-ins such as 50-cloud-init.conf.

# If sshd won't accept the new file, take it back out before anything reloads.
sshd_validate_or_revert() {
    $DRY_RUN && return 0
    as_root "$(sshd_bin)" -t && return 0
    as_root rm -f "$ROOT$1"
    die "sshd rejected the new config: $1 removed again, ssh left as it was" 1
}

# Make sshd take a new config, and prove it's still up afterwards.
# On systemd, never reload ssh. An sshd that ssh.socket started inherits the
# socket's port-22 fd. A reload (SIGHUP) makes sshd re-exec, the re-exec loses
# that fd, and sshd exits with "fatal: Cannot bind any address". Exit 255 is
# in RestartPreventExitStatus, so systemd leaves it dead. This is Debian bug
# #1128329. It hits even after ssh.socket is disabled, until sshd is restarted
# without the socket. tc-vmh-01 (2026-12-17) died this way twice, and a reload
# survived there once sshd bound port 22 itself. We can't cheaply tell which
# kind of sshd is running, so we always restart: KillMode=process keeps open
# sessions. sysVinit keeps the reload.
# Returns 1, after printing how to recover, if sshd ended up down.
ssh_apply_config() {
    if [[ "$INIT" == systemd ]]; then
        run systemctl restart ssh || true
    else
        svc_reload ssh || true
    fi
    $DRY_RUN && return 0
    # A reload only signals sshd; give its re-exec time to fail before looking.
    [[ -n "$ROOT" ]] || sleep 2
    # Both paths must leave ssh.service itself running: a restart starts it,
    # a reload keeps it. A listening socket in front of a failed service is not up.
    if svc_active ssh; then return 0; fi
    warn "sshd is NOT running. KEEP THIS SESSION OPEN. Bring it back with:"
    if [[ "$INIT" == systemd ]]; then
        warn "  sudo systemctl reset-failed ssh && sudo systemctl start ssh"
        warn "  If that says 'Cannot bind any address': sudo systemctl restart ssh.socket"
        warn "  Why it died: sudo journalctl -u ssh -n 20"
    else
        warn "  sudo service ssh restart"
    fi
    return 1
}

ssh_user() { echo "${SSH_USER:-${SUDO_USER:-${USER:-}}}"; }

has_authorized_key() {
    local u home f
    u="$(ssh_user)"
    [[ -n "$u" && "$u" != root ]] || return 1
    home="$(getent passwd "$u" | cut -d: -f6)"
    [[ -n "$home" ]] || return 1
    for f in "$ROOT$home/.ssh/authorized_keys" "$ROOT$home/.ssh/authorized_keys2"; do
        as_root grep -qE '(^|[[:space:]])(ssh-(ed25519|rsa|dss)|ecdsa-sha2-[a-z0-9-]+|sk-[a-z0-9@.-]+) ' "$f" 2>/dev/null \
            && return 0
    done
    return 1
}

# Machines cloned from one image share its host keys. Replace them; the old
# ones are kept, so --undo can put them back.
new_host_keys() {
    local f t
    warn "New host keys: every client that knew this machine will warn that its key changed."
    warn "Open sessions stay up. On each client, once: ssh-keygen -R <host>, then reconnect."
    confirm "Replace the SSH host keys?" || { info "Skipped."; return 0; }
    for f in "$ROOT"/etc/ssh/ssh_host_*; do
        [[ -e "$f" ]] && record_original "${f#"$ROOT"}"
    done
    for t in rsa ecdsa ed25519; do   # the set ssh-keygen -A makes
        record_original "/etc/ssh/ssh_host_${t}_key"
        record_original "/etc/ssh/ssh_host_${t}_key.pub"
    done
    if $DRY_RUN; then
        printf '%s+ rm -f /etc/ssh/ssh_host_*%s\n' "$C_BLD" "$C_OFF"
    else
        log "run: rm -f /etc/ssh/ssh_host_*"
        as_root rm -f "$ROOT"/etc/ssh/ssh_host_*
    fi
    run ssh-keygen -A
    if ! $DRY_RUN && ! as_root "$(sshd_bin)" -t; then
        die "sshd rejects the new keys. Don't close this session: $PROG --undo puts the old ones back" 1
    fi
    SSH_DIRTY=true
    if ! $DRY_RUN; then
        info "New fingerprints (compare on first connect):"
        for f in "$ROOT"/etc/ssh/ssh_host_*_key.pub; do
            [[ -e "$f" ]] && ssh-keygen -lf "$f"
        done
    fi
    ok "Host keys replaced"
}

step_ssh() {
    title "SSH server (§6)"
    if check_ssh; then
        ok "sshd is running"
    else
        info "Plan: install openssh-server, start it now and at every boot."
        confirm "Set up the SSH server?" || { info "Skipped, and the SSH settings below with it."; return 0; }
        pkg_install openssh-server
        svc_enable_now ssh
    fi
    if ! $DRY_RUN && ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$ROOT/etc/ssh/sshd_config" 2>/dev/null; then
        warn "/etc/ssh/sshd_config doesn't include sshd_config.d/*.conf: keepalive and hardening skipped."
        return 0
    fi
    # Keepalive: an idle session over Wi-Fi, NAT or VPN stays up, and a dead one is cleared.
    CHANGED=false
    printf '%s (§6)\nClientAliveInterval 30\nClientAliveCountMax 6\n' "$MARK" | write_file "$SSH_KEEPALIVE"
    if $CHANGED; then
        sshd_validate_or_revert "$SSH_KEEPALIVE"
        SSH_DIRTY=true
        ok "Server keepalive on (every 30 s)"
    fi
    if $HARDEN; then
        if check_ssh_passwd && check_ssh_root; then
            ok "Password and root login already off"
        elif ! has_authorized_key && ! $FORCE; then
            warn "--harden-ssh refused: '$(ssh_user)' has no key in ~/.ssh/authorized_keys here."
            warn "Set up key login first (ssh-add-host.sh on your workstation), or name the account with --ssh-user."
        else
            warn "This turns off password login for EVERY account. Keep this session open and"
            warn "test 'ssh <host>' from your workstation in a second window before closing it."
            if confirm "Turn off password and root login?"; then
                CHANGED=false
                printf '%s --harden-ssh (§6)\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin no\n' "$MARK" \
                    | write_file "$SSH_HARDEN"
                if $CHANGED; then
                    sshd_validate_or_revert "$SSH_HARDEN"
                    SSH_DIRTY=true
                fi
                ok "Key login only. To undo at the console: sudo rm $SSH_HARDEN, then reload ssh."
            fi
        fi
    elif ! check_ssh_passwd; then
        info "Password login is still on. Once key login works: $PROG --apply --only ssh --harden-ssh"
    fi
    if $NEW_HOST_KEYS; then new_host_keys; fi
    # One reload or restart for every sshd change above, not one each: systemd
    # refuses a unit started more than 5 times in 10 s.
    if $SSH_DIRTY; then
        ssh_apply_config || exit 1
        ok "sshd took the new settings and is running"
    fi
    $FAIL2BAN || return 0
    local jail=/etc/fail2ban/jail.d/10-sshd-server.local
    info "Plan: install fail2ban with an sshd jail."
    confirm "Install fail2ban?" || { info "Skipped."; return 0; }
    if [[ "$INIT" == systemd ]]; then
        # Debian 12+ logs to the journal, not /var/log/auth.log.
        pkg_install fail2ban python3-systemd
        printf '%s (§6)\n[sshd]\nenabled = true\nbackend = systemd\n' "$MARK" | write_file "$jail"
    else
        pkg_install fail2ban rsyslog
        printf '%s (§6)\n[sshd]\nenabled = true\nbackend = auto\nlogpath = /var/log/auth.log\n' "$MARK" | write_file "$jail"
    fi
    svc_enable_now fail2ban
    svc_restart fail2ban
    $DRY_RUN || as_root fail2ban-client status sshd >/dev/null 2>&1 \
        || warn "fail2ban's sshd jail didn't load: sudo fail2ban-client status sshd"
    return 0
}

APT_PERIODIC=/etc/apt/apt.conf.d/99desktop-to-server-periodic
UU_ORIGINS=/etc/apt/apt.conf.d/99desktop-to-server-origins

step_updates() {
    title "Security updates without you (§7)"
    local sec=0
    check_updates_security || sec=$?
    if check_updates && (( sec != 1 )); then ok "unattended-upgrades is on, security updates only"; return 0; fi
    info "Plan: install unattended-upgrades: security updates daily, never an automatic reboot."
    info "      Only Debian's security repo: everything else (MX lists add MX, Google, Brave,"
    info "      Steam...) waits for you to run 'apt upgrade', so no surprise upgrades."
    [[ "$INIT" == systemd ]] || info "      Without systemd the daily run comes from cron, so cron is set up too."
    confirm "Turn on automatic security updates?" || { info "Skipped."; return 0; }
    pkg_install unattended-upgrades apt-listchanges
    if [[ "$INIT" != systemd ]]; then pkg_install cron; svc_enable_now cron; fi
    # apt reads apt.conf.d in name order and the last value wins. MX ships
    # 02periodic and 51unattended-upgrades-config with Unattended-Upgrade "0",
    # which beat Debian's usual 20auto-upgrades (seen on tc-vmh-01, 2026-12-17).
    printf '%s (§7)\nAPT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' "$MARK" \
        | write_file "$APT_PERIODIC"
    printf '%s (§7)\nUnattended-Upgrade::Automatic-Reboot "false";\nUnattended-Upgrade::Remove-Unused-Kernel-Packages "true";\n' "$MARK" \
        | write_file /etc/apt/apt.conf.d/52unattended-upgrades-local
    # Origin lists add up across files; #clear is the only way to empty one
    # (apt.conf(5)). MX rewrites its 51unattended-upgrades-*origins files on
    # updates, so ours sorts after them instead of editing them.
    if [[ "$(os_id)" != raspbian ]]; then
        { printf '%s (§7): security updates only\n' "$MARK"
          # shellcheck disable=SC2016  # ${distro_codename} is for unattended-upgrades to expand
          printf '%s\n' '#clear Unattended-Upgrade::Origins-Pattern;' '#clear Unattended-Upgrade::Allowed-Origins;' \
              'Unattended-Upgrade::Origins-Pattern {' \
              '    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";' \
              '    "origin=Debian,codename=${distro_codename},label=Debian-Security";' '};'
        } | write_file "$UU_ORIGINS"
    fi
    if ! $DRY_RUN && ! apt_unattended_on; then
        warn "Written, but apt still reads Unattended-Upgrade as off: a file in /etc/apt/apt.conf.d sorting after"
        warn "${APT_PERIODIC##*/} overrides it. Find it: grep -l 'Unattended-Upgrade \"0\"' /etc/apt/apt.conf.d/*"
        return 0
    fi
    sec=0
    $DRY_RUN || check_updates_security || sec=$?
    if (( sec == 1 )); then
        warn "Written, but apt still allows non-security sources: $(uu_origins | grep -vi security | paste -sd' ')"
        warn "A file in /etc/apt/apt.conf.d sorting after ${UU_ORIGINS##*/} adds them back."
        return 0
    fi
    ok "Security updates on. When one needs a reboot, /var/run/reboot-required appears."
}

step_firewall() {
    title "Firewall (§8)"
    local lan port client
    lan="${LAN:-$(lan_of_default)}"
    [[ -n "$lan" ]] || { warn "Can't find your LAN from the default route: pass --lan 192.168.1.0/24"; return 0; }
    port="$(sshd_port)"
    if check_firewall && as_root ufw status 2>/dev/null | grep -E "^$port/tcp +ALLOW +$lan" >/dev/null; then
        ok "ufw active, SSH allowed from $lan"; return 0
    fi
    # Someone already runs ufw with SSH open to everyone: their call, not ours.
    # Narrowing it could cut off Tailscale, VPN or other-subnet logins.
    if check_firewall && as_root ufw status 2>/dev/null | grep -E "^$port(/tcp)? +ALLOW( IN)? +Anywhere" >/dev/null; then
        ok "ufw is already active and allows SSH (port $port) from anywhere; left as it is."
        info "Narrow it to $lan yourself if you want to: keep a rule for every way you log in (Tailscale, VPN)."
        return 0
    fi
    local ts=false
    [[ -d "$ROOT/sys/class/net/tailscale0" ]] && ts=true
    client="$(ssh_client_ip || true)"
    if $ts && [[ -n "$client" ]] && valid_ipv4 "$client" && ip_in_cidr "$client" 100.64.0.0/10; then
        client=""   # a Tailscale login: covered by the tailscale0 rule below
    fi
    if [[ -n "$client" ]] && ! $FORCE; then
        if ! valid_ipv4 "$client"; then
            warn "Refused: your SSH session comes from $client (IPv6) and the rule is IPv4 only."
            warn "Run it from the console, or over IPv4 from inside $lan."
            return 0
        fi
        if ! ip_in_cidr "$client" "$lan"; then
            warn "Refused: your SSH session comes from $client, outside $lan; ufw would cut it off."
            warn "Pass --lan with a network that holds $client, or run it from the console."
            return 0
        fi
    fi
    info "Plan: install ufw; deny inbound, allow outbound; allow SSH (tcp/$port) from $lan; enable."
    $ts && info "      Tailscale is here: SSH in on tailscale0 is allowed too."
    confirm "Turn on the firewall?" || { info "Skipped."; return 0; }
    pkg_install ufw
    local was_active=false
    check_firewall && was_active=true
    record_original /etc/default/ufw   # 'ufw default' writes its policies here
    run ufw default deny incoming
    run ufw default allow outgoing
    run ufw allow from "$lan" to any port "$port" proto tcp comment 'ssh (desktop-to-server)'
    manifest_add "ufw-rule allow from $lan to any port $port proto tcp"
    if $ts; then
        run ufw allow in on tailscale0 to any port "$port" proto tcp comment 'ssh over tailscale (desktop-to-server)'
        manifest_add "ufw-rule allow in on tailscale0 to any port $port proto tcp"
    fi
    if ! $was_active; then
        run ufw --force enable
        manifest_add "ufw-enabled"
    fi
    ok "Firewall on. Open each new service the same way: sudo ufw allow from $lan to any port N proto tcp"
    if has_cmd docker; then
        warn "Docker is installed and bypasses ufw: publish ports to an address, e.g. -p 127.0.0.1:8080:8080."
    fi
}

step_wifi() {
    title "Wi-Fi (§9)"
    wifi_powersave
    wifi_system
}

wifi_powersave() {
    local ifs i drv nm=true tlp_file=/etc/tlp.d/90-server-wifi.conf
    local nm_file=/etc/NetworkManager/conf.d/99-wifi-powersave-off.conf
    ifs="$(wifi_ifaces)"
    [[ -n "$ifs" ]] || { info "No Wi-Fi interface."; return 0; }
    [[ -d "$ROOT/etc/NetworkManager" ]] || nm=false
    if check_wifi && { ! $nm || [[ -f "$ROOT$nm_file" ]]; } && { ! has_cmd tlp || [[ -f "$ROOT$tlp_file" ]]; }; then
        ok "Wi-Fi power save off on: ${ifs//$'\n'/ }"; return 0
    fi
    info "Plan: Wi-Fi power save off now (iw) and at every connect (NetworkManager),"
    has_cmd tlp && info "      stop TLP turning it back on when the laptop runs on battery,"
    info "      and the driver's own power saving off where an option is known (next boot)."
    confirm "Turn off Wi-Fi power save?" || { info "Skipped."; return 0; }
    if $nm; then
        printf '%s (§9)\n[connection]\nwifi.powersave = 2\n' "$MARK" | write_file "$nm_file"
    else
        warn "No NetworkManager: only the running setting changes. Turn power save off in your network tool."
    fi
    for i in $ifs; do
        run iw dev "$i" set power_save off || warn "iw couldn't change $i"
        drv="$(iface_driver "$i")"
        CHANGED=false
        case "$drv" in
            iwlwifi)
                printf '%s (§9)\noptions iwlmvm power_scheme=1\n' "$MARK" | write_file /etc/modprobe.d/iwlmvm-power.conf ;;
            rtw88_*|rtw_*)
                printf '%s (§9)\noptions rtw88_core disable_lps_deep=Y\noptions rtw88_pci disable_aspm=Y\n' "$MARK" \
                    | write_file /etc/modprobe.d/rtw88-power.conf ;;
            rtl8821ce|8821ce)
                printf '%s (§9)\noptions 8821ce rtw_power_mgnt=0 rtw_enusbss=0\n' "$MARK" \
                    | write_file /etc/modprobe.d/8821ce-power.conf ;;
            ath10k_pci|brcmfmac|"")
                ;;   # the NetworkManager setting is the whole fix
            *)
                info "$i ($drv): no driver option known; the NetworkManager setting is the fix." ;;
        esac
        if $CHANGED; then REBOOT_FOR+=("Wi-Fi driver option ($drv)"); fi
    done
    if has_cmd tlp; then
        # TLP turns Wi-Fi power save on when on battery, and autosuspends USB (dongles, disks).
        printf '%s (§9)\nWIFI_PWR_ON_AC=off\nWIFI_PWR_ON_BAT=off\nUSB_AUTOSUSPEND=0\n' "$MARK" | write_file "$tlp_file"
        run tlp start >/dev/null || true
    fi
    ok "Wi-Fi power save off"
}

# Wi-Fi that comes up at boot and after any drop, whoever is logged in (a
# desktop, a text console, nobody). 'nmcli con mod' only: it edits the saved
# profile and leaves the live link alone ('device reapply' would apply it), so
# an SSH session over this Wi-Fi stays up.
wifi_system() {
    [[ -n "$(wifi_ifaces)" ]] || return 0
    if ! has_cmd nmcli; then
        warn "No NetworkManager: check your network tool brings Wi-Fi up at boot without a login."
        return 0
    fi
    if [[ "$(nmcli radio wifi 2>/dev/null || true)" != enabled ]]; then
        info "Plan: turn the Wi-Fi radio on (NetworkManager keeps it on across reboots)."
        if confirm "Turn the Wi-Fi radio on?"; then
            manifest_add "nm-radio-wifi off"
            run nmcli radio wifi on
        fi
    fi
    local cons=() c nd
    mapfile -t cons < <(wifi_cons)
    (( ${#cons[@]} )) || info "No saved Wi-Fi connection."
    for c in "${cons[@]}"; do
        [[ -n "$c" ]] && wifi_con_to_system "$c"
    done
    if nd="$(networkd_wifi)"; then
        nd="${nd//$'\n'/ }"
        warn "systemd-networkd manages $nd as well as NetworkManager: they fight over it."
        warn "Find the .network file that matches it (networkctl status $nd) and remove that match,"
        warn "or, if NetworkManager runs everything: systemctl disable --now systemd-networkd"
    fi
    return 0
}

wifi_con_to_system() {
    local con="$1" st perms flags auto retries key psk="" old_flags="" owner
    if [[ "$con" == *"|"* ]]; then   # '|' separates the fields of its undo line
        warn "Wi-Fi '$con' has a '|' in its name; left alone. Rename it (nmcli con mod ... connection.id NEW) and run again."
        return 0
    fi
    st="$(wifi_con_state "$con")"
    if wifi_con_ok "$st"; then ok "Wi-Fi '$con' comes up with nobody logged in"; return 0; fi
    IFS='|' read -r perms flags auto retries key <<<"$st"
    [[ -n "$auto" ]] || { warn "Can't read Wi-Fi connection '$con' (nmcli con show); left alone."; return 0; }
    flags="${flags%% *}"
    owner="${perms#user:}"; owner="${owner%%[:,]*}"
    info "Wi-Fi '$con' leans on a login: users '${perms:-all}', password flags ${flags:-0}, autoconnect ${auto:-?}, retries ${retries:-?}."
    info "Plan: for all users; password kept by NetworkManager (root-only, in"
    info "      /etc/NetworkManager/system-connections) instead of a desktop wallet; autoconnect"
    info "      on, retried forever. The saved profile only: the link stays up, SSH too."
    local args=(connection.permissions "" connection.autoconnect yes connection.autoconnect-retries 0)
    if [[ "$key" =~ ^(wpa-psk|sae)$ && "${flags:-0}" != 0 ]]; then
        args+=(802-11-wireless-security.psk-flags 0)
        old_flags="$flags"
    elif [[ "$key" == wpa-eap* ]]; then
        warn "'$con' logs in with 802.1X: its password stays where it is; store it for all users by hand."
    fi
    confirm "Make Wi-Fi '$con' come up with nobody logged in?" || { info "Skipped."; return 0; }
    if [[ -n "$old_flags" ]]; then
        if $DRY_RUN; then psk="(password)"
        elif ! psk="$(wifi_psk "$con" "$owner")"; then
            warn "No password for '$con', so nothing changed (a half change wouldn't come up either)."
            warn "Run this again while ${owner:-its owner} is logged in to the desktop, or at a terminal to type it."
            return 0
        fi
    fi
    manifest_add "nm-wifi $con|$perms|$old_flags|$auto|$retries"
    nm_mod "$con" "$psk" "${args[@]}" || { warn "nmcli couldn't change '$con'"; return 0; }
    ok "Wi-Fi '$con' now comes up at boot and after a drop, with nobody logged in"
}

# wifi_psk CON OWNER -> the password on stdout, or 1. A password the desktop
# wallet holds only reaches someone in that user's session, so ask as the
# owner first (works while they're logged in); else ask at the terminal.
wifi_psk() {
    local con="$1" owner="${2:-${SUDO_USER:-}}" psk=""
    if [[ -n "$owner" && "$owner" != root ]]; then
        # -e no: plain -g prints 'pa:ss\word' as 'pa\:ss\\word', and that would be stored
        psk="$(as_root runuser -u "$owner" -- nmcli -w 20 -e no -s -g 802-11-wireless-security.psk con show "$con" 2>/dev/null || true)"
        [[ -n "$psk" ]] || psk="$(wifi_psk_kwallet "$con" "$owner")"
    fi
    if [[ -z "$psk" ]] && { [[ -t 0 ]] || [[ -n "$ROOT" && -n "${D2S_PIPE_ANSWERS:-}" ]]; }; then
        IFS= read -r -s -p "Wi-Fi password for '$con' (kept root-only): " psk || psk=""
        printf '\n' >&2
    fi
    [[ ${#psk} -ge 8 && ${#psk} -le 63 ]] || [[ "$psk" =~ ^[0-9A-Fa-f]{64}$ ]] || return 1
    printf '%s' "$psk"
}

# NetworkManager asks KDE's agent only for its own desktop session: from SSH
# or a root unit 'nmcli -s' comes back empty even with the owner logged in
# (tc-vmh-01, 2026-12-18). The agent keeps it in KWallet, readable over the
# owner's session bus while that session runs: {"psk":"..."} under
# "{UUID};802-11-wireless-security" in the "Network Management" folder.
wifi_psk_kwallet() {
    local con="$1" owner="$2" uid uuid v
    has_cmd kwallet-query && has_cmd python3 || return 0
    uid="$({ getent passwd "$owner" || true; } | cut -d: -f3)"
    [[ -n "$uid" && -e "$ROOT/run/user/$uid/bus" ]] || return 0
    uuid="$({ nmcli -e no -g connection.uuid con show "$con" 2>/dev/null || true; } | head -1)"
    [[ -n "$uuid" ]] || return 0
    v="$(as_root runuser -u "$owner" -- env QT_QPA_PLATFORM=offscreen DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
        timeout 20 kwallet-query -r "{$uuid};802-11-wireless-security" -f "Network Management" kdewallet 2>/dev/null || true)"
    [[ -n "$v" ]] || return 0
    python3 -I -c 'import json, sys; print(json.loads(sys.stdin.read()).get("psk", ""))' <<<"$v" 2>/dev/null || true
}

# nm_mod CON PSK ARGS... : nmcli con mod, with the password kept out of the
# log, the transcript, dry-run output and sudo's own log: sudo records its
# command line (COMMAND=...), so the password goes in on stdin and only the
# root shell puts it on nmcli's line, for the moment nmcli runs.
nm_mod() {
    local con="$1" psk="$2"; shift 2
    local shown="$*"
    [[ -z "$psk" ]] || shown+=" 802-11-wireless-security.psk <hidden>"
    if $DRY_RUN; then printf '%s+ nmcli con mod %s %s%s\n' "$C_BLD" "$con" "$shown" "$C_OFF"; return 0; fi
    log "run: nmcli con mod $con $shown"
    if [[ -n "$psk" ]]; then
        # shellcheck disable=SC2016  # expanded by the root shell, not here
        printf '%s\n' "$psk" | as_root bash -c 'IFS= read -r p; c="$1"; shift; exec nmcli con mod "$c" "$@" 802-11-wireless-security.psk "$p"' \
            nm_mod "$con" "$@"
    else
        as_root nmcli con mod "$con" "$@"
    fi
}

step_wol() {
    title "Wake-on-LAN (§10)"
    $WOL || { info "Skipped: no --wol given."; return 0; }
    local dev con cur
    dev="$(default_dev)"
    if [[ -z "$dev" || -d "$ROOT/sys/class/net/$dev/wireless" ]]; then
        warn "Wake-on-LAN needs a wired default route."; return 0
    fi
    has_cmd ethtool || pkg_install ethtool
    if ! $DRY_RUN && ! as_root ethtool "$dev" 2>/dev/null | grep -E 'Supports Wake-on:.*g' >/dev/null; then
        warn "$dev doesn't support magic-packet wake."; return 0
    fi
    has_cmd nmcli || { warn "The Wake-on-LAN setting here needs NetworkManager."; return 0; }
    con="${CON:-$(nm_con_of_default)}"
    [[ -n "$con" ]] || { warn "NetworkManager doesn't manage $dev: pass --con NAME, or set Wake-on-LAN in your network tool."; return 0; }
    cur="$(nmcli -g 802-3-ethernet.wake-on-lan con show "$con" 2>/dev/null || true)"
    if [[ "$cur" == magic ]]; then ok "Wake-on-LAN already on for '$con'"; return 0; fi
    confirm "Turn on Wake-on-LAN for '$con'?" || return 0
    manifest_add "nm-wol $con|${cur:-default}"
    run nmcli con mod "$con" 802-3-ethernet.wake-on-lan magic
    ok "Wake-on-LAN on. Enable it in the BIOS too. Wake it: wakeonlan $(cat "$ROOT/sys/class/net/$dev/address" 2>/dev/null)"
}

step_battery() {
    title "Laptop battery (§11)"
    is_laptop || { info "Not a laptop."; return 0; }
    local files
    files="$(battery_files)"
    if [[ -z "$files" ]]; then
        info "This laptop's driver exposes no charge limit. Look in the BIOS for a charge limit"
        info "or 'primarily AC use' setting. A swollen battery is a fire risk: replace it."
        return 0
    fi
    local unit=/etc/systemd/system/battery-charge-limit.service
    local rule=/etc/udev/rules.d/90-battery-charge-limit.rules
    if check_battery && { [[ -f "$ROOT$unit" ]] || [[ -f "$ROOT$rule" ]]; }; then
        ok "Charge capped at $CHARGE %"; return 0
    fi
    info "Plan: cap charging at $CHARGE % now and at every boot (a battery held at 100 % ages fastest)."
    confirm "Cap the battery charge?" || { info "Skipped."; return 0; }
    # Some firmware (ThinkPads) keeps the threshold across reboots: remember it.
    local b
    while read -r b; do manifest_add "sysfs ${b#"$ROOT"} $(cat "$b")"; done <<<"$files"
    if [[ "$INIT" == systemd ]]; then
        write_file "$unit" <<EOF
$MARK (§11)
[Unit]
Description=Cap battery charge at $CHARGE%

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'for f in /sys/class/power_supply/BAT*/charge_control_end_threshold; do echo $CHARGE > "\$f"; done'

[Install]
WantedBy=multi-user.target
EOF
        run systemctl daemon-reload
        run systemctl enable --now battery-charge-limit.service
        manifest_add "unit-enabled battery-charge-limit.service"
    else
        # No systemd: udev sets the attribute whenever the battery appears, so at every boot.
        printf '%s (§11)\nACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT*", ATTR{charge_control_end_threshold}="%s"\n' \
            "$MARK" "$CHARGE" | write_file "$rule"
        local f
        while read -r f; do
            if $DRY_RUN; then
                printf '%s+ echo %s > %s%s\n' "$C_BLD" "$CHARGE" "${f#"$ROOT"}" "$C_OFF"
            else
                printf '%s\n' "$CHARGE" | as_root tee "$f" >/dev/null
            fi
        done <<<"$files"
    fi
    if grep -rqs '^[[:space:]]*STOP_CHARGE_THRESH' "$ROOT/etc/tlp.conf" "$ROOT/etc/tlp.d/"; then
        warn "TLP sets its own charge threshold (STOP_CHARGE_THRESH_*): make it $CHARGE too, or they fight."
    fi
    ok "Battery charge capped at $CHARGE %"
}

step_pi() {
    title "Raspberry Pi power and storage (§12)"
    is_pi || { info "Not a Pi."; return 0; }
    local t
    t="$(vcgencmd get_throttled 2>/dev/null || echo unknown)"
    if [[ "$t" == throttled=0x0 ]]; then
        ok "Never undervolted or throttled since boot"
    else
        warn "$t: use the official supply (5 V 3 A Pi 4, 5 V 5 A Pi 5), a shorter cable, a powered hub for drives."
    fi
    if [[ "$INIT" == systemd ]]; then
        CHANGED=false
        printf '%s (§12)\n[Journal]\nSystemMaxUse=100M\n' "$MARK" | write_file /etc/systemd/journald.conf.d/20-size.conf
        if $CHANGED; then
            run systemctl restart systemd-journald
            ok "Journal capped at 100 MB (spares the SD card)"
        fi
    fi
    info "Best SD-card fix: boot from an SSD. Keep an image of the card once it's set up."
}

step_logs() {
    title "Logs that survive a crash (§13)"
    if check_logs; then ok "Logs are kept across reboots"; return 0; fi
    if [[ "$INIT" == systemd ]]; then
        info "Plan: persistent journal, so 'journalctl -b -1' shows what happened before a crash."
        confirm "Keep the journal on disk?" || { info "Skipped."; return 0; }
        printf '%s (§13)\n[Journal]\nStorage=persistent\n' "$MARK" | write_file /etc/systemd/journald.conf.d/10-persistent.conf
        run systemctl restart systemd-journald
    else
        info "Plan: install rsyslog, which writes /var/log/syslog on sysVinit."
        confirm "Install rsyslog?" || { info "Skipped."; return 0; }
        pkg_install rsyslog
        svc_enable_now rsyslog
    fi
    ok "Logs kept across reboots"
}

step_watchdog() {
    title "Hardware watchdog (§13)"
    if ! have_watchdog; then
        info "No /dev/watchdog. PCs need iTCO_wdt (Intel) or sp5100_tco (AMD) loaded; a Pi has bcm2835_wdt."
        return 0
    fi
    local wrc=0
    check_watchdog || wrc=$?
    if (( wrc == 0 )); then ok "Watchdog armed"; return 0; fi
    if (( wrc == 3 )); then ok "Watchdog set; it arms at the next boot"; REBOOT_FOR+=("watchdog"); return 0; fi
    if [[ "$INIT" == systemd ]]; then
        info "Plan: systemd feeds the watchdog; a hung kernel resets the board within 30 s (next boot)."
        confirm "Arm the watchdog?" || { info "Skipped."; return 0; }
        CHANGED=false
        printf '%s (§13)\n[Manager]\nRuntimeWatchdogSec=30s\nRebootWatchdogSec=10min\n' "$MARK" \
            | write_file /etc/systemd/system.conf.d/10-watchdog.conf
        if $CHANGED; then REBOOT_FOR+=("watchdog"); fi
    else
        info "Plan: install the watchdog daemon and point it at /dev/watchdog (30 s timeout)."
        confirm "Arm the watchdog?" || { info "Skipped."; return 0; }
        pkg_install watchdog
        set_keys /etc/watchdog.conf " = " watchdog-device=/dev/watchdog watchdog-timeout=30 \
            | write_file /etc/watchdog.conf
        svc_enable_now watchdog
        manifest_add "rc-enabled watchdog"
    fi
    ok "Watchdog set"
}

# Copy everything this run prints into runs.log too, so the run can be read
# afterwards from another machine: ssh HOST cat /var/lib/desktop-to-server/runs.log
keep_transcript() {
    local f="$STATE_DIR/runs.log"
    printf '\n===== %s %s %s (%s) =====\n' "$(date '+%F %T')" "$PROG" "$1" "$VERSION" | as_root tee -a "$f" >/dev/null
    exec > >(as_root tee -a "$f") 2>&1
}

do_apply() {
    # D2S_PIPE_ANSWERS (tests only, with D2S_ROOT): answer the questions through a pipe.
    if ! $DRY_RUN && ! $ASSUME_YES && [[ ! -t 0 ]] && [[ -z "$ROOT" || -z "${D2S_PIPE_ANSWERS:-}" ]]; then
        die "No terminal to ask on: add -y to apply without asking, or -n to preview"
    fi
    if [[ "$INIT" == other ]]; then warn "Unknown init system: treating it as sysVinit + elogind"; fi
    if ! $DRY_RUN; then
        if (( ${#SUDO[@]} )); then "${SUDO[@]}" -v || die "Needs sudo" 1; fi
        as_root mkdir -p "$STATE_DIR"
        # The braces matter: 'exec 9>>f 2>/dev/null' would silence stderr for good.
        if has_cmd flock && { exec 9>>"$STATE_DIR/lock"; } 2>/dev/null; then
            flock -n 9 || die "Another $PROG run holds ${STATE_DIR#"$ROOT"}/lock" 1
        fi
        log "apply $VERSION, init $INIT"
        keep_transcript apply
    else
        info "${C_BLD}Dry run: nothing is changed.${C_OFF}"
    fi
    local s
    for s in "${STEPS[@]}"; do
        if want_step "$s"; then "step_$s"; fi
    done
    title "Done"
    if (( ${#REBOOT_FOR[@]} )); then
        local list
        list="$(printf '%s, ' "${REBOOT_FOR[@]}")"
        info "Reboot when it suits you, for: ${list%, }"
    fi
    info "By hand, in the BIOS (§10): 'Restore on AC power loss' = Power On (desktops), or"
    info "'Power on with AC attach' / 'Wake on AC' (laptops, where offered). A Pi needs nothing."
    info "Then: $PROG --check, and the real test: pull the plug, plug it back in, ssh in."
    $DRY_RUN || info "Changes are recorded in ${MANIFEST#"$ROOT"}; '$PROG --undo' puts them back."
}

do_undo() {
    [[ -f "$MANIFEST" ]] || { info "Nothing to undo: no ${MANIFEST#"$ROOT"}."; return 0; }
    local actions
    actions="$(tac "$MANIFEST" | awk '!seen[$0]++')"
    info "This puts back, newest first:"
    printf '  %s\n' "${actions//$'\n'/$'\n'  }"
    if ! $DRY_RUN && ! $ASSUME_YES && [[ ! -t 0 ]]; then die "No terminal to ask on: add -y"; fi
    confirm "Undo all of it?" || { info "Nothing changed."; return 0; }
    if ! $DRY_RUN && (( ${#SUDO[@]} )); then "${SUDO[@]}" -v || die "Needs sudo" 1; fi
    $DRY_RUN || keep_transcript undo
    local line act arg pkgs=() after=() reload_logind=false reload_ssh=false
    while IFS= read -r line; do
        act="${line%% *}"; arg="${line#* }"
        case "$act" in
            restore)        run cp -a "$STATE_DIR/backup$arg" "$ROOT$arg" ;;
            remove)         run rm -f "$ROOT$arg" ;;
            unmask)         # shellcheck disable=SC2086  # a list of unit names
                            run systemctl unmask $arg ;;
            default-target) run systemctl set-default "$arg" ;;
            dm-disabled)    run update-rc.d "$arg" enable ;;
            unit-enabled)   run systemctl disable --now "$arg" || true ;;
            ntp-enabled)    run timedatectl set-ntp false || true ;;
            sysfs)          # sysfs PATH VALUE: put a kernel setting back
                            if $DRY_RUN; then printf '%s+ echo %s > %s%s\n' "$C_BLD" "${arg##* }" "${arg% *}" "$C_OFF"
                            else printf '%s\n' "${arg##* }" | as_root tee "$ROOT${arg% *}" >/dev/null || true; fi ;;
            rc-enabled)     run service "$arg" stop || true
                            run update-rc.d "$arg" disable || true ;;
            ufw-rule)       # shellcheck disable=SC2086  # the stored rule is words for ufw
                            run ufw delete $arg || true ;;
            ufw-enabled)    run ufw disable || true ;;
            nm-ipv4)
                local con="${arg%%|*}" m a g d
                IFS='|' read -r m a g d <<<"${arg#*|}"
                run nmcli con mod "$con" ipv4.method "${m:-auto}" ipv4.addresses "$a" \
                    ipv4.gateway "$g" ipv4.dns "${d//,/ }" || true
                info "Address of '$con' restored; it applies at the next 'nmcli con up $con' or reboot." ;;
            nm-wol)
                local wol="${arg#*|}"
                run nmcli con mod "${arg%%|*}" 802-3-ethernet.wake-on-lan "$wol" || true ;;
            nm-wifi)        # nm-wifi CON|permissions|psk-flags (empty: untouched)|autoconnect|retries
                local wcon="${arg%%|*}" wp wf wa wr wargs
                IFS='|' read -r wp wf wa wr <<<"${arg#*|}"
                wargs=(connection.permissions "$wp" connection.autoconnect "${wa:-yes}" connection.autoconnect-retries "${wr:--1}")
                [[ -z "$wf" ]] || wargs+=(802-11-wireless-security.psk-flags "$wf")
                run nmcli con mod "$wcon" "${wargs[@]}" || true
                info "Wi-Fi '$wcon' is back to users '${wp:-all}'${wf:+, password in the desktop wallet}; the link stays up until it drops."
                [[ -z "$wp" ]] || warn "If ${wp#user:} isn't logged in to the desktop, '$wcon' won't come back after a drop or reboot." ;;
            nm-radio-wifi)  run nmcli radio wifi "$arg" || true ;;
            pkg)            pkgs+=("$arg") ;;
            *)              warn "Unknown manifest line, left alone: $line" ;;
        esac
        case "$arg" in
            /etc/systemd/logind.conf*|/etc/systemd/sleep.conf*|/etc/elogind/*) reload_logind=true ;;
            /etc/ssh/*)                  reload_ssh=true ;;
            /etc/default/grub)           after+=(grub) ;;
            /etc/systemd/journald.conf*) after+=(journald) ;;
            /etc/fail2ban/*)             after+=(fail2ban) ;;
            /etc/default/ufw)            after+=(ufw) ;;
        esac
    done <<<"$actions"
    local sshd_down=false
    if $reload_ssh; then ssh_apply_config || sshd_down=true; fi
    if [[ " ${after[*]} " == *" grub "* ]]; then run update-grub || true; fi
    if [[ " ${after[*]} " == *" journald "* ]]; then
        run systemctl restart systemd-journald || true
        [[ -d "$ROOT/var/log/journal" ]] \
            && info "/var/log/journal is kept (it holds your logs); while it exists, journald keeps logs on disk."
    fi
    if [[ " ${after[*]} " == *" fail2ban "* ]]; then svc_restart fail2ban || true; fi
    if [[ " ${after[*]} " == *" ufw "* ]] && check_firewall; then run ufw reload || true; fi
    if $reload_logind; then
        if [[ "$INIT" == systemd ]]; then
            run systemctl reload systemd-logind || true
        else
            local name
            name="$(logind_daemon)"
            [[ -z "$name" ]] || run pkill -HUP -x "$name" || true
        fi
    fi
    if [[ "$INIT" == systemd ]]; then run systemctl daemon-reload || true; fi
    if ! $DRY_RUN; then
        as_root mv "$MANIFEST" "$MANIFEST.undone-$(date +%Y%m%d-%H%M%S)"
        log "undo complete"
    fi
    if (( ${#pkgs[@]} )); then info "Packages it installed stay installed, services running: ${pkgs[*]}"; fi
    if $sshd_down; then die "Undone, but sshd is down after it: bring it back with the commands above" 1; fi
    ok "Undone. Settings that needed a reboot go back at the next one."
}

main() {
    parse_args "$@"
    validate_args
    INIT="$(detect_init)"
    case "$MODE" in
        check) do_check ;;
        apply) do_apply ;;
        undo)  do_undo ;;
    esac
}

# Sourced (by the tests): load the functions, run nothing.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
