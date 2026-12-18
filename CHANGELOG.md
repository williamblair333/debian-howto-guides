# Changelog

Notable changes to this collection. Newest first.

This file was started on 2026-08-27, well after the repository itself
(first commit 2026-01-25, 43 commits). Entries before that date are
reconstructed from commit history and are deliberately coarse — the early
history is a long run of `Add files via upload` commits with no detail to
recover.

Format follows [Keep a Changelog](https://keepachangelog.com/) loosely:
**Added** / **Changed** / **Fixed** / **Removed**.

---

## 2026-12-18 — desktop-to-server.sh 1.1.1: Wi-Fi password from KWallet

### Fixed
- On tc-vmh-01, 1.1.0 couldn't get the Wi-Fi password even with bill logged
  in to KDE. `nmcli -s` returns nothing outside the desktop session, because
  NetworkManager asks the KDE agent only on that session's behalf. Seen
  from SSH and from a root unit. It failed safe and changed nothing. The
  script now reads the password from KWallet (`kwallet-query`, over the
  owner's session bus) before falling back to the terminal.

## 2026-12-18 — desktop-to-server.sh 1.1.0: security-only updates, Wi-Fi up with nobody logged in

### Fixed
- §7 said "security updates", but on MX unattended-upgrades took everything MX's
  origin lists allow: every MX repo, Debian `-updates`, Google, Brave, Steam and
  more. tc-vmh-01 upgraded 497 packages that way on 2026-12-18. `--apply` now
  writes `99desktop-to-server-origins`, which uses `#clear` to empty both lists
  and then allows Debian-Security only. A new `--check` line, "updates
  security-only", FAILs on any other source, whichever file adds it. `--undo`
  removes the pin.
- §9 left the Wi-Fi connection tied to the desktop login (`permissions
  user:bill`, password agent-owned in KWallet). When a `wpasupplicant` upgrade
  dropped it, nothing reconnected for an hour. `--apply` now makes each Wi-Fi
  connection system-wide: all users, password kept by NetworkManager,
  autoconnect retried forever, and the radio on. It edits the saved profile
  only, so SSH over Wi-Fi stays up. It gets the password from the owner's
  desktop session or asks at the terminal. If it can't get one, it changes
  nothing. The password never reaches the script's log, the transcript or
  sudo's command log. It is read with `nmcli -e no`, so a `:` or `\` in it
  isn't stored escaped. Each property is read on its own, so open networks
  parse correctly. A new
  `--check` line, "wifi up with nobody logged in", FAILs on a login-tied
  connection, the radio off, or systemd-networkd managing the Wi-Fi interface.
  `--undo` restores the old permissions, password flags, autoconnect and radio.
  Asked for by the Uncle-J-s-Refinery session
  (`requests/inbox/2026-12-18-tc-vmh-01-wifi-drop.md`).

## 2026-12-17 — tmux guide: per-window logging actually logs

### Fixed
- `debian-tmux-motd-setup-guide.md`: the log starter piped pane `.0`. §2 sets
  `pane-base-index 1`, so that pane never exists, and nothing was logged. The
  hook now passes `#{pane_id}`, and the script pipes that pane. An
  `after-new-session` hook also covers each session's first window, which
  `after-new-window` never fired for. Both checked on tmux 3.5a by running the
  guide's own hook and script. Reported by a QF worker session via spore #65.

## 2026-12-17 — desktop-to-server.sh 1.0.0, and a sysVinit path for the server guide

### Added
- `desktop-to-server.sh` 1.0.0 does `debian-desktop-to-server.md` §2–§13 on the
  machine being converted, on systemd or on MX's sysVinit + elogind. `--check`
  (the default) prints OK / FAIL / n/a per item and exits 1 on any FAIL.
  `--apply` shows each change and asks first (`-n` previews, `-y` skips the
  questions). `--undo` replays `/var/lib/desktop-to-server/manifest` and restores
  every file and setting it touched; installed packages stay.
- Lockout guards: the firewall step refuses when your SSH session's address is
  outside `--lan` or is IPv6; `--static` is refused over SSH; `--harden-ssh` is
  refused without an authorized key; every sshd drop-in passes `sshd -t` or is
  removed again.
- `--new-host-keys` replaces the SSH host keys on a machine cloned from a disk
  image (clones share one key). The old keys are kept for `--undo`.
- The headless step is skipped when a display manager (SDDM, LightDM, GDM) has
  autologin configured: that's a desktop meant to run unattended, like the mtw2
  game laptops. `--force` overrides. Sleep targets something else already
  masked are left alone, and `--undo` doesn't unmask them.
- `tests/desktop-to-server.bats`: 49 hermetic tests (fake root, stubbed admin
  commands, sealed `PATH`). `just test`, and `just server` for the script.

### Changed
- `debian-desktop-to-server.md`: a **sysVinit** block wherever the inits differ
  (§1, §2, §4, §5, §6, §7, §11, §13, §14), from the 2026-12-05 lvo-330 run. The
  logind drop-in is now `90-server.conf` (was `10-`): drop-ins are read in name
  order and the last wins, so `10-` could lose to a vendor file. §4 also ignores
  the suspend and hibernate keys. §6 adds SSH keepalive and new host keys for
  clones. §9 adds the TLP override and a per-driver Wi-Fi table.
- §4's two sysVinit sections are now one, "MX on sysVinit". One was this
  branch's elogind section; the other was the 2026-12-05 section below, which
  was written in parallel. The merged section tells the two logind daemons apart
  by what's running: standalone `systemd-logind` (seen on MX 23 KDE) or elogind.
  It uses `90-server.conf` for both (the 12-05 text used `10-`) and points to §9
  for TLP. §14's sysVinit checks cover both daemons. §15 corrects the lvo-330
  claim: its elogind reloads failed, so elogind probably wasn't running.
- The script handles sysVinit with a standalone `systemd-logind`. Before, it
  printed "No elogind" and left sleep allowed. It picks the logind by the
  running daemon first, because MX installs the systemd package even on
  sysVinit. The README's script description now says so too.

### Fixed
- §14's Wi-Fi check passed when any one interface had power save off
  (`grep -qv on`); it now fails if any interface still has it on.
- `ssh-add-host.sh --harden` reloads sshd on sysVinit servers too
  (`service ssh reload` when `systemctl` isn't there).
- With `ssh.socket` active (Debian 13), `systemctl reload ssh` kills sshd:
  after SIGHUP it can't bind port 22 and exits with `fatal: Cannot bind any
  address`. This is Debian bug #1128329. Found on the first real `--apply`, on
  tc-vmh-01. It happened again during `--harden-ssh`. The socket was disabled
  by then, but sshd had been started while the socket was still active. So on systemd, the script and
  `ssh-add-host.sh --harden` now always restart sshd and never reload it.
  Debian's `KillMode=process` keeps open sessions. The script checks that sshd
  is up afterwards; if it isn't, it stops with recovery steps. The §6 warning
  says the same.
- On MX, unattended upgrades stayed off: MX's `51unattended-upgrades-config`
  sets `Unattended-Upgrade "0"` and sorts after `20auto-upgrades`. The setting
  now lives in `99desktop-to-server-periodic`, and the step checks
  `apt-config` afterwards (tc-vmh-01).
- `--check` reported unattended upgrades as FAIL when they were on. The cause:
  `apt-config dump | grep -q` under `pipefail`. `grep -q` exits at the first
  match, `apt-config` gets SIGPIPE, and the pipeline fails. Every check now
  captures the output first, or uses `grep … >/dev/null` (tc-vmh-01).
- The firewall step leaves alone an active ufw that already allows SSH from
  anywhere, and allows SSH on `tailscale0` when Tailscale is present.
- `--check` reports a desktop kept on purpose (display-manager autologin) as
  n/a, and a watchdog waiting on its reboot as PEND, not FAIL.
- `--apply` and `--undo` also write their full output to
  `/var/lib/desktop-to-server/runs.log`, so a run can be read from another
  machine.

## 2026-12-05 — desktop-to-server: a sysVinit path for sleep and lid

### Added
- `debian-desktop-to-server.md` §4 "MX on sysVinit": how to check whether the box
  suspended, how to make the standalone `systemd-logind` (or `elogind`) refuse sleep and
  ignore the lid, the KDE Plasma 5 and Xfce power-manager settings, the TLP Wi-Fi
  override, and the pitfalls hit on the way. §14 gained sysVinit checks. Found on an
  MX 23 KDE laptop (sysVinit) whose SSH kept dropping: §4's `systemctl mask` had
  silently done nothing and the laptop suspended to RAM whenever it was left alone.

---

## 2026-10-25 — kde-bell-mute.sh 2.0.0: a saved setting, not a watcher

### Changed
- `kde-bell-mute.sh` 2.0.0: `--off` / `--on` / `--status` toggle KWin's built-in
  System Bell effect (`[Plugins] systembellEnabled` in `~/.config/kwinrc`) and
  load or unload it live. It's a saved setting, so nothing keeps running. `--off`
  removes the 1.0.0 watcher and autostart entry. Verified by ringing the X bell
  directly with `XkbBell`: no stream with the effect off, a bell stream with it on.
- `kde-kwin-bell-mute.md`: §2 names the effect as the player and adds the
  working row; §3 is the two-command manual fix.

### Removed
- The 1.0.0 watcher (`--install`, `--remove`, `~/.cache/kde-bell-mute.log`).

## 2026-10-25 — kde-bell-mute.sh: silence a KWin bell that won't turn off

### Added
- `kde-kwin-bell-mute.md` — how to find what is dinging (`pactl subscribe`
  plus `dbus-monitor`), the five KDE/X switches that did *not* stop the
  KWin 6.3.6 bell, and the fix.
- `kde-bell-mute.sh` 1.0.0 — mutes each `event.id = "bell"` stream as it
  starts; `--install` (autostart), `--status`, `--remove`. Reconnects after
  an audio-server restart; log capped at 1 MB. `just bell-mute`.
  Verified live: installed, then a KWin bell at 06:35:09 was logged as muted.

## 2026-10-21 — sshfs-add-mount.sh takes a path as the mount point

### Changed
- `sshfs-add-mount.sh` 1.1.0: a third argument containing `/` is the
  mount point, and NAME becomes its last folder. Before, it failed the
  name check (`[FAIL] Name '/home/bill/mnt/dma64' must be letters…`).
  Giving both `-m` and a path is refused. Help text and
  `debian-sshfs-mounts.md` §3 and the README example list updated.
  Verified with a real mount on tc-vmh-03.

## 2026-10-19 — MX 25 first-boot guide: more steps and tools

### Added
- `mx25-first-10-minutes.md` — new §10 time, timezone and hostname;
  §11 Timeshift snapshot before the first upgrade; §14 ufw firewall;
  §15 SSD trim check; §16 journal size cap; §17 zram swap with zstd
  (optional); §18 ed25519 SSH key. Verification block covers all of them.
- §13 tool list: `git`, `plocate`, `ripgrep`, `fd-find`, `fzf`, `bat`,
  `sysstat`, `shellcheck`, `iftop`, `nethogs`, `ethtool`, `nmap`, `zstd`,
  `pigz`, `7zip`, plus the `fdfind`/`batcat` rename note.

### Changed
- Title is now "First 30 Minutes"; filename kept so existing links work.
  Link text in 10 other guides updated. Update System is §12, tools §13.

### Fixed
- §3 ran `visudo` on `/etc/sudoers` and then `chmod` on a
  `/etc/sudoers.d/nopasswd-$USER` file that was never created. Now uses
  `visudo -f /etc/sudoers.d/nopasswd-$USER`.

---

## 2026-10-19 — sshfs mounts guide and script

### Added
- `sshfs-add-mount.sh` — mounts `ALIAS:PATH` at `~/mnt/NAME` with
  `reconnect`, 15 s keepalives, `BatchMode`, `ControlPath=none` and
  `idmap=user`; several named mounts per host. `--persist` writes a
  systemd user service (`Restart=always`, `SuccessExitStatus=1` because
  sshfs exits 1 on a clean stop); `--boot` adds linger. Also `--ro`,
  `--allow-other` (checks `/etc/fuse.conf`), `-o`, `--force`,
  `--umount`, `--remove` (`rmdir` only, never `rm -r`), `--check`,
  `--status`, `-n`. Login and folder checks go over SFTP, so they work
  with a key restricted to `command="internal-sftp"`.
- `debian-sshfs-mounts.md` — mounting by hand, the options and why, an
  SFTP-only key for unattended mounts, the user service line by line,
  linger, why not fstab, safe unmount, troubleshooting.

### Changed
- `README.md` — registered the guide and script; badge 29 guides ·
  768 sections; tags `sshfs`, `systemd`.
- `debian-ssh-client-setup.md` — related-guides link to the sshfs guide.

## 2026-10-19 — Desktop-to-server and SSH client guides

### Added
- `debian-desktop-to-server.md` — making a desktop, laptop or Pi run
  unattended: hostname/mDNS, fixed address, masked sleep targets and lid
  handling, headless boot, SSH + fail2ban (journal backend),
  unattended-upgrades without auto-reboot, ufw (and the Docker bypass),
  Wi-Fi power save, power-loss recovery, laptop charge cap, Pi power and
  SD wear, persistent journal, hardware watchdog, and a one-block verify.
- `debian-ssh-client-setup.md` — ed25519 key, `Include config.d/*` with
  one file per host, `ssh-copy-id`, BatchMode proof, then password login
  off via an early-sorting `sshd_config.d` drop-in.
- `ssh-add-host.sh` — does the SSH guide for one host per run; `-n`,
  `--check`, `--remove`, `--harden` (asks first, reverts on `sshd -t`
  failure, re-tests on a fresh connection).
- `README.md` — registered all three; guide count 28, badge 755 sections.

### Changed
- `debian-wifi-uplink-guide.md` — related-guides link to the server guide.

---

## 2026-10-18 — Wi-Fi rfkill bring-up guide

### Added
- `debian-wifi-rfkill-bringup.md` — getting a Wi-Fi interface from
  `unavailable` to connected: rfkill soft/hard blocks, the Dell
  `dell-wifi` / `phy0` desync, `nmcli` connect, system-wide secrets, the
  KDE tray icon, firmware, and whether the unblock survives a reboot.
  Tested on Debian 11 only.
- `mx25-first-10-minutes.md` — new §9 "Bring Up Wi-Fi", before the update
  step that needs a network.
- `README.md` — registered the guide in the tree, symptom lookup, tested
  environments and tags.

### Changed
- `mx25-first-10-minutes.md` — Update System is now §10, Essential Tools §11.
- `debian-wifi-uplink-guide.md` — points to the new guide when Wi-Fi isn't
  up at all.
- `README.md` — guide count 25 → 26; badge section count corrected from a
  stale 682 to 724.

### Fixed (relative to the draft the guide was written from)
- `--ask` moved before the `nmcli` object, where nmcli parses it.
- Making a tray-created connection system-wide now sets `wifi-sec.psk`
  along with `psk-flags 0`; changing the flags alone leaves no password.
- Module reload removes `iwlmvm` before `iwlwifi`.
- `dmesg` uses `sudo` throughout (Debian restricts it).
- rfkill persistence is scoped to systemd; MX can boot sysVinit.

---

## 2026-10-06 — Server-on-WiFi guide

### Added
- `debian-wifi-uplink-guide.md` — what stops working when a Debian 13
  server's only uplink is WiFi (bridging, macvlan, WoL, interface-pinned
  config), the power-save fix, and a routed `br0` + nftables NAT workaround,
  with a parprouted alternative and a rollback.
- `README.md` — registered the guide in the tree, setup table, symptom
  lookup and tags.

### Fixed (relative to the draft the guide was written from)
- NAT rules live in their own file and unit; restarting `nftables` with
  Debian's `flush ruleset` config would have wiped Docker and libvirt rules.
- Port-forward DNAT limited to `fib daddr type local`, so containers'
  outbound mail is no longer hijacked; forwarded inbound connections are
  now accepted (`ct status dnat`).
- Docker's FORWARD DROP handled with `"ip-forward-no-drop": true`.
- Rollback no longer turns off `ip_forward` (breaks Docker/libvirt), and the
  backup now saves the NetworkManager profiles themselves, not just names.
- Warned against cabling the LAN port to the upstream network (rogue DHCP);
  dnsmasq is DHCP-only (`port=0`) with `bind-dynamic`.
- Predictable interface names instead of `eth0`/`wlan0`; `iwlmvm
  power_scheme=1` replaces the no-op `iwlwifi power_save=0`; parprouted gets
  its missing `ip_forward`, `/32` address and `dhcp-helper` config.

---

## 2026-10-05 — Python guide moves to uv

### Changed
- `debian-python3-setup-guide.md` — rewritten around uv as the default tool:
  projects (`uv init` / `uv add` / `uv run`), CLI tools (`uv tool`, `uvx`),
  other Python versions (`uv python install`), and plain venvs (`uv venv`).
  Poetry moves to an appendix for existing projects, with a Poetry → uv
  migration note. Every command was run on uv 0.10.9 / Poetry 2.3.1.
- `README.md` — updated the guide's description and section count.

### Fixed
- `debian-python3-setup-guide.md` — `poetry shell` no longer exists
  (removed in Poetry 2.0); replaced with `eval "$(poetry env activate)"`.
  Trixie's Python is 3.13, not "3.11+". Dropped the unneeded
  `python3-wheel` / `python3-setuptools` / `python3-pip` installs.

---

## 2026-08-27 — CUPS USB printer serial fix

### Added
- `cups-printer-usb-serial-fix.md` — full write-up of a USB printer that
  prints once, then has to be deleted and re-added after every reboot.
  Covers diagnosis, the one-line fix, new-machine setup, network sharing,
  generalization to other vendors, and the dead ends that were ruled out.
- `cups-usb-printer-fix.sh` — automation for the above.
  Modes: `--check` (cron-safe, writes nothing), `--fix`, `--create`,
  `--test`, `--share`, plus `-n` dry-run and `-p` single-queue.
  Diagnoses first and prompts before writing; logs every change with the
  previous URI to `~/.cache/cups-usb-printer-fix.log` for rollback.

### Changed
- `README.md` — registered both files in the repository tree, the
  symptom→guide table, the Scripts section, and the topic tags.

### Notes
- Root cause: both CUPS backends bake `?serial=` into the device URI at
  discovery time. Some printers report a different USB serial across
  re-enumerations, so the queue resolves to a device that no longer exists.
  Diagnosed on an HP LaserJet Professional P1102w alternating between
  serial tails `PR1a` and `SI1c`.
- Verified on one queue across a printer power-cycle, a machine reboot and
  a USB unplug/replug, spanning two different reported serials.
- CUPS now warns that PPD-based drivers are deprecated and will stop
  working in a future major version. The driverless migration path
  (`ipp-usb`, `ipp://`, `socket://`) is recorded in the guide.

---

## 2026-08-25 — Repository structure

### Added
- Root `README.md` — repository index, guide tables, symptom→guide
  lookup, conventions, tested environments, and topic tags.
- Root `LICENSE`.

### Changed
- Cross-linked every guide with a "Related guides in this repo" footer
  and a "Back to the repository index" link.

### Fixed
- Dead in-page anchors across the collection.

### Removed
- `review/` and `reviewed/` from version control (now gitignored); they
  hold working material that is not part of the published collection.

---

## 2026-06-20 — Backlight

### Added
- `brightness_set_max.sh` — sets backlight to maximum, enforced by a
  systemd unit.

---

## 2026-05-04 — Consolidation

### Changed
- Merged the `claude_help`, `codex`, and `open-webui` collections into
  this repository as subdirectories, each keeping its own README and
  license where they differed.

### Fixed
- Replaced example tokens with placeholders to clear a secret-scanning
  alert. No live credential was ever committed, but the sample values
  were close enough in shape to trip detection.

---

## 2026-01-25 → 2026-05-01 — Initial collection

### Added
The bulk of the guides, uploaded incrementally: MX 25 first-run setup,
Docker, NVIDIA, Python 3 / PEP 668, Remmina, tmux + MOTD, virt-manager,
XRDP, CrowdStrike Falcon, the KDE Plasma 6 migration record, Dolphin
under XFCE, the Chrome/AMD freeze fix, the keyring auto-unlock fix, the
`virsh` reference, and the Linux troubleshooting system prompt.

### Fixed
- Typo in the `network-manager-gnome` package name.
