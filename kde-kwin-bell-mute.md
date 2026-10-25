# KDE Plasma: a loud "ding" that won't stop (KWin system bell)

**Symptom:** a loud ding at random-seeming moments, sometimes every second or two,
on KDE Plasma 6 under X11. Turning off the system bell in System Settings changes
nothing.

**Tested on:** Debian Trixie, Plasma 6.3.6, KWin 6.3.6 (X11), PipeWire with
`pipewire-pulse`.

**Fix in one line:** `./kde-bell-mute.sh --install` (or `just bell-mute --install`).

---

## 1. Find out what is actually dinging

Don't guess: several apps can make a "ding". Log every sound stream and every desktop
notification as it starts, then wait for the next ding and match the timestamp.

```bash
# Terminal 1: every new sound stream, with the app that opened it
pactl subscribe | while read -r line; do
  case "$line" in *"'new' on sink-input #"*)
    id=${line##*#}; echo "$(date +%T) stream #$id"
    pactl list sink-inputs | awk -v id="Sink Input #$id" '$0==id{f=1;next} /^Sink Input #/{f=0} f' \
      | grep -E 'application.name|process.binary|event.id|media.name';;
  esac
done

# Terminal 2: every desktop notification (app, title, text)
dbus-monitor --session "interface='org.freedesktop.Notifications',member='Notify'"
```

The KWin bell looks like this:

```
06:22:48 stream #15140
    application.name = "KWin"
    application.process.binary = "kwin_x11"
    event.id = "bell"
    media.name = "bell"
```

If you see that, this guide applies. A Discord or Telegram name instead means it's that
app's notification sound, which you mute in that app.

> [!NOTE]
> A program that keeps one stream open all the time, such as a game, doesn't show up
> as a *new* stream when it plays a sound. If the ding comes with no new stream and no
> notification, suspect whatever is already playing.

## 2. Why the usual switches don't work

KWin receives the X11 bell (from `XBell`, a terminal's BEL character, or a Wine program
calling `MessageBeep`) and plays the sound theme's `bell` sound itself. On KWin 6.3.6 the
sound kept playing with **all** of these set:

| Tried | Result |
| :--- | :--- |
| `~/.config/kaccessrc` `[Bell] SystemBell=false`, `VisibleBell=false` | still dings |
| `~/.config/plasma_workspace.notifyrc`: beep, information, warning, question sounds off | still dings |
| `xset b off` (bell volume 0) | still dings |
| `~/.config/kwin.notifyrc` `[Event/bell] Action=` + `qdbus org.kde.KWin /KWin reconfigure` | still dings |
| Silent `bell.oga` / `bell-window-system.oga` in `~/.local/share/sounds/{ocean,freedesktop}/stereo/` | still dings |

That looks like an upstream KWin bug worth reporting. Until it's fixed, mute the
stream itself.

## 3. The fix: mute every bell stream as it starts

[`kde-bell-mute.sh`](kde-bell-mute.sh) runs `pactl subscribe`, and when a new stream
carrying `event.id = "bell"` appears, it mutes that stream straight away with
`pactl set-sink-input-mute`. Only bell streams are touched: notification sounds, music
and games play as normal.

```bash
./kde-bell-mute.sh --install   # copy to ~/.local/bin, autostart at login, start now
./kde-bell-mute.sh --status    # installed? running? last mutes (exit 1 if not)
./kde-bell-mute.sh --remove    # stop it and delete the autostart entry and the copy
./kde-bell-mute.sh             # run in the foreground to watch it work; Ctrl-C stops
```

- The mute lands a few milliseconds after the stream opens, so at worst you hear a
  tiny click instead of a ding.
- If the audio server restarts, the watcher reconnects after 2 seconds.
- Mutes go to `~/.cache/kde-bell-mute.log`, trimmed to the last 1000 lines once it
  passes 1 MB.
- Files it writes: `~/.local/bin/kde-bell-mute.sh` and
  `~/.config/autostart/kde-bell-mute.desktop`. Nothing else.

### Verify

```bash
./kde-bell-mute.sh --status
# wait for the next (now silent) bell, then:
tail -n 2 ~/.cache/kde-bell-mute.log    # expect: "muted bell #NNNN"
```

## 4. Then find who is ringing the bell

Muting hides the noise; it doesn't explain it. A bell every second or two is far more than
any normal app makes. In the case this guide comes from, the bursts lined up with an
automation tool clicking through a Windows game running under Wine: Wine turns the game's
"invalid action" beep into an X bell. Pause the suspect for a few seconds and watch whether
`muted bell` lines stop appearing in the log.

If a KWin update ever renames the event, the watcher silently stops matching and the
ding comes back. Re-run the logger from §1 and update the `event.id` match in the script.
