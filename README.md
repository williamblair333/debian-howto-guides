# Debian HOWTO Guides

> **Field notes from a Linux workstation that actually gets used.**
> Twenty-eight runbooks covering Debian, MX Linux, KDE/XFCE, virtualization, and the AI tooling that sits on top of them — each one written *after* the problem was solved, with the exact commands that worked.

![Platform](https://img.shields.io/badge/platform-Debian%20%7C%20MX%20Linux-A80030?style=flat-square&logo=debian&logoColor=white)
![Base](https://img.shields.io/badge/base-Trixie%20%2F%20Debian%2013-blue?style=flat-square)
![Desktop](https://img.shields.io/badge/desktop-KDE%20Plasma%206%20%7C%20XFCE-1D99F3?style=flat-square&logo=kde&logoColor=white)
![Docs](https://img.shields.io/badge/docs-30%20guides%20%C2%B7%20769%20sections-success?style=flat-square)
![Shell](https://img.shields.io/badge/shell-bash-4EAA25?style=flat-square&logo=gnubash&logoColor=white)
![License](https://img.shields.io/badge/license-CC%20BY--SA%204.0-EF9421?style=flat-square&logo=creativecommons&logoColor=white)

---

## Table of Contents

- [What this is](#what-this-is)
- [Who it's for](#who-its-for)
- [Repository map](#repository-map)
- [The guides](#the-guides)
  - [Setup and installation](#setup-and-installation)
  - [Desktop and migration](#desktop-and-migration)
  - [Troubleshooting and fixes](#troubleshooting-and-fixes)
  - [Administration reference](#administration-reference)
  - [AI and integration notes](#ai-and-integration-notes)
- [Scripts](#scripts)
- [Deployments](#deployments)
- [How to use these guides](#how-to-use-these-guides)
- [Conventions](#conventions)
- [Tested environments](#tested-environments)
- [Contributing](#contributing)
- [Tags](#tags)
- [License](#license)

---

## What this is

A personal operations library, made public. Every document here exists because something broke, or something needed installing, and the fix took long enough to be worth writing down.

The organizing principle is **solve once, write it down**. These are not tutorials aimed at beginners and not vendor documentation. They are the notes you would want if you hit the same wall next year on a fresh install — exact package names, exact error strings, exact version context.

The `codex/` subdirectory states the same charter in its own words:

> CODEX captures implementation-grade integration procedures so that solved problems do not need to be re-solved.

That sentence covers the whole repository.

### What makes these different

| Most documentation | These guides |
| :--- | :--- |
| Written before the problem | Written after the fix, from a real terminal |
| Generic across distros | Pinned to a distro *and* release |
| Happy path only | Failure modes, error strings, and rollbacks included |
| "Install the driver" | `sudo apt install --yes remmina remmina-plugin-rdp` |
| Assumes it worked | Includes the verification step |

---

## Who it's for

- **Sysadmins** setting up a new Debian or MX Linux workstation and wanting the annoyances gone in ten minutes.
- **Anyone migrating desktops** — the XFCE → KDE Plasma 6 guide is a 29 KB blow-by-blow of a real migration, not a summary.
- **People who hit the same specific bug** — Chrome freezing on AMD Polaris, Dolphin refusing SFTP, the keyring prompting twice at login. If you searched that error and landed here, jump straight to the file.
- **Integrators** who need to know how an API behaves in practice rather than how the docs claim it behaves.

> [!NOTE]
> This is a *reference* repository, not a software project. There is nothing to build, install, or run — except a few standalone scripts, [documented below](#scripts).

---

## Repository map

```mermaid
graph TD
    R["debian-howto-guides"]

    R --> S["Setup guides<br/><i>root · 11 files</i>"]
    R --> T["Fixes &amp; migration<br/><i>root · 5 files</i>"]
    R --> A["administer/<br/><i>KVM · virsh reference</i>"]
    R --> TR["troubleshooting/<br/><i>desktop integration</i>"]
    R --> C["codex/<br/><i>API &amp; automation notes</i>"]
    R --> CH["claude_help/<br/><i>AI tooling reference</i>"]
    R --> OW["open-webui/<br/><i>compose deployments</i>"]
    R --> SC["*.sh<br/><i>audit &amp; utility scripts</i>"]

    style R fill:#A80030,stroke:#6d001e,color:#fff
    style S fill:#1D99F3,stroke:#0d6bb0,color:#fff
    style T fill:#1D99F3,stroke:#0d6bb0,color:#fff
    style A fill:#3DAA5D,stroke:#2a7a42,color:#fff
    style TR fill:#3DAA5D,stroke:#2a7a42,color:#fff
    style C fill:#8A63D2,stroke:#5f42a0,color:#fff
    style CH fill:#8A63D2,stroke:#5f42a0,color:#fff
    style OW fill:#8A63D2,stroke:#5f42a0,color:#fff
    style SC fill:#666,stroke:#333,color:#fff
```

<details>
<summary><b>Full directory tree</b> — click to expand</summary>

```text
debian-howto-guides/
├── README.md                                  ← you are here
├── LICENSE                                    CC BY-SA 4.0 (full legal code)
├── CHANGELOG.md                               What changed, newest first
├── HANDOFF.md                                 Current state + open items
│
├── mx25-first-10-minutes.md                   Post-install housekeeping
├── debian-desktop-to-server.md                Desktop / laptop / Pi → always-on server
├── desktop-to-server.sh                       ^ the automated version of that (systemd or sysVinit)
├── tests/                                     bats tests for the scripts (`just test`)
├── debian-ssh-client-setup.md                 SSH keys + ~/.ssh/config per host
├── ssh-add-host.sh                            ^ the automated version of that
├── debian-sshfs-mounts.md                     a server folder mounted locally, kept up
├── sshfs-add-mount.sh                         ^ the automated version of that
├── debian-docker-setup-guide.md               Docker CE + systemd
├── debian-nvidia-setup-guide.md               NVIDIA proprietary driver
├── debian-python3-setup-guide.md              uv-first Python setup under PEP 668
├── debian-remmina-setup-guide.md              RDP client
├── debian-tmux-motd-setup-guide.md            tmux session manager + MOTD
├── debian-virtman-setup-guide.md              KVM/QEMU + virt-manager
├── debian-wifi-uplink-guide.md                Server on WiFi: limits + routed bridge
├── debian-xrdp-setup-guide.md                 XRDP remote desktop server
├── falcon-sensor-deploy-linux.md              CrowdStrike Falcon sensor
│
├── kde-plasma-migration-guide.md              XFCE → KDE Plasma 6
├── chrome-gpu-amd-freeze.md                   Chrome hangs on AMD Polaris
├── debian-kde-dolphin-xfce.md                 Dolphin SFTP "Invalid protocol"
├── multi-keyring-prompt-fix.md                Login keyring auto-unlock
├── cups-printer-usb-serial-fix.md             USB printer vanishes after reboot
├── cups-usb-printer-fix.sh                    ^ the automated fix for that
├── debian-wifi-rfkill-bringup.md              Wi-Fi "unavailable": rfkill + nmcli
├── kde-kwin-bell-mute.md                      A ding that won't stop: KWin system bell
├── kde-bell-mute.sh                           ^ the one-command fix for that
├── linux-troubleshooting-guide.md             Diagnostic methodology (AI prompt)
│
├── administer/
│   └── virsh-reference-guide.md               Complete virsh command reference
│
├── troubleshooting/
│   └── kde-dolphin-xfce-file-association.md   Open With / menu file mismatch
│
├── codex/                                     [AGPL-3.0]
│   ├── README.md                              Charter and scope
│   ├── browser-automation-guide.md            Console automation field guide
│   ├── scorm-auto-advance.md                  SCORM timer-gate automation
│   └── telegram.md                            Telegram bot + n8n workflows
│
├── claude_help/
│   ├── README.md
│   ├── CLAUDE.md                              Terse-response behavior config
│   ├── claude-complete-guide.md               Full capabilities reference
│   └── claude-efficiency-checklist.md         Token/time efficiency checklist
│
├── open-webui/
│   ├── README.md                              Setup + troubleshooting + usage
│   ├── docker-compose.yaml                    CPU / host-network stack
│   └── docker-compose-cuda.yaml               NVIDIA GPU stack
│
├── kde-audit.sh                               KDE/Plasma package completeness audit
└── brightness_set_max.sh                      Force backlight to maximum
```

Two directories, `review/` and `reviewed/`, are used as a local triage workflow and are
excluded via `.gitignore`. They are intentionally absent from the tree above.

</details>

---

## The guides

### Setup and installation

Green-field procedures. Run top to bottom on a fresh system.

| Guide | Covers | Target | Size |
| :--- | :--- | :--- | ---: |
| [`mx25-first-10-minutes.md`](mx25-first-10-minutes.md) | Post-install housekeeping — kill the annoyances, set time and hostname, Timeshift snapshot, install essentials, firewall, trim, journal cap, zram, SSH key | MX 25 · Xfce · amd64 | 24 § |
| [`debian-desktop-to-server.md`](debian-desktop-to-server.md) | Turn a desktop, laptop or Pi into an unattended server — no sleep, headless boot, fixed IP, SSH, auto-updates, firewall, power-loss recovery, watchdog, one-block verify | Debian 13 · MX 25 (systemd or sysVinit) · Pi OS | 20 § |
| [`debian-ssh-client-setup.md`](debian-ssh-client-setup.md) | ed25519 key, one `~/.ssh/config.d/` file per host, `ssh-copy-id`, then password login off — with a script that does all of it | Debian 13 · OpenSSH 10 | 12 § |
| [`debian-sshfs-mounts.md`](debian-sshfs-mounts.md) | Mount a server folder locally with sshfs — keepalive/reconnect options, an SFTP-only key, and a systemd user service that remounts at login or boot — with a script | Debian 13 · sshfs 3.7 · systemd | 13 § |
| [`debian-docker-setup-guide.md`](debian-docker-setup-guide.md) | Docker installation on a systemd MX 25 | MX 25 (Trixie) | 10 § |
| [`debian-nvidia-setup-guide.md`](debian-nvidia-setup-guide.md) | GPU identification through official driver install | MX 25 | 24 § |
| [`debian-python3-setup-guide.md`](debian-python3-setup-guide.md) | `uv` for projects, tools and Python versions (Poetry appendix) — and the things that break system Python | MX Trixie (Debian 13) | 41 § |
| [`debian-remmina-setup-guide.md`](debian-remmina-setup-guide.md) | Remmina RDP client, with plugin | MX Trixie | 27 § |
| [`debian-tmux-motd-setup-guide.md`](debian-tmux-motd-setup-guide.md) | tmux session manager plus a custom MOTD, in four copy-paste blocks | Debian / Ubuntu | 20 § |
| [`debian-virtman-setup-guide.md`](debian-virtman-setup-guide.md) | KVM/QEMU virtualization with virt-manager | MX Trixie · systemd | 19 § |
| [`debian-wifi-uplink-guide.md`](debian-wifi-uplink-guide.md) | What breaks when a server's only uplink is WiFi, and a routed `br0` + nftables NAT bridge that keeps VMs and containers working | Debian 13 (Trixie) · NetworkManager | 13 § |
| [`debian-xrdp-setup-guide.md`](debian-xrdp-setup-guide.md) | XRDP server: install, config, firewall, audio, clipboard, multi-session | MX Linux · XFCE | 73 § |
| [`falcon-sensor-deploy-linux.md`](falcon-sensor-deploy-linux.md) | CrowdStrike Falcon: install, `.env` config, verify, troubleshoot, clean uninstall | Debian/Ubuntu · systemd | 38 § |

> [!TIP]
> New machine? The intended order is **`mx25-first-10-minutes`** → then whichever of the above you actually need. It clears the defaults that make every later step noisier. Making it a server? Follow with **`debian-desktop-to-server`**, which links to the SSH guide at the right step.

### Desktop and migration

| Guide | What it documents | Size |
| :--- | :--- | ---: |
| [`kde-plasma-migration-guide.md`](kde-plasma-migration-guide.md) | A complete XFCE → **KDE Plasma 6.3.x** migration on MX 25 / Trixie, recorded as it happened (2026-03-31). Status: complete, fully functional. | 41 § |
| [`debian-kde-dolphin-xfce.md`](debian-kde-dolphin-xfce.md) | Running Dolphin under XFCE — SFTP remote access and the fix for `Invalid protocol` when SSH works fine from the shell. | 14 § |

### Troubleshooting and fixes

Each of these is scoped to one specific, reproducible failure.

<details open>
<summary><b>Symptom → guide</b></summary>

| If you're seeing… | Read |
| :--- | :--- |
| Chrome freezing / hanging on an AMD Polaris or RX 550 GPU | [`chrome-gpu-amd-freeze.md`](chrome-gpu-amd-freeze.md) |
| Dolphin: `Invalid protocol` on an `sftp://` URL | [`debian-kde-dolphin-xfce.md`](debian-kde-dolphin-xfce.md) |
| Dolphin **Open With** list empty, or file associations forgotten under XFCE | [`troubleshooting/kde-dolphin-xfce-file-association.md`](troubleshooting/kde-dolphin-xfce-file-association.md) |
| A second keyring password prompt after you already logged in | [`multi-keyring-prompt-fix.md`](multi-keyring-prompt-fix.md) |
| A USB printer that prints once, then must be deleted and re-added after every reboot | [`cups-printer-usb-serial-fix.md`](cups-printer-usb-serial-fix.md) |
| `nmcli` shows the Wi-Fi interface `unavailable`, or `rfkill list` says `Hard blocked: yes` | [`debian-wifi-rfkill-bringup.md`](debian-wifi-rfkill-bringup.md) |
| VMs or macvlan containers lose network when the server is on WiFi, or inbound SSH lags | [`debian-wifi-uplink-guide.md`](debian-wifi-uplink-guide.md) |
| A Pi or laptop server drops off the network, goes to sleep, or stays off after a power cut | [`debian-desktop-to-server.md`](debian-desktop-to-server.md) |
| `ssh` keeps asking for a password, or `Could not resolve hostname` for an alias | [`debian-ssh-client-setup.md`](debian-ssh-client-setup.md) |
| An sshfs mount freezes `ls` or the file manager, or says `Transport endpoint is not connected` | [`debian-sshfs-mounts.md`](debian-sshfs-mounts.md) |
| A loud ding at random, sometimes every second, that turning off the KDE system bell doesn't stop | [`kde-kwin-bell-mute.md`](kde-kwin-bell-mute.md) |
| Something else, and you need a method rather than an answer | [`linux-troubleshooting-guide.md`](linux-troubleshooting-guide.md) |

</details>

> [!IMPORTANT]
> `linux-troubleshooting-guide.md` is **not** a howto. It is a system prompt — a set of project instructions defining a Linux troubleshooting persona, built around *diagnose before prescribing* and *explain the why*. Useful as a diagnostic checklist for a human too, but that's its purpose.

### Administration reference

| Guide | Scope | Size |
| :--- | :--- | ---: |
| [`administer/virsh-reference-guide.md`](administer/virsh-reference-guide.md) | Complete `virsh` command reference for daily KVM/QEMU operations. Written against RHEL / Rocky Linux conventions — the commands carry over to Debian KVM, the package names do not. | 58 § |

### AI and integration notes

The second half of this repository: notes on tooling that sits *above* the OS.

<details>
<summary><b><code>codex/</code></b> — applied service integration <i>(4 documents · AGPL-3.0)</i></summary>

Preserves operational knowledge that required investigation, debugging, or reverse-engineering to obtain. Answers questions of the form: *how is this API actually called in practice, what breaks in real deployments, which credentials and headers are required, and what do the error patterns look like.*

| Document | Subject |
| :--- | :--- |
| [`codex/README.md`](codex/README.md) | Charter, scope, and contribution standard |
| [`codex/browser-automation-guide.md`](codex/browser-automation-guide.md) | Automating timer-gated, click-heavy web interfaces with nothing but <kbd>F12</kbd> and JavaScript. Born from rage-automating an OSHA 10 course.[^osha] |
| [`codex/scorm-auto-advance.md`](codex/scorm-auto-advance.md) | Concrete SCORM player case: read the countdown, wait, click the enabled nav button, repeat. Quiz slides still need a human. |
| [`codex/telegram.md`](codex/telegram.md) | Telegram bot integration for n8n workflows — zero to working alerts. |

</details>

<details>
<summary><b><code>claude_help/</code></b> — Claude Code reference <i>(4 documents)</i></summary>

| Document | Subject |
| :--- | :--- |
| [`claude_help/claude-complete-guide.md`](claude_help/claude-complete-guide.md) | Full capabilities guide with a practical example for every feature (31 KB, 61 sections) |
| [`claude_help/claude-efficiency-checklist.md`](claude_help/claude-efficiency-checklist.md) | Short checklist for using the tool without wasting turns |
| [`claude_help/CLAUDE.md`](claude_help/CLAUDE.md) | A three-line behavior config: respond concisely, don't write docs unprompted, don't over-explain simple edits |
| [`claude_help/README.md`](claude_help/README.md) | Directory intro |

</details>

---

## Scripts

Seven standalone Bash utilities. All are short enough to read before you run them — **please do.**

<details>
<summary><b><code>desktop-to-server.sh</code></b> — turn this desktop, laptop or Pi into an always-on server</summary>

Runs on the machine being converted, at its console or over SSH. Does [`debian-desktop-to-server.md`](debian-desktop-to-server.md) §2–§13 on systemd or on MX's sysVinit, where it handles a standalone `systemd-logind` or elogind, whichever is running: never sleep, lid ignored, headless boot, SSH with keepalive, security-only updates (also on MX, whose own lists allow everything), firewall, Wi-Fi power save off, Wi-Fi that comes up with nobody logged in, battery cap, logs, watchdog.

```bash
./desktop-to-server.sh                        # --check: OK / FAIL / n/a per item, exit 1 on any FAIL
./desktop-to-server.sh --apply -n             # preview every change
./desktop-to-server.sh --apply --hostname pi5 --timezone America/New_York
./desktop-to-server.sh --apply --only ssh --harden-ssh   # once key login works
./desktop-to-server.sh --apply --only ssh --new-host-keys   # a clone of a disk image
./desktop-to-server.sh --undo                 # put back everything --apply changed
```

- Each step shows its change and asks; a second run changes nothing. Every file it touches is recorded, so `--undo` restores the originals.
- Won't cut off your SSH session: refuses a firewall that doesn't cover your address, a new static address over SSH, and `--harden-ssh` without an authorized key. Each sshd change passes `sshd -t` or is taken back out.
- Never reboots. It tells you which changes need one.
- Tested: `just test` (bats, against a fake root with stubbed admin commands).

</details>

<details>
<summary><b><code>ssh-add-host.sh</code></b> — add a host to <code>~/.ssh/config</code> and log in with a key</summary>

Runs on your workstation. One run per host: makes an ed25519 key if needed, writes `~/.ssh/config.d/<alias>`, runs `ssh-copy-id`, and proves key login with `BatchMode`. Companion to [`debian-ssh-client-setup.md`](debian-ssh-client-setup.md).

```bash
./ssh-add-host.sh                          # prompts for alias, host, user, port
./ssh-add-host.sh pi5 192.168.1.50 bill    # no prompts
./ssh-add-host.sh --harden pi5 192.168.1.50 bill   # then turn off password login on the server
./ssh-add-host.sh --check pi5              # exit 0 if key login works
./ssh-add-host.sh --remove pi5             # delete the config entry
```

- `-n` dry-runs everything. Backs up `~/.ssh/config` before its one edit (adding `Include config.d/*` at the top).
- Refuses to overwrite an alias that already exists anywhere in your config.
- `--harden` runs only after key login is proven, asks first, reverts if `sshd -t` fails, and re-tests on a fresh connection. It disables password login for **every** account on the server.

</details>

<details>
<summary><b><code>sshfs-add-mount.sh</code></b> — mount a server folder locally, optionally for good</summary>

Runs on your workstation, on an alias `ssh-add-host.sh` already set up. One run per mount: checks SFTP login and the remote folder, mounts at `~/mnt/NAME` with reconnect and keepalives, and with `--persist` writes a systemd user service that remounts at login and after drops. Companion to [`debian-sshfs-mounts.md`](debian-sshfs-mounts.md).

```bash
./sshfs-add-mount.sh pi5                     # pi5:~ at ~/mnt/pi5
./sshfs-add-mount.sh --ro pi5 /srv/media media  # read-only, named "media"
./sshfs-add-mount.sh pi5 /srv/media /mnt/media  # mounted at /mnt/media
./sshfs-add-mount.sh --persist pi5           # remount at every login
./sshfs-add-mount.sh --boot nas backups      # mount at boot, before login (linger)
./sshfs-add-mount.sh --status                # list mounts, state, service
./sshfs-add-mount.sh --remove media          # unmount, delete service and empty folder
```

- `-n` dry-runs everything. No root needed; nothing is installed on the server.
- Refuses to mount over a non-empty or in-use folder. `--remove` only ever uses `rmdir`: `rm -r` on a mounted folder deletes the files on the server.
- `--persist` first proves login works with no agent or desktop session, so a passphrase key fails at setup, not silently at boot.

</details>

<details>
<summary><b><code>cups-usb-printer-fix.sh</code></b> — fix a USB printer that vanishes after reboot</summary>

Diagnoses and repairs CUPS queues pinned to an unstable USB serial number — the cause of a printer that prints once, then has to be deleted and re-added after every reboot. Companion to [`cups-printer-usb-serial-fix.md`](cups-printer-usb-serial-fix.md).

```bash
./cups-usb-printer-fix.sh            # diagnose everything, prompt to fix
./cups-usb-printer-fix.sh --check    # cron-safe, writes nothing, exit 1 if broken
./cups-usb-printer-fix.sh --fix      # repair without prompting
./cups-usb-printer-fix.sh --create HPLJ   # set a printer up correctly on a new machine
./cups-usb-printer-fix.sh --test HPLJ     # prove it with a real page
```

- Diagnose-first: bare run changes nothing until you answer the prompt. `-n` dry-runs anything.
- Every change is logged with the previous URI to `~/.cache/cups-usb-printer-fix.log`, so a fix is always reversible.
- Refuses to strip the serial when two identical printers are attached — there, the serial is the only thing telling them apart.
- Needs the `lpadmin` group to apply fixes; `--share` needs root.

</details>

<details>
<summary><b><code>kde-bell-mute.sh</code></b> — turn the KWin system bell off for good</summary>

Disables KWin's built-in System Bell effect, which plays the X11 bell even when KDE's own bell switches are off. Saved in `~/.config/kwinrc`, so it lasts across logins with nothing left running. Companion to [`kde-kwin-bell-mute.md`](kde-kwin-bell-mute.md).

```bash
./kde-bell-mute.sh --off      # bell off, now and at every login
./kde-bell-mute.sh --status   # exit 1 if the bell is on
./kde-bell-mute.sh --on       # bell back
```

- No root. Changes one key: `[Plugins] systembellEnabled` in `~/.config/kwinrc`.
- `--off` also removes the always-running watcher that version 1.0.0 installed.

</details>

<details>
<summary><b><code>kde-audit.sh</code></b> — KDE/Plasma completeness audit</summary>

Checks whether a Debian Trixie system has a complete KF6 / Plasma 6 installation, group by group, using **Trixie package names** rather than generic upstream ones. Reports installed vs. missing per group via `dpkg -l`.

```bash
bash kde-audit.sh
```

- Read-only — queries `dpkg`, installs nothing.
- No root required.
- Pairs with [`kde-plasma-migration-guide.md`](kde-plasma-migration-guide.md): run it after the migration to find what the metapackages missed.

</details>

<details>
<summary><b><code>brightness_set_max.sh</code></b> — force backlight to maximum</summary>

Finds the first controller under `/sys/class/backlight`, reads its `max_brightness`, and writes that value to `brightness`.

```bash
sudo ./brightness_set_max.sh
```

> [!WARNING]
> **Requires root** — it exits immediately if `$EUID` is not 0, because it writes directly to `sysfs`. It also takes the *first* controller found; a machine with more than one backlight device may not get the one you meant.

Intended to be wrapped in a systemd unit so the panel comes up at full brightness after resume or boot.

</details>

---

## Deployments

<details>
<summary><b><code>open-webui/</code></b> — Open WebUI + Ollama via Docker Compose</summary>

A quick setup guide, reference manual, and troubleshooting resource in one — [`open-webui/README.md`](open-webui/README.md) (19 sections).

| File | Stack |
| :--- | :--- |
| [`docker-compose.yaml`](open-webui/docker-compose.yaml) | Open WebUI + Ollama, host networking, WebUI on port `3000` → container `8080` |
| [`docker-compose-cuda.yaml`](open-webui/docker-compose-cuda.yaml) | Same stack with NVIDIA GPU passthrough |

```bash
cd open-webui
docker compose up -d          # CPU
docker compose -f docker-compose-cuda.yaml up -d   # NVIDIA
```

Prerequisite: Docker, per [`debian-docker-setup-guide.md`](debian-docker-setup-guide.md). For the CUDA variant, also [`debian-nvidia-setup-guide.md`](debian-nvidia-setup-guide.md).

</details>

---

## How to use these guides

1. **Check the version line first.** Every guide names the release it was tested on. Debian point releases move; a guide written for Trixie may not apply cleanly to Bookworm.
2. **Read the whole document before running anything.** Several guides have a rollback or verification step that only makes sense if you knew it was coming.
3. **Copy commands, don't retype them.** Package names here are deliberately exact — `remmina-plugin-rdp`, not "the RDP plugin."
4. **Back up before config edits.** The guides that touch `/etc` say so; the habit is worth having anyway.

```bash
# The pattern used throughout — timestamped backup before editing
sudo cp /etc/apt/sources.list.d/debian.sources \
        /etc/apt/sources.list.d/debian.sources.bak.$(date +%Y%m%d)
```

> [!CAUTION]
> These are notes from one person's machines. They are accurate to the systems they were written on and nothing more. Nothing here is vendor-supported. Read before running, especially anything prefixed with `sudo`.

---

## Conventions

Consistent across the collection:

- [x] Fenced code blocks are tagged with a language — ```` ```bash ````, ```` ```yaml ````, ```` ```ini ````
- [x] Guides open with a version/scope line naming the tested distro and release
- [x] Commands use `--yes` where a prompt would otherwise stall a copy-paste block
- [x] Longer guides are split into numbered phases or steps
- [x] Failure modes and their fixes live in the same file as the procedure
- [x] Every guide ends with a **Related guides in this repo** block and a link back to this index
- [ ] A per-guide "last verified" date — *only some guides carry one*

Roughly two thirds of the collection is explanatory prose and one quarter is troubleshooting material — the ratio you'd expect from documents written in the aftermath of a problem rather than in advance of one.

---

## Tested environments

| Distribution | Base | Where it appears |
| :--- | :--- | :--- |
| **MX Linux 25 "Infinity"** | Debian 13 (Trixie) | Most guides — the primary platform |
| **MX Linux 23** | Debian 12 (Bookworm) | Chrome / AMD Polaris fix |
| **Debian 11** | Bullseye · KDE Plasma 5 | Wi-Fi rfkill bring-up |
| **Debian / Ubuntu** *(generic)* | — | tmux + MOTD, Falcon sensor |
| **Raspberry Pi OS** | Debian 12 / 13 | Desktop-to-server (Pi sections; not field-tested) |
| **RHEL / Rocky Linux** | — | virsh reference |

Architecture is `amd64` throughout. Init is `systemd` unless a guide says otherwise — relevant on MX, which ships both.

Desktops covered: **XFCE**, **KDE Plasma 6.3.x**, and the awkward seam between them, which turns out to be where a surprising number of these bugs live.

---

## Contributing

Personal notes, but corrections are welcome — especially "this broke on release *X*."

**Good additions look like:**

- A guide that names its tested distro *and* release in the first five lines
- Exact commands and exact error strings, copied from a real terminal, not paraphrased
- The verification step, not just the fix
- Failure modes documented alongside the happy path

**Known gaps, if you want somewhere to start:**

| Gap | Detail |
| :--- | :--- |
| Verification dates | Only some guides say when they were last confirmed working. |
| One dead anchor | `codex/browser-automation-guide.md` has a Quick Reference link to `#️-check-visibility--enabled-state` that does not resolve. |
| No link CI | Link integrity is checked by hand. Nothing catches rot introduced by a future heading rename. |

> [!TIP]
> Headings that carry a leading emoji get an anchor with a **leading hyphen** — Gitea renders `## 🎯 Overview` as `id="-overview"`, so a link to `#overview` silently fails. Where a heading must be linked, put an explicit `<a id="overview"></a>` on its own line above it. That survives Gitea's HTML sanitizer, works on GitHub too, and does not depend on the renderer's slug algorithm.

---

## Tags

**Topics:** `debian` · `mx-linux` · `linux` · `sysadmin` · `documentation` · `howto` · `runbook` ·
`trixie` · `kde` · `plasma6` · `xfce` · `xrdp` · `remote-desktop` · `kvm` · `qemu` · `virsh` ·
`libvirt` · `docker` · `docker-compose` · `nvidia` · `amd-gpu` · `python` · `tmux` · `bash` ·
`troubleshooting` · `crowdstrike` · `ollama` · `open-webui` · `n8n` · `telegram-bot` ·
`browser-automation` · `claude-code` · `cups` · `printing` · `usb` · `wifi` · `rfkill` · `networking` · `nftables` ·
`ssh` · `sshfs` · `systemd` · `raspberry-pi` · `home-server` · `headless`

<details>
<summary>Copy-paste list for GitHub repository topics</summary>

```text
debian mx-linux linux sysadmin documentation howto runbook trixie kde plasma6
xfce xrdp remote-desktop kvm qemu virsh libvirt docker docker-compose nvidia
amd-gpu python tmux bash troubleshooting crowdstrike ollama open-webui n8n
telegram-bot browser-automation claude-code cups printing usb wifi rfkill
networking nftables ssh sshfs systemd raspberry-pi home-server headless
```

</details>

---

## License

This work is licensed under a [Creative Commons Attribution-ShareAlike 4.0 International License](https://creativecommons.org/licenses/by-sa/4.0/) — see [`LICENSE`](LICENSE) for the full legal code.

You are free to **share** and **adapt** this material for any purpose, including commercially, provided you give appropriate credit and distribute your contributions under the same license.

> [!IMPORTANT]
> **The `codex/` subdirectory is the exception.** It is licensed **GNU AGPL-3.0** ([`codex/LICENSE`](codex/LICENSE)) — it was an independent repository before being consolidated here, and that license travels with it. CC BY-SA 4.0 governs everything outside `codex/`.

---

<div align="center">

**Solve once. Write it down.**

<sub>Documentation only — no warranty, no vendor support. Read before you run.</sub>

</div>

[^osha]: A SCORM-based course player that forces you to stare at a countdown timer, then click "Next" — for *hours*. The guide generalizes to any timer-gated, slide-based, click-to-advance web interface: compliance training, onboarding modules, corporate LMS.
