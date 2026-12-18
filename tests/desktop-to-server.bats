#!/usr/bin/env bats
# Tests for desktop-to-server.sh. Run: just test   (or: bats tests/)
#
# Hermetic: every file path goes under a temp root (D2S_ROOT), every admin
# command is a stub that logs its arguments to $CALLS, and PATH holds only the
# stubs plus a few core tools. Nothing here can touch the real machine.

# D2S_SCRIPT: point the suite at another copy (mutation checks).
SCRIPT="${D2S_SCRIPT:-$BATS_TEST_DIRNAME/../desktop-to-server.sh}"

stub() {   # stub NAME [BODY] : a command that logs its call, then runs BODY
    printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$STUBS/$1"
    chmod +x "$STUBS/$1"
}

setup() {
    R="$BATS_TEST_TMPDIR/root"
    STUBS="$BATS_TEST_TMPDIR/stubs"
    CORE="$BATS_TEST_TMPDIR/core"
    CALLS="$BATS_TEST_TMPDIR/calls"
    mkdir -p "$R/etc" "$R/sys/class/net/eth0" "$R/usr/share/zoneinfo/America" "$STUBS" "$CORE"
    : >"$CALLS"
    local t
    for t in bash sh cat sed awk grep mktemp cmp install mkdir cp rm mv tee date basename dirname \
             readlink sort tac head tail cut paste printf ln chmod env touch ls tr wc flock sleep find diff uniq \
             timeout python3; do
        ln -s "$(command -v "$t")" "$CORE/$t"
    done
    export R CALLS D2S_ROOT="$R" D2S_SUDO="" D2S_INIT=systemd PATH="$STUBS:$CORE"
    unset SSH_CONNECTION SUDO_USER DBUS_SESSION_BUS_ADDRESS
    export USER=tester

    echo "aa:bb:cc:dd:ee:ff" >"$R/sys/class/net/eth0/address"
    touch "$R/usr/share/zoneinfo/America/New_York"
    printf 'Include /etc/ssh/sshd_config.d/*.conf\n' | { mkdir -p "$R/etc/ssh"; cat >"$R/etc/ssh/sshd_config"; }
    printf '127.0.0.1\tlocalhost\n127.0.1.1\toldname\n' >"$R/etc/hosts"
    echo oldname >"$R/etc/hostname"
    printf 'port 22\npasswordauthentication yes\npermitrootlogin without-password\nclientaliveinterval 0\n' >"$R/.sshdT"
    printf 'openssh-server\n' >"$R/.pkgs"
    mkdir -p "$R/.units"

    stub dpkg-query 'grep -qx "${@: -1}" "$D2S_ROOT/.pkgs" && printf "install ok installed"; exit 0'
    stub systemctl '
u="$D2S_ROOT/.units"
case "$1" in
  is-enabled) cat "$u/$2" 2>/dev/null || echo static ;;
  mask) shift; for t in "$@"; do echo masked >"$u/$t"; done ;;
  unmask) shift; for t in "$@"; do rm -f "$u/$t"; done ;;
  get-default) cat "$u/default" 2>/dev/null || echo graphical.target ;;
  set-default) echo "$2" >"$u/default" ;;
  is-active) shift; [[ "$1" == --quiet ]] && shift; [[ -e "$u/$1.active" ]] ;;
  is-failed) shift; [[ "$1" == --quiet ]] && shift; [[ -e "$u/$1.failed" ]] ;;
  show) echo 0 ;;
esac'
    stub sshd 'case "$1" in -T) cat "$D2S_ROOT/.sshdT" ;; -t) exit "${SSHD_T_RC:-0}" ;; esac'
    stub ufw '[[ "$1" == status ]] && { cat "$D2S_ROOT/.ufw" 2>/dev/null || echo "Status: inactive"; }; exit 0'
    stub ip '
case "$*" in
  "-o -4 route show default") echo "default via 192.168.1.1 dev eth0 proto dhcp" ;;
  "-o -4 route show dev eth0 scope link") echo "192.168.1.0/24 proto kernel scope link src 192.168.1.50" ;;
esac'
    stub pgrep 'grep -qx "${@: -1}" "$D2S_ROOT/.procs" 2>/dev/null && echo 4242'
    stub iw '[[ "$*" == *"get power_save" ]] && echo "Power save: on"; exit 0'
    stub getent 'echo "tester:x:1000:1000::/home/tester:/bin/bash"'
    stub timedatectl '[[ "$1" == show ]] && echo yes; exit 0'
    for t in apt-get apt-config service update-rc.d hostnamectl hostname pkill update-grub nmcli tlp; do stub "$t"; done
}

called() { grep -qF -- "$1" "$CALLS"; }

# apt-config the way apt reads apt.conf.d: files in name order, the last scalar
# wins, Origins-Pattern lists add up across files and #clear empties them.
apt_config_stub() {
    stub apt-config "$(cat <<'EOF'
d="$D2S_ROOT/etc/apt/apt.conf.d"
cat "$d"/* | grep -E '^[A-Za-z:-]+ "' | tac | awk '!seen[$1]++'
cat "$d"/* | awk '
  /^#clear Unattended-Upgrade::Origins-Pattern;/ { n = 0; next }
  /Origins-Pattern *\{/ { inb = 1; next }
  inb && /^ *\};/ { inb = 0; next }
  inb { sub(/^ +/, ""); sub(/;$/, ""); o[++n] = $0 }
  END { for (i = 1; i <= n; i++) print "Unattended-Upgrade::Origins-Pattern:: " o[i] ";" }'
EOF
)"
}

# NetworkManager with one Wi-Fi profile, each property a file under $R/.nm.
# 'con mod' writes them; the owner's session answers with .nm/agent-psk.
nm_stub() {
    mkdir -p "$R/.nm" "$R/sys/class/net/wlan0/wireless" "$R/etc/NetworkManager"
    stub nmcli "$(cat <<'EOF'
s="$D2S_ROOT/.nm"
case "$*" in
  "radio wifi") cat "$s/radio" 2>/dev/null || echo enabled ;;
  "radio wifi on") echo enabled >"$s/radio" ;;
  "radio wifi off") echo disabled >"$s/radio" ;;
  # real -g escapes ':' and '\' unless given -e no (nmcli 1.52)
  *"-g GENERAL.CONNECTION device show wlan0") v="$(cat "$s/active" 2>/dev/null)"
      [[ "$*" == *"-e no"* ]] || v="$(sed 's/[\\:]/\\&/g' <<<"$v")"; [[ -z "$v" ]] || echo "$v" ;;
  "-t -f NAME,TYPE con show") cat "$s/list" 2>/dev/null ;;
  *"-s -g 802-11-wireless-security.psk con show "*) v="$(cat "$s/agent-psk" 2>/dev/null)"
      [[ "$*" == *"-e no"* ]] || v="$(sed 's/[\\:]/\\&/g' <<<"$v")"; [[ -z "$v" ]] || echo "$v" ;;
  # a setting the profile lacks (an open network's wireless-security): no line, exit 10
  "-e no -g "*" con show "*) [[ -f "$s/$4" ]] || exit 10; cat "$s/$4" ;;
  "con mod "*) shift 3; while (($# >= 2)); do printf '%s\n' "$2" >"$s/$1"; shift 2; done ;;
esac
exit 0
EOF
)"
    stub runuser 'shift 3; exec "$@"'
    # tc-vmh-01 on 2026-12-18: tied to bill's KDE session and its wallet
    printf 'user:bill\n' >"$R/.nm/connection.permissions"
    printf '1 (agent-owned)\n' >"$R/.nm/802-11-wireless-security.psk-flags"
    printf 'yes\n' >"$R/.nm/connection.autoconnect"
    printf -- '-1\n' >"$R/.nm/connection.autoconnect-retries"
    printf 'wpa-psk\n' >"$R/.nm/802-11-wireless-security.key-mgmt"
}
nm_get() { cat "$R/.nm/$1"; }

# ---------------------------------------------------------------- helpers ----

@test "ip_in_cidr: inside, outside, /0 and /32" {
    run bash -c "source '$SCRIPT'
        ip_in_cidr 192.168.1.7 192.168.1.0/24 && ! ip_in_cidr 192.168.2.7 192.168.1.0/24 \
        && ip_in_cidr 8.8.8.8 0.0.0.0/0 && ip_in_cidr 10.0.0.5 10.0.0.5/32 && ! ip_in_cidr 10.0.0.6 10.0.0.5/32 \
        && ip_in_cidr 10.1.2.3 10.0.0.0/8"
    [ "$status" -eq 0 ]
}

@test "valid_cidr rejects bad octets and prefixes" {
    run bash -c "source '$SCRIPT'; valid_cidr 192.168.1.0/24 && ! valid_cidr 192.168.1.0/33 \
        && ! valid_cidr 256.1.1.1/24 && ! valid_cidr 192.168.1.0 && ! valid_cidr 1.2.3/24"
    [ "$status" -eq 0 ]
}

@test "ini_value: a later vendor drop-in beats ours, the way logind reads them" {
    mkdir -p "$R/etc/systemd/logind.conf.d" "$R/usr/lib/systemd/logind.conf.d"
    printf '[Login]\nHandleLidSwitch=ignore\n' >"$R/etc/systemd/logind.conf.d/90-server.conf"
    run bash -c "source '$SCRIPT'; ini_value /etc/systemd/logind.conf HandleLidSwitch"
    [ "$output" = ignore ]
    printf '[Login]\nHandleLidSwitch=suspend\n' >"$R/usr/lib/systemd/logind.conf.d/95-vendor.conf"
    run bash -c "source '$SCRIPT'; ini_value /etc/systemd/logind.conf HandleLidSwitch"
    [ "$output" = suspend ]
}

# ------------------------------------------------------------- arguments ----

@test "bad arguments exit 2 before changing anything" {
    for args in "--hostname Bad.Name" "--lan 192.168.1.0" "--static 10.0.0.5/24 --gateway 192.168.1.1" \
                "--only nosuch" "--only ssh --skip ssh" "--charge-limit 30" "--timezone Mars/Base" \
                "--gateway 10.0.0.1" "--bogus"; do
        # shellcheck disable=SC2086
        run "$SCRIPT" --apply -y $args
        [ "$status" -eq 2 ] || { echo "args: $args -> $status"; return 1; }
    done
    [ ! -e "$R/var/lib/desktop-to-server" ]
    [ ! -s "$CALLS" ]
}

@test "--apply without a terminal and without -y refuses" {
    run "$SCRIPT" --apply </dev/null
    [ "$status" -eq 2 ]
    [[ "$output" == *"add -y"* ]]
}

# ------------------------------------------------------------------ check ----

@test "--check on an unconverted desktop: FAILs, laptop items n/a, exit 1" {
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL  sleep blocked"* ]]
    [[ "$output" == *"n/a   lid ignored"* ]]
    [[ "$output" == *"n/a   battery charge capped"* ]]
    [[ "$output" == *"FAIL  ssh password login off"* ]]
}

# ------------------------------------------------------- sleep, systemd ----

@test "sleep (systemd): masks every sleep target, writes the logind drop-in, records undo" {
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    called "systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target"
    called "systemctl reload systemd-logind"
    f="$R/etc/systemd/logind.conf.d/90-server.conf"
    grep -qx 'HandleLidSwitch=ignore' "$f"
    grep -qx 'IdleAction=ignore' "$f"
    grep -qx 'remove /etc/systemd/logind.conf.d/90-server.conf' "$R/var/lib/desktop-to-server/manifest"
    grep -q '^unmask sleep.target' "$R/var/lib/desktop-to-server/manifest"
}

@test "sleep (systemd): a second run changes nothing" {
    "$SCRIPT" --apply -y --only sleep
    : >"$CALLS"
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    [[ "$output" == *"already handled"* ]]
    ! called "systemctl mask"
    ! called "systemctl reload"
}

@test "undo after sleep (systemd): drop-in removed, targets unmasked, manifest retired" {
    "$SCRIPT" --apply -y --only sleep
    run "$SCRIPT" --undo -y
    [ "$status" -eq 0 ]
    [ ! -e "$R/etc/systemd/logind.conf.d/90-server.conf" ]
    called "systemctl unmask sleep.target"
    [ ! -e "$R/var/lib/desktop-to-server/manifest" ]
    ls "$R/var/lib/desktop-to-server/" | grep -q '^manifest.undone-'
    run "$SCRIPT" --undo -y
    [[ "$output" == *"Nothing to undo"* ]]
}

# ------------------------------------------------------ sleep, sysVinit ----

@test "sleep (sysVinit + elogind): drop-ins only, SIGHUP, main files untouched" {
    export D2S_INIT=sysvinit
    echo elogind >>"$R/.pkgs"
    echo elogind-daemon >"$R/.procs"
    mkdir -p "$R/etc/elogind"
    printf '[Login]\n#HandleLidSwitch=suspend\n' >"$R/etc/elogind/logind.conf"
    cp "$R/etc/elogind/logind.conf" "$BATS_TEST_TMPDIR/orig"
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    grep -qx 'AllowSuspend=no' "$R/etc/elogind/sleep.conf.d/90-server.conf"
    grep -qx 'HandleLidSwitch=ignore' "$R/etc/elogind/logind.conf.d/90-server.conf"
    called "pkill -HUP -x elogind-daemon"
    ! called "service elogind restart"
    cmp "$R/etc/elogind/logind.conf" "$BATS_TEST_TMPDIR/orig"
    run "$SCRIPT" --check
    [[ "$output" == *"OK    sleep blocked"* ]]
}

@test "sleep (sysVinit, no logind at all): says so and writes nothing" {
    export D2S_INIT=sysvinit
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    [[ "$output" == *"No logind"* ]]
    [ ! -e "$R/etc/elogind" ]
    [ ! -e "$R/etc/systemd/sleep.conf.d" ]
}

@test "sleep (sysVinit + standalone systemd-logind, MX 23): systemd drop-ins, SIGHUP, no masking (PR #16)" {
    export D2S_INIT=sysvinit
    echo systemd-logind >"$R/.procs"
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    [[ "$output" == *"systemd-logind running on its own"* ]]
    grep -qx 'AllowSuspend=no' "$R/etc/systemd/sleep.conf.d/90-server.conf"
    grep -qx 'HandleLidSwitch=ignore' "$R/etc/systemd/logind.conf.d/90-server.conf"
    called "pkill -HUP -x systemd-logind"
    ! called "systemctl mask"
    [ ! -e "$R/etc/elogind" ]
    run "$SCRIPT" --check
    [[ "$output" == *"OK    sleep blocked"* ]]
    : >"$CALLS"
    run "$SCRIPT" --undo -y
    [ "$status" -eq 0 ]
    [ ! -e "$R/etc/systemd/sleep.conf.d/90-server.conf" ]
    [ ! -e "$R/etc/systemd/logind.conf.d/90-server.conf" ]
    called "pkill -HUP -x systemd-logind"
}

@test "sleep (sysVinit, both installed, elogind the one running): elogind path, not systemd's" {
    # MX ships the systemd package even on sysVinit: the binary alone proves nothing.
    export D2S_INIT=sysvinit
    mkdir -p "$R/lib/systemd"
    printf '#!/bin/sh\n' >"$R/lib/systemd/systemd-logind"; chmod +x "$R/lib/systemd/systemd-logind"
    echo elogind >>"$R/.pkgs"
    echo elogind-daemon >"$R/.procs"
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    grep -qx 'AllowSuspend=no' "$R/etc/elogind/sleep.conf.d/90-server.conf"
    [ ! -e "$R/etc/systemd/sleep.conf.d" ]
    called "pkill -HUP -x elogind-daemon"
}

@test "--check with no logind: leftover elogind files don't count, lid FAILs, idle n/a (agy review)" {
    export D2S_INIT=sysvinit
    mkdir -p "$R/proc/acpi/button/lid" "$R/etc/elogind/logind.conf.d"
    printf '[Login]\nHandleLidSwitch=ignore\nHandleLidSwitchExternalPower=ignore\nHandleLidSwitchDocked=ignore\n' \
        >"$R/etc/elogind/logind.conf.d/90-server.conf"
    printf '[Login]\nIdleAction=suspend\n' >"$R/etc/elogind/logind.conf"
    run "$SCRIPT" --check
    [[ "$output" == *"FAIL  lid ignored"* ]]
    [[ "$output" == *"n/a   idle action off"* ]]
}

@test "sleep (sysVinit, systemd-logind installed but not running): systemd drop-ins, applies at boot" {
    export D2S_INIT=sysvinit
    mkdir -p "$R/lib/systemd"
    printf '#!/bin/sh\n' >"$R/lib/systemd/systemd-logind"; chmod +x "$R/lib/systemd/systemd-logind"
    run "$SCRIPT" --apply -y --only sleep
    [ "$status" -eq 0 ]
    grep -qx 'AllowSuspend=no' "$R/etc/systemd/sleep.conf.d/90-server.conf"
    ! called "pkill"
    [[ "$output" == *"next boot"* ]]
    [[ "$output" == *"installed but not running"* ]]
    [[ "$output" != *"running on its own"* ]]
}

# --------------------------------------------------------------- headless ----

@test "headless (systemd): default target set, undo puts the old one back" {
    run "$SCRIPT" --apply -y --only headless
    [ "$(cat "$R/.units/default")" = multi-user.target ]
    [[ "$output" == *"Reboot when it suits you"* ]]
    "$SCRIPT" --undo -y
    [ "$(cat "$R/.units/default")" = graphical.target ]
}

@test "headless: skipped when a display manager logs in automatically (kiosk / game box)" {
    mkdir -p "$R/etc/sddm.conf.d"
    printf '[Autologin]\nUser=bill\nSession=plasmax11\nRelogin=true\n' >"$R/etc/sddm.conf.d/90-mtw2-autologin.conf"
    run "$SCRIPT" --apply -y --only headless
    [ "$status" -eq 0 ]
    [[ "$output" == *"logs a user in automatically"* ]]
    ! called "systemctl set-default"
    run "$SCRIPT" --apply -y --only headless --force
    called "systemctl set-default multi-user.target"
}

@test "sleep: targets someone else masked are left alone, and undo doesn't unmask them" {
    for t in sleep suspend hibernate hybrid-sleep; do echo masked >"$R/.units/$t.target"; done
    "$SCRIPT" --apply -y --only sleep
    called "systemctl mask suspend-then-hibernate.target"
    ! grep -q 'mask sleep.target' "$CALLS"
    "$SCRIPT" --undo -y
    called "systemctl unmask suspend-then-hibernate.target"
    [ "$(cat "$R/.units/sleep.target")" = masked ]
    [ "$(cat "$R/.units/hibernate.target")" = masked ]
}

@test "headless (sysVinit): disables the display manager's boot link" {
    export D2S_INIT=sysvinit
    mkdir -p "$R/etc/X11" "$R/etc/rc2.d"
    echo /usr/sbin/lightdm >"$R/etc/X11/default-display-manager"
    ln -s ../init.d/lightdm "$R/etc/rc2.d/S01lightdm"
    run "$SCRIPT" --apply -y --only headless
    called "update-rc.d lightdm disable"
    "$SCRIPT" --undo -y
    called "update-rc.d lightdm enable"
}

@test "console blank: edits GRUB's default line once" {
    printf 'GRUB_DEFAULT=0\nGRUB_CMDLINE_LINUX_DEFAULT="quiet"\n' >"$R/etc/default-grub-tmp"
    mkdir -p "$R/etc/default"; mv "$R/etc/default-grub-tmp" "$R/etc/default/grub"
    echo multi-user.target >"$R/.units/default"
    "$SCRIPT" --apply -y --only headless --console-blank 60
    grep -qx 'GRUB_CMDLINE_LINUX_DEFAULT="quiet consoleblank=60"' "$R/etc/default/grub"
    grep -qx 'GRUB_DEFAULT=0' "$R/etc/default/grub"
    called "update-grub"
    : >"$CALLS"
    run "$SCRIPT" --apply -y --only headless --console-blank 60
    [[ "$output" == *"already set"* ]]
    ! called "update-grub"
}

# --------------------------------------------------------------------- ssh ----

@test "ssh: keepalive drop-in written, validated, restarted (never reloaded) on systemd" {
    touch "$R/.units/ssh.active"
    run "$SCRIPT" --apply -y --only ssh
    [ "$status" -eq 0 ]
    grep -qx 'ClientAliveInterval 30' "$R/etc/ssh/sshd_config.d/10-server-keepalive.conf"
    called "sshd -t"
    called "systemctl restart ssh"
    ! called "systemctl reload ssh"
}

@test "ssh: a config sshd rejects is taken back out, exit 1" {
    touch "$R/.units/ssh.active"
    SSHD_T_RC=1 run "$SCRIPT" --apply -y --only ssh
    [ "$status" -eq 1 ]
    [ ! -e "$R/etc/ssh/sshd_config.d/10-server-keepalive.conf" ]
    ! called "systemctl restart ssh"
}

@test "ssh with ssh.socket active: restarts sshd, never reloads it (tc-vmh-01, 2026-12-17)" {
    touch "$R/.units/ssh.active" "$R/.units/ssh.socket.active"
    run "$SCRIPT" --apply -y --only ssh
    [ "$status" -eq 0 ]
    called "systemctl restart ssh"
    ! called "systemctl reload ssh"
}

@test "ssh on sysVinit: still a reload, not a restart" {
    export D2S_INIT=sysvinit
    touch "$R/.units/ssh.active"
    run "$SCRIPT" --apply -y --only ssh
    [ "$status" -eq 0 ]
    called "service ssh reload"
    ! called "service ssh restart"
}

@test "ssh: sshd dying on restart stops the run with recovery steps, exit 1" {
    touch "$R/.units/ssh.active"
    stub systemctl '
u="$D2S_ROOT/.units"
case "$1" in
  restart) rm -f "$u/$2.active"; exit 1 ;;
  is-active) shift; [[ "$1" == --quiet ]] && shift; [[ -e "$u/$1.active" ]] ;;
  is-failed) shift; [[ "$1" == --quiet ]] && shift; [[ -e "$u/$1.failed" ]] ;;
  is-enabled) echo static ;;
esac'
    run "$SCRIPT" --apply -y --only ssh,updates
    [ "$status" -eq 1 ]
    [[ "$output" == *"KEEP THIS SESSION OPEN"* ]]
    [[ "$output" == *"systemctl reset-failed ssh"* ]]
    [[ "$output" != *"Security updates"* ]]
}

@test "ssh (socket mode): a restart that leaves ssh.service failed is reported, not OK" {
    touch "$R/.units/ssh.active" "$R/.units/ssh.socket.active"
    stub systemctl '
u="$D2S_ROOT/.units"
case "$1" in
  restart) rm -f "$u/$2.active"; touch "$u/$2.failed"; exit 1 ;;
  is-active) shift; [[ "$1" == --quiet ]] && shift; [[ -e "$u/$1.active" ]] ;;
  is-failed) shift; [[ "$1" == --quiet ]] && shift; [[ -e "$u/$1.failed" ]] ;;
  is-enabled) echo static ;;
esac'
    run "$SCRIPT" --apply -y --only ssh
    [ "$status" -eq 1 ]
    [[ "$output" == *"KEEP THIS SESSION OPEN"* ]]
    run "$SCRIPT" --check
    [[ "$output" == *"FAIL  ssh server running"* ]]
}

@test "ssh: keepalive, hardening and new host keys in one run apply with ONE restart" {
    touch "$R/.units/ssh.active" "$R/.units/ssh.socket.active"
    mkdir -p "$R/home/tester/.ssh"
    echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAItest tester@ws" >"$R/home/tester/.ssh/authorized_keys"
    stub ssh-keygen 'exit 0'
    run "$SCRIPT" --apply -y --only ssh --harden-ssh --new-host-keys
    [ "$status" -eq 0 ]
    [ "$(grep -c '^systemctl restart ssh$' "$CALLS")" -eq 1 ]
}

@test "undo that leaves sshd down exits 1 instead of claiming success" {
    touch "$R/.units/ssh.active"
    "$SCRIPT" --apply -y --only ssh
    rm -f "$R/.units/ssh.active"
    run "$SCRIPT" --undo -y
    [ "$status" -eq 1 ]
    [[ "$output" == *"sshd is down"* ]]
}

@test "--harden-ssh refuses when the user has no authorized key" {
    touch "$R/.units/ssh.active"
    run "$SCRIPT" --apply -y --only ssh --harden-ssh
    [[ "$output" == *"--harden-ssh refused"* ]]
    [ ! -e "$R/etc/ssh/sshd_config.d/10-keys-only.conf" ]
}

@test "--harden-ssh with a key: password and root login off" {
    touch "$R/.units/ssh.active"
    mkdir -p "$R/home/tester/.ssh"
    echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAItest tester@ws" >"$R/home/tester/.ssh/authorized_keys"
    run "$SCRIPT" --apply -y --only ssh --harden-ssh
    [ "$status" -eq 0 ]
    f="$R/etc/ssh/sshd_config.d/10-keys-only.conf"
    grep -qx 'PasswordAuthentication no' "$f"
    grep -qx 'PermitRootLogin no' "$f"
}

@test "--new-host-keys: old keys replaced, undo puts them back byte for byte" {
    touch "$R/.units/ssh.active"
    stub ssh-keygen '[[ "$1" == -A ]] && for t in rsa ecdsa ed25519; do echo "new $t" >"$D2S_ROOT/etc/ssh/ssh_host_${t}_key"; echo "new $t pub" >"$D2S_ROOT/etc/ssh/ssh_host_${t}_key.pub"; done; exit 0'
    echo "old ed25519" >"$R/etc/ssh/ssh_host_ed25519_key"
    echo "old ed25519 pub" >"$R/etc/ssh/ssh_host_ed25519_key.pub"
    echo "old dsa" >"$R/etc/ssh/ssh_host_dsa_key"
    run "$SCRIPT" --apply -y --only ssh --new-host-keys
    [ "$status" -eq 0 ]
    [ "$(cat "$R/etc/ssh/ssh_host_ed25519_key")" = "new ed25519" ]
    [ ! -e "$R/etc/ssh/ssh_host_dsa_key" ]
    called "ssh-keygen -A"
    called "systemctl restart ssh"
    "$SCRIPT" --undo -y
    [ "$(cat "$R/etc/ssh/ssh_host_ed25519_key")" = "old ed25519" ]
    [ "$(cat "$R/etc/ssh/ssh_host_dsa_key")" = "old dsa" ]
    [ ! -e "$R/etc/ssh/ssh_host_rsa_key" ]
}

# ---------------------------------------------------------------- firewall ----

@test "firewall: refused when your SSH session comes from outside the LAN" {
    export SSH_CONNECTION="10.8.0.2 51000 192.168.1.50 22"
    run "$SCRIPT" --apply -y --only firewall
    [[ "$output" == *"Refused"* ]]
    ! called "ufw --force enable"
    ! called "ufw default deny"
}

@test "firewall: refused for an IPv6 SSH session" {
    export SSH_CONNECTION="fe80::1 51000 fe80::2 22"
    run "$SCRIPT" --apply -y --only firewall
    [[ "$output" == *"IPv6"* ]]
    ! called "ufw --force enable"
}

@test "firewall: from inside the LAN, allows SSH from the LAN then enables" {
    export SSH_CONNECTION="192.168.1.20 51000 192.168.1.50 22"
    echo ufw >>"$R/.pkgs"
    run "$SCRIPT" --apply -y --only firewall
    [ "$status" -eq 0 ]
    called "ufw allow from 192.168.1.0/24 to any port 22 proto tcp"
    called "ufw --force enable"
    # the allow rule goes in before the firewall is switched on
    [ "$(grep -n 'ufw allow' "$CALLS" | cut -d: -f1)" -lt "$(grep -n 'ufw --force enable' "$CALLS" | cut -d: -f1)" ]
    "$SCRIPT" --undo -y
    called "ufw delete allow from 192.168.1.0/24 to any port 22 proto tcp"
    called "ufw disable"
}

# ----------------------------------------------------------------- address ----

@test "--static over SSH is refused" {
    export SSH_CONNECTION="192.168.1.20 51000 192.168.1.50 22"
    run "$SCRIPT" --apply -y --only address --static 192.168.1.60/24 --gateway 192.168.1.1
    [[ "$output" == *"Refused"* ]]
    ! called "nmcli con mod"
}

# ------------------------------------------------------- hostname, backups ----

@test "hostname: edits hosts in place; undo restores both files exactly" {
    cp "$R/etc/hosts" "$BATS_TEST_TMPDIR/hosts.orig"
    run "$SCRIPT" --apply -y --only hostname --hostname pi5
    [ "$status" -eq 0 ]
    [ "$(cat "$R/etc/hostname")" = pi5 ]
    grep -qP '^127\.0\.1\.1\tpi5$' "$R/etc/hosts"
    grep -qP '^127\.0\.0\.1\tlocalhost$' "$R/etc/hosts"
    called "hostnamectl set-hostname pi5"
    "$SCRIPT" --undo -y
    cmp "$R/etc/hosts" "$BATS_TEST_TMPDIR/hosts.orig"
    [ "$(cat "$R/etc/hostname")" = oldname ]
}

# -------------------------------------------------------- wifi and battery ----

@test "wifi: power save off now and in NetworkManager; iwlwifi gets its driver option" {
    mkdir -p "$R/sys/class/net/wlan0/wireless" "$R/sys/bus/pci/drivers/iwlwifi" "$R/etc/NetworkManager"
    ln -s "$R/sys/bus/pci/drivers/iwlwifi" "$R/sys/class/net/wlan0/device-driver-tmp"
    mkdir -p "$R/sys/class/net/wlan0/device"
    ln -s "$R/sys/bus/pci/drivers/iwlwifi" "$R/sys/class/net/wlan0/device/driver"
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    called "iw dev wlan0 set power_save off"
    grep -qx 'wifi.powersave = 2' "$R/etc/NetworkManager/conf.d/99-wifi-powersave-off.conf"
    grep -qx 'options iwlmvm power_scheme=1' "$R/etc/modprobe.d/iwlmvm-power.conf"
}

@test "wifi: a user-only, wallet-password connection goes system-wide; password kept out of logs; undo restores (tc-vmh-01)" {
    nm_stub
    echo "Home Wifi" >"$R/.nm/active"
    echo "correct horse 42" >"$R/.nm/agent-psk"
    run "$SCRIPT" --check
    [[ "$output" == *"FAIL  wifi up with nobody logged in"* ]]
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    called "runuser -u bill -- nmcli -w 20 -e no -s -g 802-11-wireless-security.psk con show Home Wifi"
    [ -z "$(nm_get connection.permissions)" ]
    [ "$(nm_get 802-11-wireless-security.psk-flags)" = 0 ]
    [ "$(nm_get 802-11-wireless-security.psk)" = "correct horse 42" ]
    [ "$(nm_get connection.autoconnect)" = yes ]
    [ "$(nm_get connection.autoconnect-retries)" = 0 ]
    # the saved profile only: never re-activated, so SSH over it stays up
    ! called "nmcli con up"
    ! called "reapply"
    [[ "$output" != *"correct horse"* ]]
    ! grep -rq "correct horse" "$R/var/lib/desktop-to-server"
    run "$SCRIPT" --check
    [[ "$output" == *"OK    wifi up with nobody logged in"* ]]
    run "$SCRIPT" --undo -y
    [ "$status" -eq 0 ]
    [ "$(nm_get connection.permissions)" = user:bill ]
    [ "$(nm_get 802-11-wireless-security.psk-flags)" = 1 ]
    [ "$(nm_get connection.autoconnect-retries)" = -1 ]
}

@test "wifi: a password with ':' and '\\' is stored as is, not as nmcli's escaped form (review)" {
    nm_stub
    echo "Home:5G" >"$R/.nm/active"
    printf '%s\n' 'pa:ss\word1' >"$R/.nm/agent-psk"
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    called "runuser -u bill -- nmcli -w 20 -e no -s -g 802-11-wireless-security.psk con show Home:5G"
    [ "$(nm_get 802-11-wireless-security.psk)" = 'pa:ss\word1' ]
    grep -q '^nm-wifi Home:5G|user:bill|1|yes|-1$' "$R/var/lib/desktop-to-server/manifest"
}

@test "wifi: the password never reaches sudo's command line (sudo logs it) (review)" {
    nm_stub
    echo "Home Wifi" >"$R/.nm/active"
    echo "s3cret-sudo-pass" >"$R/.nm/agent-psk"
    stub sudo '[[ "$1" == -v ]] && exit 0; exec "$@"'
    run env D2S_SUDO=sudo "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    [ "$(nm_get 802-11-wireless-security.psk)" = s3cret-sudo-pass ]
    ! grep '^sudo ' "$CALLS" | grep -q s3cret
}

@test "wifi: an open network (no wireless-security setting) goes system-wide and then checks OK (review)" {
    nm_stub
    echo "Cafe" >"$R/.nm/active"
    rm "$R/.nm/802-11-wireless-security.psk-flags" "$R/.nm/802-11-wireless-security.key-mgmt"
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    ! called "runuser"
    grep -q '^nm-wifi Cafe|user:bill||yes|-1$' "$R/var/lib/desktop-to-server/manifest"
    [ ! -e "$R/.nm/802-11-wireless-security.psk-flags" ]
    run "$SCRIPT" --check
    [[ "$output" == *"OK    wifi up with nobody logged in"* ]]
    run "$SCRIPT" --undo -y
    [ "$(nm_get connection.permissions)" = user:bill ]
    [ ! -e "$R/.nm/802-11-wireless-security.psk-flags" ]
}

@test "wifi: a '|' in the connection name is left alone (it would break the undo line)" {
    nm_stub
    echo "a|b" >"$R/.nm/active"
    run "$SCRIPT" --apply -y --only wifi
    [[ "$output" == *"has a '|' in its name"* ]]
    ! called "nmcli con mod"
}

@test "wifi: password read from KWallet when the agent won't answer outside the desktop session (tc-vmh-01)" {
    nm_stub
    echo "XFSETUP-5BAA" >"$R/.nm/active"
    echo "0b6c3f9e-1111-2222-3333-444455556666" >"$R/.nm/connection.uuid"
    mkdir -p "$R/run/user/1000"; touch "$R/run/user/1000/bus"
    # kwallet-query -r ENTRY -f FOLDER WALLET: the stored map, only for the right entry and bus
    stub kwallet-query '[[ "$2" == "{0b6c3f9e-1111-2222-3333-444455556666};802-11-wireless-security" && "$DBUS_SESSION_BUS_ADDRESS" == unix:path=/run/user/1000/bus && "$QT_QPA_PLATFORM" == offscreen ]] && printf "{\"psk\": \"wallet \\\\\"pass\\\\\" 1\"}"'
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    called "runuser -u bill -- env QT_QPA_PLATFORM=offscreen DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus timeout 20 kwallet-query"
    [ "$(nm_get 802-11-wireless-security.psk)" = 'wallet "pass" 1' ]
    [ "$(nm_get 802-11-wireless-security.psk-flags)" = 0 ]
    [[ "$output" != *"wallet \"pass\""* ]]
}

@test "wifi: no password to be had (no session, no terminal): nothing changed, says why" {
    nm_stub
    echo "Home Wifi" >"$R/.nm/active"
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing changed"* ]]
    ! called "nmcli con mod"
    ! grep -q nm-wifi "$R/var/lib/desktop-to-server/manifest" 2>/dev/null
    [ "$(nm_get connection.permissions)" = user:bill ]
}

@test "wifi: the password typed at the terminal is used when no session has it" {
    nm_stub
    echo "Home Wifi" >"$R/.nm/active"
    run bash -c "printf 'typed-pass-9\n' | D2S_PIPE_ANSWERS=1 '$SCRIPT' --apply -y --only wifi"
    [ "$status" -eq 0 ]
    [ "$(nm_get 802-11-wireless-security.psk)" = typed-pass-9 ]
    [ -z "$(nm_get connection.permissions)" ]
}

@test "wifi: Wi-Fi down and radio off: radio on, saved connections fixed; undo turns the radio back off" {
    nm_stub
    echo disabled >"$R/.nm/radio"
    printf 'Wired connection 1:802-3-ethernet\nHome\\:Net:802-11-wireless\n' >"$R/.nm/list"
    printf '0\n' >"$R/.nm/802-11-wireless-security.psk-flags"
    run "$SCRIPT" --check
    [[ "$output" == *"FAIL  wifi up with nobody logged in"* ]]
    run "$SCRIPT" --apply -y --only wifi
    [ "$status" -eq 0 ]
    called "nmcli radio wifi on"
    called "nmcli con mod Home:Net connection.permissions  connection.autoconnect yes connection.autoconnect-retries 0"
    ! called "runuser"
    [ ! -e "$R/.nm/802-11-wireless-security.psk" ]
    run "$SCRIPT" --check
    [[ "$output" == *"OK    wifi up with nobody logged in"* ]]
    run "$SCRIPT" --undo -y
    [ "$(nm_get radio)" = disabled ]
    [ "$(nm_get connection.permissions)" = user:bill ]
    ! called "nmcli con mod Home:Net connection.permissions user:bill connection.autoconnect yes connection.autoconnect-retries -1 802-11-wireless-security.psk-flags"
}

@test "wifi: systemd-networkd managing wlan0 FAILs --check and is pointed out" {
    nm_stub
    echo "Home Wifi" >"$R/.nm/active"
    printf '\n' >"$R/.nm/connection.permissions"
    printf '0\n' >"$R/.nm/802-11-wireless-security.psk-flags"
    printf '0\n' >"$R/.nm/connection.autoconnect-retries"
    stub networkctl 'echo "  3 wlan0 wlan routable configured"'
    run "$SCRIPT" --check
    [[ "$output" == *"FAIL  wifi up with nobody logged in"* ]]
    run "$SCRIPT" --apply -y --only wifi
    [[ "$output" == *"systemd-networkd manages wlan0"* ]]
    stub networkctl 'echo "  3 wlan0 wlan routable unmanaged"'
    run "$SCRIPT" --check
    [[ "$output" == *"OK    wifi up with nobody logged in"* ]]
}

@test "battery undo: the old threshold goes back (firmware may keep it across boots)" {
    export D2S_INIT=sysvinit
    mkdir -p "$R/sys/class/dmi/id" "$R/sys/class/power_supply/BAT0"
    echo 10 >"$R/sys/class/dmi/id/chassis_type"
    echo 95 >"$R/sys/class/power_supply/BAT0/charge_control_end_threshold"
    "$SCRIPT" --apply -y --only battery
    [ "$(cat "$R/sys/class/power_supply/BAT0/charge_control_end_threshold")" = 80 ]
    "$SCRIPT" --undo -y
    [ "$(cat "$R/sys/class/power_supply/BAT0/charge_control_end_threshold")" = 95 ]
    [ ! -e "$R/etc/udev/rules.d/90-battery-charge-limit.rules" ]
}

@test "console-blank undo re-runs update-grub" {
    mkdir -p "$R/etc/default"
    printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet"\n' >"$R/etc/default/grub"
    echo multi-user.target >"$R/.units/default"
    "$SCRIPT" --apply -y --only headless --console-blank 60
    : >"$CALLS"
    "$SCRIPT" --undo -y
    grep -qx 'GRUB_CMDLINE_LINUX_DEFAULT="quiet"' "$R/etc/default/grub"
    called "update-grub"
}

@test "ssh: declining the server install skips the rest of the step, no abort" {
    # ssh installed but stopped; answer "n". Before the fix, the keepalive was
    # still written and 'systemctl reload ssh' on a stopped service aborted.
    stub systemctl '[[ "$1" == reload || "$1" == is-active ]] && exit 1; exit 0'
    run bash -c "printf 'n\n' | D2S_PIPE_ANSWERS=1 '$SCRIPT' --apply --only ssh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Skipped"* ]]
    [ ! -e "$R/etc/ssh/sshd_config.d/10-server-keepalive.conf" ]
}

@test "--con naming a connection that doesn't exist: clear error, nothing changed" {
    stub nmcli '[[ "$1 $2 $3" == "con show nosuch" ]] && exit 10; exit 0'
    run "$SCRIPT" --apply -y --only address --static 192.168.1.60/24 --gateway 192.168.1.1 --con nosuch
    [ "$status" -eq 2 ]
    [[ "$output" == *"No NetworkManager connection 'nosuch'"* ]]
    ! called "nmcli con mod"
}

@test "battery (systemd laptop): service written and enabled" {
    mkdir -p "$R/sys/class/dmi/id" "$R/sys/class/power_supply/BAT0"
    echo 10 >"$R/sys/class/dmi/id/chassis_type"
    echo 100 >"$R/sys/class/power_supply/BAT0/charge_control_end_threshold"
    run "$SCRIPT" --apply -y --only battery
    [ "$status" -eq 0 ]
    grep -q 'echo 80 > "$f"' "$R/etc/systemd/system/battery-charge-limit.service"
    called "systemctl enable --now battery-charge-limit.service"
}

@test "battery (sysVinit laptop): udev rule, and the cap applied now" {
    export D2S_INIT=sysvinit
    mkdir -p "$R/sys/class/dmi/id" "$R/sys/class/power_supply/BAT0"
    echo 9 >"$R/sys/class/dmi/id/chassis_type"
    echo 100 >"$R/sys/class/power_supply/BAT0/charge_control_end_threshold"
    run "$SCRIPT" --apply -y --only battery --charge-limit 75
    [ "$status" -eq 0 ]
    grep -q 'ATTR{charge_control_end_threshold}="75"' "$R/etc/udev/rules.d/90-battery-charge-limit.rules"
    [ "$(cat "$R/sys/class/power_supply/BAT0/charge_control_end_threshold")" = 75 ]
}

# ------------------------------------------------------------------ dry run ----

@test "updates: the periodic setting goes in a file that sorts after MX's '0' (tc-vmh-01)" {
    echo unattended-upgrades >>"$R/.pkgs"
    mkdir -p "$R/etc/apt/apt.conf.d"
    printf 'APT::Periodic::Unattended-Upgrade "0";\n' >"$R/etc/apt/apt.conf.d/51unattended-upgrades-config"
    apt_config_stub
    run "$SCRIPT" --apply -y --only updates
    [ "$status" -eq 0 ]
    [ -f "$R/etc/apt/apt.conf.d/99desktop-to-server-periodic" ]
    [[ "$output" == *"Security updates on"* ]]
    run "$SCRIPT" --check
    [[ "$output" == *"OK    unattended upgrades on"* ]]
}

@test "updates: MX's everything-origins FAIL --check; apply pins Debian-Security; undo removes the pin (tc-vmh-01)" {
    echo unattended-upgrades >>"$R/.pkgs"
    mkdir -p "$R/etc/apt/apt.conf.d"
    printf 'APT::Periodic::Unattended-Upgrade "1";\n' >"$R/etc/apt/apt.conf.d/20auto-upgrades"
    cat >"$R/etc/apt/apt.conf.d/51unattended-upgrades-origins" <<'EOF'
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=${distro_codename},label=Debian-Security";
    "o=MX repository,a=mx,n=${distro_codename},l=MX repository,c=main";
    "o=Google LLC";
};
EOF
    apt_config_stub
    run "$SCRIPT" --check
    [[ "$output" == *"OK    unattended upgrades on"* ]]
    [[ "$output" == *"FAIL  updates security-only"* ]]
    run "$SCRIPT" --apply -y --only updates
    [ "$status" -eq 0 ]
    [[ "$output" == *"Security updates on"* ]]
    f="$R/etc/apt/apt.conf.d/99desktop-to-server-origins"
    grep -qx '#clear Unattended-Upgrade::Origins-Pattern;' "$f"
    grep -qx '#clear Unattended-Upgrade::Allowed-Origins;' "$f"
    grep -qF '"origin=Debian,codename=${distro_codename}-security,label=Debian-Security";' "$f"
    run "$SCRIPT" --check
    [[ "$output" == *"OK    updates security-only"* ]]
    run "$SCRIPT" --apply -y --only updates
    [[ "$output" == *"security updates only"* ]]
    run "$SCRIPT" --undo -y
    [ ! -e "$f" ]
    [ -f "$R/etc/apt/apt.conf.d/51unattended-upgrades-origins" ]
}

@test "updates: a later file that adds a source back is reported, not called OK" {
    echo unattended-upgrades >>"$R/.pkgs"
    mkdir -p "$R/etc/apt/apt.conf.d"
    printf 'Unattended-Upgrade::Origins-Pattern {\n    "o=Brave Software";\n};\n' >"$R/etc/apt/apt.conf.d/99zz-brave"
    apt_config_stub
    run "$SCRIPT" --apply -y --only updates
    [ "$status" -eq 0 ]
    [[ "$output" == *"still allows non-security sources: o=Brave Software"* ]]
    [[ "$output" != *"Security updates on"* ]]
}

@test "updates: security-only is n/a while unattended-upgrades is off" {
    run "$SCRIPT" --check
    [[ "$output" == *"n/a   updates security-only"* ]]
}

@test "updates check survives a huge apt-config dump (grep -q + pipefail SIGPIPE, tc-vmh-01)" {
    echo unattended-upgrades >>"$R/.pkgs"
    # the match comes first, then 200 KB more: an early-exiting grep would SIGPIPE apt-config
    stub apt-config 'echo "APT::Periodic::Unattended-Upgrade \"1\";"; for ((i = 0; i < 4000; i++)); do echo "Some::Long::Key::Number$i \"padding padding padding padding\";"; done'
    run "$SCRIPT" --check
    [[ "$output" == *"OK    unattended upgrades on"* ]]
}

@test "firewall: an active ufw that already allows SSH from anywhere is left alone (Tailscale, VPN)" {
    export SSH_CONNECTION="2601:803:17e:1cf4::efd 51000 2601:803:17e:1cf4::2 22"
    echo ufw >>"$R/.pkgs"
    printf 'Status: active\n\nTo                         Action      From\n22                         ALLOW       Anywhere\n' >"$R/.ufw"
    run "$SCRIPT" --apply -y --only firewall
    [ "$status" -eq 0 ]
    [[ "$output" == *"left as it is"* ]]
    ! called "ufw allow"
    ! called "ufw default"
}

@test "firewall: a Tailscale login is allowed through, with a tailscale0 rule" {
    export SSH_CONNECTION="100.101.102.103 51000 100.90.1.1 22"
    mkdir -p "$R/sys/class/net/tailscale0"
    echo ufw >>"$R/.pkgs"
    run "$SCRIPT" --apply -y --only firewall
    [ "$status" -eq 0 ]
    called "ufw allow in on tailscale0 to any port 22 proto tcp"
    called "ufw --force enable"
}

@test "--check: autologin desktop is n/a for headless, a watchdog waiting on reboot is PEND" {
    mkdir -p "$R/etc/sddm.conf.d" "$R/etc/systemd/system.conf.d" "$R/dev"
    printf '[Autologin]\nUser=bill\n' >"$R/etc/sddm.conf.d/90-mtw2-autologin.conf"
    touch "$R/dev/watchdog" "$R/etc/systemd/system.conf.d/10-watchdog.conf"
    run "$SCRIPT" --check
    [[ "$output" == *"n/a   boots headless"* ]]
    [[ "$output" == *"PEND  watchdog armed"* ]]
    [[ "$output" == *"reboot when it suits you"* ]]
}

@test "dry run of every step writes nothing and runs no admin command" {
    mkdir -p "$R/sys/class/net/wlan0/wireless" "$R/etc/NetworkManager"
    find "$R" -type f | sort >"$BATS_TEST_TMPDIR/before"
    run "$SCRIPT" --apply -n --hostname pi5 --timezone America/New_York --fail2ban --wol --console-blank 60
    [ "$status" -eq 0 ]
    [[ "$output" == *"Dry run"* ]]
    find "$R" -type f | sort >"$BATS_TEST_TMPDIR/after"
    diff "$BATS_TEST_TMPDIR/before" "$BATS_TEST_TMPDIR/after"
    [ ! -e "$R/var/lib/desktop-to-server" ]
    ! grep -E '^(systemctl (mask|set-default|enable|reload|restart)|ufw (allow|enable|default|--force)|apt-get|nmcli con mod|update-rc.d|pkill|hostnamectl)' "$CALLS"
}
