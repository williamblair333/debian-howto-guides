# Handoff

State of this repository for whoever picks it up next — human or agent.
Updated at the end of each working session.

**Last updated:** 2026-12-18

---

## Current state

**Nothing in flight.** On 2026-12-18 PR #21 and #22 (`desktop-to-server.sh` 1.1.0, then
1.1.1) were merged into main, at `dfdaea8`. The GitHub mirror matched. No PRs are open.

**Done, and verified on tc-vmh-01:** the request
`requests/inbox/2026-12-18-tc-vmh-01-wifi-drop.md` (from the Refinery session). It
explained why that box lost Wi-Fi for an hour.
- **§7 updates:** MX's own lists let unattended-upgrades install everything (497
  packages). `--apply` now writes `99desktop-to-server-origins`, which uses `#clear`
  on the lists and then allows Debian-Security only. A new `--check` line,
  "updates security-only", FAILs on any other source.
- **§9 Wi-Fi:** the connection was tied to bill's KDE login, with its password in
  KWallet. Now it is for all users, the password is kept by NetworkManager,
  autoconnect retries forever, and the radio is on. It changes only the saved
  profile (`nmcli con mod`), so the live link stays up. A new `--check` line,
  "wifi up with nobody logged in", also FAILs when systemd-networkd manages the
  Wi-Fi interface. `--undo` restores everything.
- **Field run:** `sudo systemctl restart wpa_supplicant` dropped the link at
  10:14:46. NetworkManager reconnected on its own at 10:14:52. `--check` there
  shows only "no reboot pending" still FAILing: dbus is waiting for William to
  reboot.
- **1.1.1 came out of that run.** `nmcli -s` returns nothing outside the KDE
  desktop session, even as the owner and over SSH. NetworkManager asks the KDE
  agent only for its own session. 1.1.0 therefore failed safe and changed
  nothing. 1.1.1 reads the password from KWallet (`kwallet-query`, over the
  owner's session bus) first.
- **Tests:** 62/62 bats pass and shellcheck is clean. The 13 new tests fail on the
  old code. A Claude review found 5 bugs, all fixed:
  - `nmcli -g` escaped the password, so it would have been stored wrong.
  - Fields read together shifted for open networks.
  - The password showed in sudo's log.
  - The connection name came back escaped.
  - A `|` in a name broke the undo line.
- **No agy review:** agy was paced every time, and William said to skip it. Codex
  has been out since William's subscription expired, so don't call `ask_codex`.

**Left on tc-vmh-01:** `~/desktop-to-server.sh.1.0.0-old` and
`/root/XFSETUP-5BAA.nmconnection.pre-d2s` (the profile before the change). Both
are safe to delete.

**Next session, most important:** the same as on 12-17 and still not done: run the
sysVinit sleep step on a real MX machine booted with sysVinit (see below). Also
worth doing: an agy review of `wifi_*` and `nm_mod` once it's free.

---

## Previous session (2026-12-17)

On 2026-12-17 PR #18 (`desktop-to-server.sh`) and #19
(tmux logging fix) were merged into main, at `e38e561`. The GitHub mirror
matched. No PRs are open.

**Next session, most important:** run the script's sysVinit sleep step on a real
MX machine booted with sysVinit. Use `--check`, then `--apply --only sleep`,
then `busctl … CanSuspend`, which must print `"na"`. It's tested only against a
fake root. Which logind it picks (a standalone `systemd-logind` or elogind) is
the part most likely to be wrong in the field. Second: the 30-minute
lid-closed SSH test from §15.

**Lesson:** run `git fetch` before branching. This branch was cut from a stale
local main and missed PR #16, which cost a hand-merge of §4.

- `desktop-to-server.sh` 1.0.0: does `debian-desktop-to-server.md` §2–§13 on
  the machine being converted, on systemd or sysVinit + elogind.
  `--check` / `--apply` (`-n`, `-y`) / `--undo`, plus `--new-host-keys` for
  machines cloned from one image (requested by the mtw2 session for
  tc-vmh-01/02, which shared a host key).
- `tests/desktop-to-server.bats`: 49 hermetic tests; `just test`.
- `debian-desktop-to-server.md`: sysVinit blocks throughout. This covers
  `requests/inbox/2026-12-05-desktop-to-server-sysvinit.md` (lvo-330 has since
  moved to systemd; sysVinit stays supported on purpose).
- `STANDARDS.md`: the expert bar, 11 standards and 3 untested ideas. Top open
  gaps: `clean-machine-run` and `lint-gate`.
- `ssh-add-host.sh --harden`: restarts sshd on systemd and reloads it on sysVinit.

**Verified:** shellcheck clean (both scripts). 49/49 bats tests pass.
Mutation checks: the suite fails without `shopt -s lastpipe` (4 tests), with
the stderr-swallowing `exec` (5) and without the decline return in the ssh
step (1). A real `--check` and `--apply -n` on dma64 (a workstation, sudo
disabled) reported correctly and wrote nothing. An agy (Gemini) review found 9
real defects. Seven are fixed outright; two only partly, by choice. `--undo` keeps
`/var/log/journal`, since deleting it deletes logs. It also leaves the services
`--apply` enabled running alongside their packages, since disabling ssh could
lock out the next login. Four fixes have new tests (unknown `--con`, declining
the ssh install, grub and battery undo). The untested five: WoL with no
connection, journald and fail2ban restart on undo, the NTP undo, the ufw
defaults backup, and the Xfce lid tweak gated on a yes. One more claim didn't reproduce:
`set -e` isn't inherited inside `$( )`.

**First real run:** `--apply` on tc-vmh-01, 2026-12-17.
- §2–§5 worked.
- At §6, `systemctl reload ssh` killed sshd because `ssh.socket` held port 22.
  William recovered it and disabled the socket.
- The script now restarts sshd in socket mode and checks that it's still up
  afterwards, with a test and a mutation check.
- The rerun from §7 on is still to do.

**Paused 2026-12-17 ~08:40** (William: stop until the codex/agy quotas are back).
- **Second real run, on tc-vmh-01:** §7–§13 done. On MX, unattended upgrades
  needed the `99desktop-to-server-periodic` file, and it's now live there
  (`apt-config` says "1").
- `--check` then still FAILed it. Cause: `apt-config dump | grep -q` under
  pipefail SIGPIPEs. Fixed locally, with a test that a mutation check confirms
  catches it; 44/44 pass.
- **Resumed 12:03.** The fixed script is on tc-vmh-01. `--check` there: every item
  is OK or n/a, watchdog armed and no reboot pending. The only FAILs are password
  and root login, which need `--harden-ssh`. The CHANGELOG has the pipefail fix.
- **`--harden-ssh` on tc-vmh-01 (12:13, William: "just do it").** `reload` killed
  sshd again, this time with `ssh.socket` disabled. I brought it back from a
  still-open multiplexed session with `reset-failed` and `start`. `sshd -T` now
  shows passwordauthentication, kbdinteractiveauthentication and
  permitrootlogin all `no`. A fresh key login (`ControlPath=none`) works.
- Fix: on systemd, the script and `ssh-add-host.sh --harden` always restart
  sshd and never reload it. 45/45 tests pass. With the old socket-only condition
  put back, 3 tests fail.
- **Root cause confirmed:** Debian bug #1128329.
  - When `ssh.socket` starts sshd, sshd inherits the socket's hold on port 22.
    A SIGHUP re-exec loses it and sshd exits 255, which
    `RestartPreventExitStatus` covers, so systemd leaves it dead.
  - The 12:13 sshd had been started at 08:17:32, while the socket was still
    active (it closed at 08:17:33). The journal shows it listening only on `::`,
    which fits an inherited socket.
  - Test at 12:34: the sshd started at 12:13:50 binds 0.0.0.0 and :: itself.
    Its reload survived, and a fresh login worked.
  - Already reported upstream, so there's nothing to file. Always restarting
    stays the fix.
- Open: the concurrency LOW from the pre-mortem. `--undo` takes no lock, but
  `--apply` does.
- **Merge with main (William: "merge the prs").** This branch had been cut
  from a stale local main, and main had meanwhile gained PR #16 (2026-12-05):
  an MX 23 KDE laptop on sysVinit runs a standalone `systemd-logind`, not
  elogind.
  - The script said "No elogind" there and left sleep allowed. Fixed:
    `logind_kind` goes by the running daemon first, and 3 new tests (48)
    cover it, with mutation checks.
  - The two §4 sysVinit sections were hand-merged into one.
  - §15 now says the 12-05 lvo-330 elogind run probably never reached a
    running elogind, since its reloads failed. elogind is unproven on any MX
    here.
  - Lesson: `git fetch` before branching.

**Not verified:** the sysVinit path on real MX;
the sysVinit watchdog-daemon and chrony steps; whether elogind re-reads its
config on `SIGHUP` at once.

35 tracked markdown documents before this branch (30 guides, counted as in the
README badge), now 7 shell scripts, 2 compose files.

The collection is a set of Debian / MX Linux how-to guides plus a few
standalone utilities. It is documentation-first: scripts exist only where
a guide needed automating.

---

## Completed this session (2026-10-19, second session)

The user wanted a persistent alternative to repeated `scp`. Designed
with them, then built: `sshfs-add-mount.sh` plus `debian-sshfs-mounts.md`.
Design choices they approved: named mounts (several per host), a
systemd **user** service for `--persist`, `--boot` = linger, no fstab.

- **Verified live** against a throwaway sshd (see "Testing sshfs" under
  Next session): mount, `--ro`, `--force`, `--check`, `--status`,
  `--umount`, `--remove`, every refusal path; `--persist` including
  restart after the sshfs process is killed; a key restricted to
  `command="internal-sftp"`. shellcheck 0.11 clean.
- **Two bugs found in testing and fixed:** a clean stop left the unit
  `failed` (sshfs exits 1 on SIGTERM); and `ssh host true` checks would
  have broken on the SFTP-only key the guide recommends, so checks now
  use `sftp -b`.
- **Not verified:** `--boot` across a real reboot (linger was already on
  here), `--allow-other`, a real network drop with `reconnect`.

## Earlier session (2026-10-19)

The user remembered a "convert a desktop/laptop/Pi to a server" guide.
It never existed (checked tracked files, `review/`, memweave, and the
other Gitea repos), so it was written, along with an SSH client guide
and script that the server guide calls at its SSH step.

- **Wi-Fi power save** for the Pi problem that prompted this already
  lived in `debian-wifi-uplink-guide.md` §5. The new guide's §9 links
  there and adds the Pi `brcmfmac` note instead of duplicating it.
- **Verified:** `ssh-add-host.sh` passes `bash -n` and shellcheck 0.11,
  and its argument validation exits 2 before touching `~/.ssh`. The
  server guide's §14 verify block runs on a workstation. logind
  `reload` support confirmed on systemd 257.
- **Not verified:** a live `ssh-add-host.sh` run (the test run in a
  scratch HOME was denied, so nothing touched a real or fake `~/.ssh`),
  and the server guide end-to-end on a real laptop or Pi.

## Previous session (2026-10-18)

Reviewed a handoff and draft from a live Wi-Fi fix on tc-vmh-03 (Dell,
Intel 7260, Debian 11, KDE Plasma 5) and shipped it as
`debian-wifi-rfkill-bringup.md`.

- **Fixed in the draft:** `nmcli --ask` placement; `psk-flags 0` now
  sets the PSK too; `modprobe -r iwlmvm iwlwifi`; `sudo dmesg`;
  rfkill persistence scoped to systemd.
- **Also:** new §9 in `mx25-first-10-minutes.md` (old §9–§10 → §10–§11;
  no anchored links pointed at them); README registration; badge section
  count corrected 682 → 724 (guides only, excluding README, CHANGELOG,
  HANDOFF and `claude_help/` meta files).
- **Not verified:** anything on Debian 13 / MX 25 / Plasma 6 (see Open
  items).

---

## Open items

Nothing is blocked. These are genuinely optional.

| Item | Status |
| :--- | :--- |
| `cups-usb-printer-fix.sh --share` | **Never applied for real** — dry-run only. It opens a network print service, so it was left for the owner to run. |
| `ipp-usb` / Wi-Fi / non-HP printers | Reasoned from the same mechanism, marked as unverified in the guide. Nobody has tested them. |
| CUPS PPD deprecation | `lpadmin -m <ppd>` now warns that drivers "will stop working in a future version of CUPS". Fine on 2.4; CUPS 3.x drops them. Re-prove queues after a major upgrade with `--test`. |
| `debian-wifi-uplink-guide.md` §6–§7 | **Design reviewed, not field-tested.** The nftables file was load-tested in a network namespace only. Run §6 on a real WiFi-only host and update the guide's "Verified vs. not" section. |
| `debian-wifi-rfkill-bringup.md` on Trixie | **Tested on Debian 11 only.** Re-run on Debian 13 / MX 25 (Xfce and Plasma 6): confirm `NetworkManager.state` `WirelessEnabled=`, the Plasma 6 shell restart, and the MX `nm-applet` package name, then update the guide's §9. |
| `ssh-add-host.sh` live run | **Never run against a real host.** Run `./ssh-add-host.sh -n <alias> <ip> <user>` first, then for real against the Pi, then `--harden`; update the SSH guide's §8. |
| `sshfs-add-mount.sh` on a real host | **Tested against a local throwaway sshd only.** Mount from the Pi with `--persist`, pull the network for a minute, confirm it recovers; try `--boot` across a reboot; update the guide's §9. |
| `debian-desktop-to-server.md` / `desktop-to-server.sh` on hardware | **Not field-tested.** On lvo-330 and the Pi: `./desktop-to-server.sh --apply -n`, then `--apply`, reboot, `--check`, then the plug-pull test. Also an MX VM booted with sysVinit (STANDARDS `clean-machine-run`). Fix BIOS setting names in §10 from what you actually see; update §15. |
| `CHANGELOG.md` pre-2026-08 entries | Reconstructed coarsely from commit messages. The early history is `Add files via upload` with no detail to recover. Not worth backfilling further. |

---

## Things that will bite you

- **jdocmunch reports 3 broken links that aren't broken.** Two are
  footnote definitions (`[^osha]`, `[^1]`) misread as links; the third is
  an emoji-heading anchor that keeps U+FE0F on purpose. Don't "fix" them.
- **The printer's USB serial is not stable.** It alternates between tails
  `PR1a` and `SI1c` on the test hardware. Any queue created from GUI
  discovery will re-bake a serial into the URI and reintroduce the bug.
  After using a GUI printer tool, run `./cups-usb-printer-fix.sh --check`.
- **`lpinfo -v` resets HP USB devices.** The kernel `devnum` will jump
  every time you probe. This is caused by your own probe, not by failing
  hardware — do not chase it. Poll sysfs passively to tell real churn from
  probe-induced churn.
- **`review/` and `reviewed/` are gitignored.** They exist on disk and hold
  working material, including a FUTO self-hosting assessment. They are
  invisible to git and to any indexing tool that respects `.gitignore`, so
  a search that comes back empty is not proof the material is absent.
- **The remote is Gitea, not GitHub.** `gh pr create` does not work. Open
  PRs through the API at `http://10.0.0.100:3000`, authenticating with the
  token from the git credential helper.

---

## Conventions worth keeping

- Every guide ends with a "Related guides in this repo" section and a link
  back to `README.md`. New guides should do the same.
- New guides get registered in `README.md`: the repository tree, the
  relevant guide table, the symptom→guide lookup, and the topic tags.
  For a troubleshooting guide the guide table *is* the symptom lookup,
  so that's three places. Bump the intro count and the badge too.
- Don't link to a guide's H1 when it starts with an emoji: the generated
  anchor gets a leading hyphen and differs between renderers.
- Guides distinguish **verified** from **extrapolated**. If something was
  not tested on real hardware, say so in the guide rather than presenting
  it as equally proven.
- Scripts are diagnose-first: they show what they would change and prompt
  before writing, with a `-n` dry-run and a rollback path.

---

## Next session

No pending work. Best next step: take the Pi through
`debian-desktop-to-server.md`, using `ssh-add-host.sh` at §6, and
record what really happened in both guides' "Verified vs. not"
sections. If a WiFi-only Debian host is available, also field-test
`debian-wifi-uplink-guide.md` §6.

The credential-guard hook blocks any shell command whose text contains
`.ssh`, even a scratch `HOME`. Test `ssh-add-host.sh` by hand, or ask
the user to run it with `!`.

**Testing sshfs (or anything SSH) without touching `~/.ssh`:** a daemon
`sshd` as a normal user fails here (startup-pipe reset), but
`ProxyCommand /usr/sbin/sshd -i -f <scratch sshd_config>` spawns one
sshd per connection and works. Put the host in a scratch `ssh_config`
and a `bin/ssh` wrapper (`exec /usr/bin/ssh -F <cfg> "$@"`) first on
`PATH`; sshfs and the script's `sftp -S` both pick it up. For
`--persist`, add `-o ssh_command=<wrapper>` so the unit uses it too.
Keep `ControlPath` under 108 bytes — the scratchpad path is too long.
Never `pkill -f` a pattern that appears in your own command line.

Testing nftables changes without root: `unshare -rn nft -f <file>` loads
a ruleset into a throwaway namespace — useful for syntax and reload checks.

If the printer misbehaves again, start with `lpstat -v HPLJ` — if a
`?serial=` has reappeared in the URI, something re-added the queue through
a GUI, and `./cups-usb-printer-fix.sh --fix` restores it.
