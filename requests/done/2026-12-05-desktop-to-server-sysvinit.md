# Request (William via Uncle J, 2026-12-05): sysVinit + elogind path for debian-desktop-to-server.md

**Gap:** the guide says MX boots sysVinit by default and "most of this guide needs systemd", but gives no sysVinit
path. William ran it on lvo-330 (MX, sysVinit, ath10k Wi-Fi, TLP installed). The §4 sleep/lid steps
(`systemctl mask`, `/etc/systemd/logind.conf.d`) silently did nothing, and SSH dropped after he was idle.

**Script used:** dma64:/home/bill/lvo-330-powersave-off.txt (copy it in when you pick this up). It does:
elogind sleep.conf `AllowSuspend=no` etc., logind.conf lid/idle ignore (drop-ins + main files), reload,
NM `wifi.powersave = 2`, per-driver Wi-Fi power options, TLP override, ssh keepalives both ways, OK/FAIL checks
without systemctl.

**Run result on lvo-330 (12-05):** suspend/hibernate refused, lid ignored, wifi power save off, sshd + client
keepalive OK. Not yet proven: the lid-closed 30-min SSH test; whether elogind reloaded (both reload paths failed,
see below).

**Lessons for the guide text:**
- `pgrep -x 'elogind(-daemon)?'` fails: procps refuses patterns over 15 chars. Use `pgrep -x elogind-daemon || pgrep -x elogind`.
- `loginctl reload` may not exist on MX's elogind; SIGHUP the daemon instead. Never restart elogind (ends every session).
- Pasting a script with `!!` inside echo strings triggers bash history expansion and garbles lines. Tell readers to
  `bash file`, or avoid `!` in echoes.
- TLP defaults to Wi-Fi power save on battery: a server-on-battery note belongs in §9.
- ath10k: the NetworkManager setting is the whole Wi-Fi fix (no driver option).

**Proposal:** add an "MX on sysVinit" subsection to §4 and §9, plus sysVinit variants of the §14 checks.

---

**Done 2026-12-17** (PR #18, branch `feat/desktop-to-server-script`). `debian-desktop-to-server.md` has a sysVinit +
elogind block wherever the inits differ. elogind drop-ins are `/etc/elogind/{logind,sleep}.conf.d/90-server.conf`,
re-read with `pkill -HUP -x elogind-daemon`. `desktop-to-server.sh` does the same on both inits, with bats tests
for each. lvo-330 has since moved to systemd; the sysVinit path stays on purpose. Still unproven on real MX
sysVinit: whether elogind re-reads on SIGHUP at once, and the 30-minute lid-closed SSH test.
