# 🖥️ Turning a Desktop, Laptop or Raspberry Pi into an Always-On Server

> **Purpose**: take a machine built to be used in front of you, and make it run unattended: no sleep, no desktop, reachable by SSH, back up by itself after a power cut, patched, and diagnosable when it does die.
> **Audience**: anyone repurposing an old PC, a laptop or a Pi as a home server.
> **Scope**: Debian 13 (Trixie), MX 23/25 and Raspberry Pi OS (Bookworm / Trixie), on **systemd** or on MX's default **sysVinit**. On sysVinit, sleep is handled either by elogind or by a `systemd-logind` running on its own. NetworkManager for networking. Where the two inits differ, each step has a **sysVinit** block after the systemd one. On sysVinit, §4's systemd steps silently do nothing: see [MX on sysVinit](#mx-on-sysvinit-stop-sleep-without-systemd).
> **SSH from your workstation**: [debian-ssh-client-setup.md](debian-ssh-client-setup.md).
> **Script**: [`desktop-to-server.sh`](desktop-to-server.sh) does §2–§13 for you, on either init, and checks §14.

Run §1–§13 on the box being converted, in order. §14 checks all of it in one block. Hardware-specific steps are marked **Laptop** or **Pi**.

**Or let the script do it.** Copy it to the box and run it there:

```bash
./desktop-to-server.sh                 # --check: what's still missing, OK / FAIL / n/a per item
./desktop-to-server.sh --apply -n      # what --apply would change, changing nothing
./desktop-to-server.sh --apply         # each step shows its change and asks first
./desktop-to-server.sh --apply --yes   # same, answering yes to every step (-y)
./desktop-to-server.sh --undo          # put back every file and setting --apply changed
```

Each step is idempotent, so a second run changes nothing. It refuses the steps that could cut off an SSH session: a firewall that doesn't cover your address, a new static address, and turning off password login without a key. `--help` lists the settings (`--hostname`, `--timezone`, `--harden-ssh`, `--lan`, `--static`, …).

> [!TIP]
> Pasting long blocks into an interactive shell can go wrong: bash expands `!` inside double quotes as history (`!!` becomes your last command). Save a block to a file and run `bash file`, or use the script.

> [!IMPORTANT]
> Several steps change sleep, boot target and firmware settings. None of them need a reboot to be *written*, but some only take effect after one. The guide says where. **You** do the reboot.

---

## 1. Before you start

```bash
cat /etc/os-release | head -3
ps -p 1 -o comm=                    # systemd, or init = sysVinit (MX default)
ip -br addr                         # current interfaces and addresses
```

`init` means sysVinit: use the **sysVinit** blocks below. On MX you can instead boot systemd (pick it in the GRUB menu, or set it as the default in MX Boot Options) and follow the main path.

Keep a console (keyboard and monitor, or the Pi's HDMI) available until §6 is done. If SSH breaks halfway, that's how you get back in.

---

## 2. Hostname and time

```bash
sudo hostnamectl set-hostname pi5          # short, lowercase, no dots
sudo sed -i "s/^127\.0\.1\.1.*/127.0.1.1\tpi5/" /etc/hosts
hostnamectl
timedatectl                                 # "System clock synchronized: yes", "NTP service: active"
sudo timedatectl set-timezone America/New_York   # if wrong; list with: timedatectl list-timezones
```

A wrong clock breaks TLS, apt and log correlation. If NTP shows `inactive`: `sudo apt install --yes systemd-timesyncd`.

**sysVinit**: `hostnamectl` and `timedatectl` need systemd. Use the files directly, and chrony for time:

```bash
echo pi5 | sudo tee /etc/hostname && sudo hostname pi5
sudo sed -i "s/^127\.0\.1\.1.*/127.0.1.1\tpi5/" /etc/hosts
sudo ln -sfn /usr/share/zoneinfo/America/New_York /etc/localtime
echo America/New_York | sudo tee /etc/timezone
sudo apt install --yes chrony && sudo service chrony start
chronyc tracking | grep 'Leap status'      # "Normal" once synchronized
```

**mDNS** lets every machine on the LAN reach it as `pi5.local` without a DNS server:

```bash
sudo apt install --yes avahi-daemon        # on the server (Pi OS already has it)
sudo apt install --yes libnss-mdns         # on each client that should resolve .local
```

---

## 3. Give it a fixed address

Your SSH config ([client guide §4](debian-ssh-client-setup.md#4-a-host-entry)) and any port forwards point at an address. It must not change.

**Preferred: DHCP reservation on the router.** Map the server's MAC to an IP in the router's DHCP settings. Nothing changes on the server, and the router stays the one place addresses are managed.

```bash
ip -br link        # MAC address of the interface you'll use
```

**Alternative: static on the server**, with NetworkManager. Running this over SSH drops your session when the address changes. Do it from the console, or use the new address to reconnect.

```bash
nmcli -f NAME,DEVICE,TYPE con show
CON="Wired connection 1"                        # change me
sudo nmcli con mod "$CON" ipv4.method manual \
    ipv4.addresses 192.168.1.50/24 ipv4.gateway 192.168.1.1 ipv4.dns 192.168.1.1
sudo nmcli con up "$CON"
```

Pick an address **outside** the router's DHCP pool, or the router will eventually hand it to something else.

---

## 4. Never sleep

A desktop or laptop suspends after idle time, on lid close, or when the power button is pressed. A server must do none of these.

**Block every sleep state** at the systemd level. This wins over any desktop power manager, which has to ask systemd to suspend:

```bash
sudo systemctl mask sleep.target suspend.target hibernate.target \
    hybrid-sleep.target suspend-then-hibernate.target
```

**Laptop: ignore the lid**, and tell `logind` not to act on idle:

```bash
sudo mkdir -p /etc/systemd/logind.conf.d
sudo tee /etc/systemd/logind.conf.d/90-server.conf >/dev/null <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
IdleAction=ignore
EOF
sudo systemctl reload systemd-logind
```

On Debian 13 (systemd 257), `reload` re-reads the file without ending sessions. If `reload` is refused on an older release, the setting applies at next boot. The `90-` prefix matters: drop-ins from `/usr/lib` and `/etc` are read together in name order and the last one wins, and packages use `10-`…`40-`.

**Screen**: after §5 there's only a text console, and it may never blank (`cat /sys/module/kernel/parameters/consoleblank` prints `0`). To turn the panel off after a minute, add `consoleblank=60` to the kernel command line (§5 shows where).

Check: `systemctl status sleep.target` must say `masked`. `systemctl suspend` must fail with `Unit suspend.target is masked`.

> [!NOTE]
> Undo: `sudo systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target` and delete the logind drop-in.

### MX on sysVinit: stop sleep without systemd

On MX booted with sysVinit, `systemctl mask` does nothing, and nothing says so: there is no systemd to refuse the sleep target. The box still suspends. Found on an MX 23 KDE laptop that kept dropping SSH: syslog showed `PM: suspend entry (deep)` every time it was left alone, with a Wi-Fi `DEAUTH_LEAVING` three seconds before each one.

**Did it sleep?** This is the first thing to check when SSH drops on a laptop:

```bash
sudo grep -h 'PM: suspend entry' /var/log/syslog /var/log/kern.log | tail -n 5
```

**Which logind asks for sleep?** The desktop's power manager asks logind to suspend over D-Bus, and nothing is logged before the suspend except the network going down. On sysVinit, MX runs one of two:

```bash
pgrep -a logind
```

| `pgrep -a logind` shows | Seen on | Its folders |
|---|---|---|
| `/lib/systemd/systemd-logind` | an MX 23 KDE laptop, 2026-12-05 (`CanSuspend` went from `yes` to `na`) | `/etc/systemd/sleep.conf.d/`, `/etc/systemd/logind.conf.d/` |
| `elogind-daemon` or `elogind` | sysVinit systems with the `elogind` package. Not yet seen running on MX here | `/etc/elogind/sleep.conf.d/`, `/etc/elogind/logind.conf.d/` |

MX installs the systemd package even when it boots sysVinit, so finding `/lib/systemd/systemd-logind` on disk proves nothing. Go by what's **running**.

**1. Make logind refuse sleep and ignore the lid.** Set `D` to the folder root from the table, `systemd` or `elogind`. The keys are the same for both:

```bash
D=systemd        # or: D=elogind
sudo mkdir -p /etc/$D/sleep.conf.d /etc/$D/logind.conf.d
sudo tee /etc/$D/sleep.conf.d/90-server.conf >/dev/null <<'EOF'
[Sleep]
AllowSuspend=no
AllowHibernation=no
AllowHybridSleep=no
AllowSuspendThenHibernate=no
EOF
sudo tee /etc/$D/logind.conf.d/90-server.conf >/dev/null <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
IdleAction=ignore
EOF
sudo pkill -HUP -x systemd-logind || sudo pkill -HUP -x elogind-daemon || sudo pkill -HUP -x elogind
busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend
```

The last line must print `s "na"`. `s "yes"` means the re-read didn't take: reboot once and check again.

- **Never restart logind.** That ends every login session, including the one you're typing in. `SIGHUP` re-reads the config.
- `90-`, not `10-`: drop-ins are read in name order and the last one wins, so a `90-` file beats any package's.
- **acpid** can suspend on the lid by itself, going around logind. `grep -il lid /etc/acpi/events/*`: if a match calls `pm-suspend` or similar, comment out its `action=` line.

**2. Turn off the desktop's own sleep.** Belt and braces, and it stops the "suspending in 60 s" prompts:

- **KDE Plasma 5** (MX 23): in `~/.config/powermanagementprofilesrc`, for each of `AC`, `Battery`, `LowBattery`, remove the `SuspendSession` group's keys and set `HandleButtonEvents` `lidAction=0`:

  ```bash
  for p in AC Battery LowBattery; do
    kwriteconfig5 --file powermanagementprofilesrc --group $p --group SuspendSession --key idleTime --delete
    kwriteconfig5 --file powermanagementprofilesrc --group $p --group SuspendSession --key suspendType --delete
    kwriteconfig5 --file powermanagementprofilesrc --group $p --group HandleButtonEvents --key lidAction 0
  done
  qdbus org.kde.Solid.PowerManagement /org/kde/Solid/PowerManagement refreshStatus
  ```

  Run it as the desktop user inside the Plasma session (a Konsole), not over SSH.
- **Xfce**: Settings → Power Manager, set "When laptop lid is closed" to *Switch off display* and system sleep to *Never*. Its power manager can also hold the lid for itself. Hand that back to logind, as your user and not root: `xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/logind-handle-lid-switch -n -t bool -s true`. Check the desktop first (`echo $XDG_CURRENT_DESKTOP`), because `xfconf-query` exists only on Xfce.

**3. TLP** turns Wi-Fi power save back on when on battery. §9 has the override.

> [!NOTE]
> Undo: delete the two `90-server.conf` files, then send logind `SIGHUP` again.

`desktop-to-server.sh` does step 1 for whichever logind is running, and `--check` reads the same files back.

**Pitfalls seen on the way:**

- `pgrep`/`pkill -x` refuse patterns longer than 15 characters, so `pgrep -x 'elogind(-daemon)?'` matches nothing. Use one plain name per call.
- Pasting a block that contains `!` inside double quotes triggers bash history expansion and garbles lines. Save multi-line fixes to a file and run `bash file`.
- Some terminals join pasted lines. One command per paste, or a file.
- `ath10k_pci … PCIe Bus Error: severity=Corrected` and `failed to load … firmware-6.bin` on a QCA9377 are normal and unrelated to the drops.

---

## 5. Boot without a desktop

The desktop uses RAM and CPU, and runs things you don't want unattended (update notifiers, sleep timers, screen lockers).

**Skip this step** if the machine's job needs the desktop, e.g. a kiosk or a game box that logs a user in automatically. Then autologin is set in the display manager: `[Autologin] User=` in `/etc/sddm.conf.d/`, `autologin-user=` for LightDM, `AutomaticLoginEnable=true` for GDM. The script skips this step when it finds one (`--force` overrides). Everything else in this guide still applies.

```bash
sudo systemctl set-default multi-user.target
systemctl get-default          # multi-user.target
```

Takes effect at next boot. The desktop is still installed; `sudo systemctl isolate graphical.target` starts it once, and `sudo systemctl set-default graphical.target` brings it back permanently.

**sysVinit**: there are no targets. Stop the display manager from starting at boot:

```bash
DM=$(basename "$(cat /etc/X11/default-display-manager)")   # lightdm on MX Xfce, sddm on KDE
sudo update-rc.d "$DM" disable
ls /etc/rc2.d/ | grep "$DM"        # K01lightdm, not S01lightdm
```

`sudo service "$DM" start` starts the desktop once; `sudo update-rc.d "$DM" enable` brings it back.

Remove it entirely only once the server has run headless for a while and you're sure. Purging task-* metapackages can pull out more than you expect, so read `apt`'s list before saying yes.

**Kernel command line** (for `consoleblank=` and similar):

| Hardware | File | Then |
| :--- | :--- | :--- |
| PC / laptop | `GRUB_CMDLINE_LINUX_DEFAULT=` in `/etc/default/grub` | `sudo update-grub` |
| Pi | the single line in `/boot/firmware/cmdline.txt` | nothing; read at boot |

**Pi**: Raspberry Pi OS **Lite** has no desktop at all. For a fresh Pi server, flash Lite, and set hostname, user, SSH key and Wi-Fi in Raspberry Pi Imager's settings before writing the card.

---

## 6. SSH server

```bash
sudo apt install --yes openssh-server
sudo systemctl enable --now ssh
systemctl is-active ssh       # active
```

**sysVinit**: `sudo update-rc.d ssh enable && sudo service ssh start`, and `sudo service ssh reload` wherever this guide says `systemctl restart ssh`.

> [!WARNING]
> **On systemd, never `reload` ssh. It can kill sshd.** When `ssh.socket` starts sshd, sshd inherits the socket's hold on port 22. A reload sends SIGHUP, sshd restarts itself, loses that hold and exits with `fatal: Cannot bind any address`. Because that exit code is 255, systemd doesn't restart it. This is [Debian bug #1128329](https://bugs.debian.org/1128329). Disabling the socket isn't enough: an sshd started while the socket was active still dies on its next reload. On tc-vmh-01 (Debian 13, OpenSSH 10.0) it happened twice on 2026-12-17. A reload worked there once sshd had been restarted with the socket off.
> - Use `sudo systemctl restart ssh`. Open sessions survive it, because Debian's `ssh.service` has `KillMode=process`.
> - Already dead: `sudo systemctl reset-failed ssh && sudo systemctl start ssh`. If that says `Cannot bind any address`, `sudo systemctl restart ssh.socket`. Your open sessions keep working meanwhile.
>
> The script and `ssh-add-host.sh --harden` both restart, and the script checks that sshd is up afterwards.

**Keepalive**, so an idle session over Wi-Fi, NAT or a VPN stays up and a dead one gets cleaned up instead of hanging:

```bash
printf 'ClientAliveInterval 30\nClientAliveCountMax 6\n' | sudo tee /etc/ssh/sshd_config.d/10-server-keepalive.conf
sudo sshd -t && sudo systemctl restart ssh      # -t first: a typo here must not take sshd down
                                                # restart, never reload (warning above)
```

**Cloned from an image?** Every clone has the same SSH host keys, so a client can't tell the machines apart, and one machine can impersonate another. Make new ones on each clone, once:

```bash
sudo rm /etc/ssh/ssh_host_*
sudo ssh-keygen -A                 # new rsa, ecdsa and ed25519 keys
sudo sshd -t && sudo systemctl restart ssh  # restart, never reload
```

Open sessions stay up. Each client then warns that the key changed, once: clear the old one with `ssh-keygen -R <host>` and reconnect. The script does this with `--new-host-keys`, keeping the old keys so `--undo` can restore them.

Then, **from your workstation**, follow [debian-ssh-client-setup.md](debian-ssh-client-setup.md), or run:

```bash
./ssh-add-host.sh pi5 192.168.1.50 bill
```

Once key login works, turn off password login ([client guide §6](debian-ssh-client-setup.md#6-turn-off-password-login-on-the-server), or `--harden`). Do that before §8 opens anything to the network.

**Brute-force protection** (fail2ban). Debian 12+ logs to the journal, not `/var/log/auth.log`, so fail2ban must be told to read the journal:

```bash
sudo apt install --yes fail2ban python3-systemd
sudo tee /etc/fail2ban/jail.d/10-sshd-journal.local >/dev/null <<'EOF'
[sshd]
enabled = true
backend = systemd
EOF
sudo systemctl restart fail2ban
sudo fail2ban-client status sshd     # "Currently banned" etc.; an error here means the jail didn't load
```

On a LAN-only box with password login off, fail2ban is optional. It matters when port 22 is forwarded from the internet.

**sysVinit**: there's no journal to read. Install `rsyslog` (it writes `/var/log/auth.log`) and use `backend = auto` with `logpath = /var/log/auth.log` instead of `backend = systemd`.

---

## 7. Security updates without you

```bash
sudo apt install --yes unattended-upgrades apt-listchanges
sudo tee /etc/apt/apt.conf.d/99desktop-to-server-periodic >/dev/null <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
sudo tee /etc/apt/apt.conf.d/52unattended-upgrades-local >/dev/null <<'EOF'
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
EOF
sudo tee /etc/apt/apt.conf.d/99desktop-to-server-origins >/dev/null <<'EOF'
#clear Unattended-Upgrade::Origins-Pattern;
#clear Unattended-Upgrade::Allowed-Origins;
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
    "origin=Debian,codename=${distro_codename},label=Debian-Security";
};
EOF
apt-config dump | grep 'Periodic::Unattended-Upgrade'     # must say "1"
apt-config dump | grep -E 'Unattended-Upgrade::(Origins-Pattern|Allowed-Origins)::'   # every line must say security
sudo unattended-upgrade --dry-run --debug 2>&1 | grep -E 'Allowed origins|Packages that will be upgraded'
```

- **Why `99`, not Debian's usual `20auto-upgrades`:** apt reads `/etc/apt/apt.conf.d/` in name order and the last value wins. MX ships `02periodic` and `51unattended-upgrades-config`, and both set `Unattended-Upgrade "0"`. A `20` file loses to `51`, and nothing reports it (seen on tc-vmh-01, 2026-12-17). The `apt-config` line is the real check. The MX Updater's auto-update toggle edits `51…`, so with this file in place that toggle no longer turns it off.

- **Security updates only, on MX too.** Debian's default list is security-only, but MX's `51unattended-upgrades-origins` and `-default-origins` allow Debian `-updates`, every MX repo, and the third-party repos (Google, Brave, Steam, Dropbox, TeamViewer). On tc-vmh-01 that upgraded 497 packages unattended on 2026-12-18, `wpasupplicant` among them, and the Wi-Fi went down for an hour (§9). The lists add up across files, so a later file can't just set a new one. `#clear` is the only way to empty a list (`man apt.conf`). MX rewrites its `51…` files on updates, so the pin goes in a `99` file that sorts after them. Everything else waits for a manual `apt upgrade`. Raspbian (32-bit Pi OS) has no separate security suite, so the script leaves its list alone there.
- `Automatic-Reboot "false"`: kernel and libc updates install but don't apply until a reboot. When one is waiting, `/var/run/reboot-required` exists. Check for it when you log in, and reboot at a time you choose.
- Logs: `/var/log/unattended-upgrades/`.
- **sysVinit**: apt's systemd timers don't run. The daily run comes from cron instead (`/etc/cron.daily/apt-compat`), so `cron` must be installed and running: `sudo apt install --yes cron && sudo service cron start`.

---

## 8. Firewall

Allow SSH from your LAN only, deny other inbound, allow all outbound:

```bash
sudo apt install --yes ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from 192.168.1.0/24 to any port 22 proto tcp     # your LAN; change me
sudo ufw enable                                                  # prompts once; your SSH session survives
sudo ufw status verbose
```

Open each service you add the same way: `sudo ufw allow from 192.168.1.0/24 to any port 8080 proto tcp`.

Over SSH, check that your own address is inside that network first: `echo $SSH_CONNECTION` prints it as the first field. If you're coming in over a VPN or from another subnet, ufw cuts you off as soon as it's enabled. The script refuses in that case. ufw works the same on sysVinit.

- **Tailscale**: logins arrive on `tailscale0` from `100.64.0.0/10`, not from your LAN. Allow them too: `sudo ufw allow in on tailscale0 to any port 22 proto tcp`. The script adds this rule when `tailscale0` exists.
- **ufw already on?** Check `sudo ufw status` first. If it already allows 22 from Anywhere, someone chose that, perhaps for Tailscale or a VPN, and the script leaves it alone. Narrowing it is your call. Keep a rule for every way you log in.

> [!WARNING]
> **Docker bypasses ufw.** A container port published with `-p 8080:8080` is reachable from anywhere ufw would have blocked, because Docker inserts its own rules ahead of ufw's. Publish to a specific address (`-p 192.168.1.50:8080:8080`) or `127.0.0.1`, and put a reverse proxy in front. See [Docker setup](debian-docker-setup-guide.md).

---

## 9. Wi-Fi servers

Wired is better: lower latency, no power-save stalls, and bridged VMs work. If Wi-Fi is the only option:

- **Turn off Wi-Fi power save.** It's what makes inbound SSH lag by seconds and sessions drop. Full fix: [uplink guide §5](debian-wifi-uplink-guide.md#5-required-fix-disable-wifi-power-save). Short version, for any NetworkManager system including the Pi:

  ```bash
  sudo tee /etc/NetworkManager/conf.d/99-wifi-powersave-off.conf >/dev/null <<'EOF'
  [connection]
  wifi.powersave = 2
  EOF
  sudo systemctl restart NetworkManager
  iw dev wlan0 get power_save        # Power save: off  (interface name: ip -br link)
  ```

  Restarting NetworkManager drops Wi-Fi for a few seconds. Over SSH, apply it to the running link instead and let the file cover the next connect: `sudo iw dev wlan0 set power_save off`. On sysVinit: `sudo service network-manager restart`.

- **Driver-level power saving**, below NetworkManager, applies at next boot. Find the driver with `basename "$(readlink -f /sys/class/net/wlan0/device/driver)"`:

  | Driver | File | Line |
  | :--- | :--- | :--- |
  | `iwlwifi` (Intel) | `/etc/modprobe.d/iwlmvm-power.conf` | `options iwlmvm power_scheme=1` |
  | `rtw88_*` (Realtek) | `/etc/modprobe.d/rtw88-power.conf` | `options rtw88_core disable_lps_deep=Y` and `options rtw88_pci disable_aspm=Y` |
  | `8821ce` (Realtek, out of tree) | `/etc/modprobe.d/8821ce-power.conf` | `options 8821ce rtw_power_mgnt=0 rtw_enusbss=0` |
  | `ath10k_pci` (Qualcomm), `brcmfmac` (Pi) | — | none needed: the NetworkManager setting is the whole fix (seen on lvo-330, ath10k) |

- **Laptop with TLP**: TLP turns Wi-Fi power save back **on** whenever the laptop runs on battery, which for a laptop server is every power cut. It also autosuspends USB devices (Wi-Fi dongles, disks). Override both:

  ```bash
  printf 'WIFI_PWR_ON_AC=off\nWIFI_PWR_ON_BAT=off\nUSB_AUTOSUSPEND=0\n' | sudo tee /etc/tlp.d/90-server-wifi.conf
  sudo tlp start
  ```

- **Make the connection come up with nobody logged in.** A Wi-Fi network you joined from the desktop belongs to your login. Its `connection.permissions` is `user:YOU`, and its password sits in the desktop wallet (`psk-flags 1`, agent-owned). It comes up only while that desktop session runs and can unlock the wallet. At a text console, over SSH or after a headless boot, it stays down. When it drops, NetworkManager can't get the password to reconnect. On tc-vmh-01 (2026-12-18), an unattended `wpasupplicant` upgrade restarted the supplicant. NetworkManager went `supplicant-failed`, then `disconnected`, and stayed there for an hour until someone clicked it in Plasma. Make it a system connection, with the password kept by NetworkManager and autoconnect retried forever:

  ```bash
  nmcli -g connection.permissions,802-11-wireless-security.psk-flags con show "MyWifi"   # user:you / 1 = tied to a login
  sudo nmcli con mod "MyWifi" connection.permissions "" connection.autoconnect yes \
      connection.autoconnect-retries 0 802-11-wireless-security.psk-flags 0 \
      802-11-wireless-security.psk 'the-wifi-password'
  sudo nmcli radio wifi on
  ```

  `con mod` changes the saved profile, not the live link, so it's safe over SSH. The password then lives in `/etc/NetworkManager/system-connections/` (root only, mode 600). The script reads it from KWallet over your desktop session's bus while you're logged in to KDE, or asks for it at the terminal. `nmcli -s` alone won't work from SSH, even as you: NetworkManager asks the desktop's agent only on behalf of the desktop session. If it can't get the password, it changes nothing. If `systemd-networkd` also runs, `networkctl list` must show the Wi-Fi interface as `unmanaged`. Otherwise two managers fight over it.

- **Pi**: the onboard Broadcom chip (`brcmfmac`) has power save **on** by default, and Pi servers on Wi-Fi are where it bites most. The NetworkManager drop-in above covers Raspberry Pi OS Bookworm and later. The uplink guide's Intel `iwlmvm` step does not apply to a Pi.
- What else breaks on Wi-Fi (bridged VMs, macvlan containers, Wake-on-LAN): [debian-wifi-uplink-guide.md](debian-wifi-uplink-guide.md).
- Wi-Fi shows `unavailable`: [debian-wifi-rfkill-bringup.md](debian-wifi-rfkill-bringup.md).

---

## 10. Come back after a power cut

| Hardware | Setting | Where |
| :--- | :--- | :--- |
| Desktop PC | **Restore on AC power loss** = *Power On* (also called *AC Power Recovery*, *After Power Failure*, *AC Back*) | BIOS/UEFI setup, usually under Power or Advanced |
| Laptop | The battery rides out short cuts. For long ones that drain it: **Power on with AC attach** (Lenovo), **Wake on AC** (Dell), where offered | BIOS/UEFI setup; many laptops don't have it |
| Pi | Boots whenever power is applied; nothing to set. Pi 5 only: after a clean `shutdown` with power left connected it stays off until you press its power button or cycle the power. | — |

Test it: with the server running, pull the plug, wait 10 s, plug it back in. It should come up and answer `ssh pi5` without anyone touching it.

**Wake-on-LAN** (wired PCs only, enabled in BIOS too) lets you power it on remotely after a clean shutdown:

```bash
ethtool enp3s0 | grep Wake-on            # "g" in Supports Wake-on = magic packet supported
sudo nmcli con mod "$CON" 802-3-ethernet.wake-on-lan magic
# from another machine: sudo apt install --yes wakeonlan && wakeonlan <MAC>
```

---

## 11. Laptop: protect the battery

A laptop plugged in permanently holds its battery at 100 %, which ages it fastest and can make it swell. Cap the charge if the hardware supports it:

```bash
ls /sys/class/power_supply/BAT*/charge_control_end_threshold 2>/dev/null \
    || echo "No charge limit exposed by this laptop's driver"
```

If the file exists (most ThinkPads, many ASUS, some Dell, LG and Huawei), make an 80 % cap survive reboots:

```bash
sudo tee /etc/systemd/system/battery-charge-limit.service >/dev/null <<'EOF'
[Unit]
Description=Cap battery charge at 80%

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'for f in /sys/class/power_supply/BAT*/charge_control_end_threshold; do echo 80 > "$f"; done'

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now battery-charge-limit.service
cat /sys/class/power_supply/BAT*/charge_control_end_threshold    # 80
```

**sysVinit**: no units. A udev rule sets the cap whenever the battery appears, so at every boot:

```bash
echo 'ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT*", ATTR{charge_control_end_threshold}="80"' \
    | sudo tee /etc/udev/rules.d/90-battery-charge-limit.rules
echo 80 | sudo tee /sys/class/power_supply/BAT*/charge_control_end_threshold     # now
```

If TLP is installed and sets `STOP_CHARGE_THRESH_BAT0` in `/etc/tlp.conf` or `/etc/tlp.d/`, make it the same number, or TLP and this fight at every boot.

No file? Check the BIOS for a charge limit or "primarily AC use" setting (Dell, HP and Lenovo often have one). If there's nothing, consider running it with the battery removed, if the model allows. A swollen battery is a fire risk; replace it, don't ignore it.

---

## 12. Pi: power and storage

**Power supply.** Undervoltage causes random crashes and SD-card corruption that look like software bugs.

```bash
vcgencmd get_throttled        # throttled=0x0 = never undervolted or throttled since boot
```

Anything else: use the official supply (5 V 3 A for Pi 4, 5 V 5 A for Pi 5), a shorter cable, or a powered USB hub for drives.

**SD cards wear out under constant writes.** In order of benefit:

1. **Boot from an SSD** (USB 3, or NVMe on a Pi 5 HAT). Removes the problem.
2. Use a high-endurance card, and keep `apt` caches and logs from filling it.
3. Cap the journal so it can't grow unbounded. §13 makes it persistent, and this limits how much it keeps:

   ```bash
   sudo mkdir -p /etc/systemd/journald.conf.d
   printf '[Journal]\nSystemMaxUse=100M\n' | sudo tee /etc/systemd/journald.conf.d/20-size.conf
   sudo systemctl restart systemd-journald
   ```

Keep a full image of the card once it's set up, so a dead card is a 10-minute reflash, not a rebuild.

---

## 13. When it dies: watchdog and logs

**Persistent journal**, so `journalctl -b -1` shows what happened before the last crash:

```bash
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=persistent\n' | sudo tee /etc/systemd/journald.conf.d/10-persistent.conf
sudo systemctl restart systemd-journald
journalctl --list-boots | tail -3      # more than one line after the next reboot
```

**Hardware watchdog**: if the kernel hangs, the board resets itself instead of sitting frozen until you notice.

```bash
ls /dev/watchdog* 2>/dev/null || echo "No watchdog device"
# PCs: iTCO_wdt (Intel) or sp5100_tco (AMD) drivers; Pi: bcm2835_wdt, built in
sudo mkdir -p /etc/systemd/system.conf.d
sudo tee /etc/systemd/system.conf.d/10-watchdog.conf >/dev/null <<'EOF'
[Manager]
RuntimeWatchdogSec=30s
RebootWatchdogSec=10min
EOF
```

Takes effect at next boot. Check afterwards: `wdctl` shows a timeout of 30 s, and `systemctl show -p RuntimeWatchdogUSec` shows `30s`.

**sysVinit**: no journal, so `rsyslog` keeps the logs (`/var/log/syslog`, `/var/log/messages`), and `logrotate` trims them: `sudo apt install --yes rsyslog && sudo service rsyslog start`. Nothing feeds the watchdog either. The `watchdog` daemon does:

```bash
sudo apt install --yes watchdog
sudo sed -i 's|^#\?\s*watchdog-device\s*=.*|watchdog-device = /dev/watchdog|; s|^#\?\s*watchdog-timeout\s*=.*|watchdog-timeout = 30|' /etc/watchdog.conf
grep -E '^watchdog-(device|timeout)' /etc/watchdog.conf     # both lines, uncommented
sudo update-rc.d watchdog enable && sudo service watchdog start
```

Only the device is set: no load or memory tests that could reboot a busy box.

> [!CAUTION]
> Don't test the watchdog by crashing the kernel on a box you care about. If you want proof, do it on a spare.

---

## 14. Verify everything

One block. Each line prints `OK` or what's wrong. Run it after the reboot that §4, §5 and §13 need.

```bash
chk() { if eval "$2" >/dev/null 2>&1; then echo "OK    $1"; else echo "FAIL  $1"; fi; }
chk "systemd is init"            '[ "$(ps -p1 -o comm=)" = systemd ]'
chk "sleep masked"               '[ "$(systemctl is-enabled sleep.target)" = masked ]'
chk "suspend masked"             '[ "$(systemctl is-enabled suspend.target)" = masked ]'
chk "headless default target"    '[ "$(systemctl get-default)" = multi-user.target ]'
chk "time synchronized"          'timedatectl show -p NTPSynchronized --value | grep -qx yes'
chk "ssh active"                 'systemctl is-active --quiet ssh'
chk "ssh password login off"     'sudo sshd -T | grep -qx "passwordauthentication no"'
chk "ssh root login off"         'sudo sshd -T | grep -qx "permitrootlogin no"'
chk "unattended-upgrades on"     'apt-config dump | grep -q "APT::Periodic::Unattended-Upgrade \"1\""'
chk "updates security-only"      '! apt-config dump | grep -E "^Unattended-Upgrade::(Origins-Pattern|Allowed-Origins)::" | grep -qvi security'
chk "firewall active"            'sudo ufw status | grep -q "Status: active"'
chk "journal persistent"         '[ -d /var/log/journal ]'
chk "watchdog armed"             '[ "$(systemctl show -p RuntimeWatchdogUSec --value)" != 0 ]'
chk "no reboot pending"          '[ ! -e /var/run/reboot-required ]'
chk "ssh keepalive on"           'sudo sshd -T | grep -qx "clientaliveinterval 30"'
chk "wifi power save off (if wifi)" '! iw dev 2>/dev/null | grep -q Interface || ! iw dev | awk "/Interface/{print \$2}" | xargs -I{} iw dev {} get power_save | grep -q "Power save: on"'
chk "lid ignored (laptop)"       '! ls /proc/acpi/button/lid >/dev/null 2>&1 || grep -rqs "^HandleLidSwitch=ignore" /etc/systemd/logind.conf.d/'
chk "pi not throttled (pi)"      '! command -v vcgencmd || vcgencmd get_throttled | grep -qx "throttled=0x0"'
```

For a Wi-Fi server, also check that the connection doesn't depend on a login: `nmcli -g connection.permissions,802-11-wireless-security.psk-flags,connection.autoconnect-retries con show "MyWifi"` should print an empty line, then `0`, then `0` (§9). `desktop-to-server.sh --check` does this for every Wi-Fi connection.

The Wi-Fi line FAILs if **any** interface still reports power save on. (The old line, `grep -qv on`, passed as long as one line lacked "on".)

**sysVinit**: replace the systemd-only lines with these. They cover elogind and a standalone `systemd-logind` alike:

```bash
chk "logind running"             'pgrep -x systemd-logind || pgrep -x elogind-daemon || pgrep -x elogind'
chk "logind refuses suspend"     'busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend | grep -q "\"na\""'
chk "suspend refused (config)"   'grep -rqsx "AllowSuspend=no" /etc/systemd/sleep.conf.d/ /etc/elogind/sleep.conf.d/'
chk "lid ignored (laptop)"       '! ls /proc/acpi/button/lid >/dev/null 2>&1 || grep -rqsx "HandleLidSwitch=ignore" /etc/systemd/logind.conf.d/ /etc/elogind/logind.conf.d/'
chk "no suspend since boot"      '! sudo grep -q "PM: suspend entry" /var/log/kern.log'
chk "no display manager at boot" '! ls /etc/rc2.d/S*"$(basename "$(cat /etc/X11/default-display-manager 2>/dev/null)")" >/dev/null 2>&1'
chk "ssh active"                 'sudo service ssh status'
chk "time synchronized"          'chronyc tracking | grep -q "Leap status *: Normal"'
chk "cron running (for updates)" 'pgrep -x cron'
chk "logs kept (rsyslog)"        'pgrep -x rsyslogd'
chk "watchdog daemon (if /dev/watchdog)" '! ls /dev/watchdog >/dev/null 2>&1 || pgrep -x watchdog'
```

`./desktop-to-server.sh --check` runs the right set for the init and the logind it finds, and reads drop-ins the way logind does: a later file from any folder overrides an earlier one.

Then the real test, from §10: pull the plug, plug it back in, and `ssh pi5` from your workstation without touching the server.

---

## 15. Verified vs. not

**Checked on the machine this was written on** (Debian 13, systemd 257, OpenSSH 10.0): `systemd-logind` supports `reload` (`Type=notify-reload`). The §14 block runs and reports correctly line by line (on a workstation, so the server checks report `FAIL` as expected). The sleep-target names, logind keys, journald and watchdog options are the systemd 257 names. The fail2ban journal backend requirement follows from Debian 12+ shipping without rsyslog.

**sysVinit path**, two runs on 2026-12-05:
- **lvo-330** (MX, sysVinit, ath10k, TLP): a script that assumed elogind wrote elogind drop-ins and main files, plus the NetworkManager Wi-Fi setting, the TLP override and the SSH keepalive. Wi-Fi power save went off. But both elogind reload attempts failed, which fits elogind not running there at all.
- **An MX 23 KDE laptop**: the logind that was running was the standalone `/lib/systemd/systemd-logind`. Writing the `/etc/systemd/*.conf.d` drop-ins and sending it `SIGHUP` turned `CanSuspend` from `yes` into `na`.

The elogind form relies on the elogind man pages for Debian 12+, which list `/etc/elogind/*.conf.d/` ([logind.conf(5)](https://manpages.debian.org/bookworm/elogind/logind.conf.5.en.html)). It hasn't been seen working on a machine here. Not yet proven either way: a 30-minute lid-closed SSH test.

**The script** (`desktop-to-server.sh` 1.0.0): shellcheck clean. 49 bats tests run every step against a fake root with stubbed admin commands, both inits, plus undo and the lockout guards (`just test`).

First real `--apply`: tc-vmh-01 (Debian 13, systemd, Wi-Fi, SDDM autologin), 2026-12-17.
- §2–§5 worked. Sleep was blocked; the four sleep targets another session had masked were left alone. §5 was skipped, as it should be, because of the autologin.
- At §6, `systemctl reload ssh` killed sshd: `ssh.socket` held port 22 (warning in §6), and the run stopped there.
- Open sessions and new logins kept working through the socket. Recovered by hand, and the socket was disabled.
- The second run did §7–§13. On MX, unattended upgrades needed a `99` apt file, because MX's own `51` file switches them off. `--check` then reported every item as OK or n/a, apart from the two that need `--harden-ssh`.
- `--harden-ssh` hit the same failure: `reload` killed sshd again. The socket was disabled by then, but sshd had been started while it was still active, a second before it closed, so sshd still had the socket's hold on port 22. sshd was brought back with `reset-failed` and `start`. The hardening took effect, and key login still worked. A test reload afterwards, with sshd now binding the port itself, worked.
- On systemd, the script now always restarts sshd instead of reloading it, and checks that sshd is up afterwards.

**Not run end-to-end for this guide**: the whole procedure on one real laptop or Pi, the §14 block on a converted box, the sysVinit watchdog daemon and chrony steps, and the vendor BIOS setting names in §10, which vary by model and firmware version. Treat §10–§12 as a checklist of what to look for, not exact menu paths.

---

## Related guides in this repo

- [`desktop-to-server.sh`](desktop-to-server.sh) — this guide as a script: `--check`, `--apply`, `--undo`
- [SSH client setup](debian-ssh-client-setup.md) — keys, `~/.ssh/config`, and turning off password login
- [Server on WiFi](debian-wifi-uplink-guide.md) — power save in full, and what breaks without a wired uplink
- [Wi-Fi won't come up](debian-wifi-rfkill-bringup.md) — rfkill and `nmcli` bring-up
- [Docker setup](debian-docker-setup-guide.md) — the usual next step on a home server
- [tmux + MOTD](debian-tmux-motd-setup-guide.md) — a login banner that shows server status
- [MX 25 first 30 minutes](mx25-first-10-minutes.md) — base install cleanup before any of this

[Back to the repository index](README.md)
