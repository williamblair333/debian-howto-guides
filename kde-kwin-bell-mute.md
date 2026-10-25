# KDE Plasma: a loud "ding" that won't stop (KWin system bell)

**Symptom:** a loud ding at random-seeming moments, sometimes every second or two,
on KDE Plasma 6 under X11. Turning off the system bell in System Settings changes
nothing.

**Tested on:** Debian Trixie, Plasma 6.3.6, KWin 6.3.6 (X11), PipeWire with
`pipewire-pulse`.

**Fix in one line:** `./kde-bell-mute.sh --off` (or `just bell-mute --off`). It's a saved
setting, nothing keeps running, and `--on` undoes it.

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

## 2. What plays it, and why the usual switches don't work

KWin receives the X11 bell (from `XBell`, a terminal's BEL character, or a Wine program
calling `MessageBeep`) and hands it to its built-in **System Bell** desktop effect
(`systembell`), which plays the sound theme's `bell` through libcanberra. On KWin 6.3.6
none of these stopped it:

| Tried | Result |
| :--- | :--- |
| `~/.config/kaccessrc` `[Bell] SystemBell=false`, `VisibleBell=false` | still dings |
| `~/.config/plasma_workspace.notifyrc`: beep, information, warning, question sounds off | still dings |
| `xset b off` (bell volume 0) | still dings |
| `~/.config/kwin.notifyrc` `[Event/bell] Action=` + `qdbus org.kde.KWin /KWin reconfigure` | still dings |
| Silent `bell.oga` / `bell-window-system.oga` in `~/.local/share/sounds/{ocean,freedesktop}/stereo/` | still dings |
| **`~/.config/kwinrc` `[Plugins] systembellEnabled=false`** + unload the effect | **silent** |

That `SystemBell=false` is ignored looks like an upstream KWin bug worth reporting.

## 3. The fix: turn the System Bell effect off

By hand, no script needed:

```bash
kwriteconfig6 --file kwinrc --group Plugins --key systembellEnabled false   # saved for every login
qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect systembell   # and right now
```

Or with [`kde-bell-mute.sh`](kde-bell-mute.sh), which does the same and checks it:

```bash
./kde-bell-mute.sh --off      # no bell sound, now and after every login
./kde-bell-mute.sh --status   # saved setting + live state (exit 1 if the bell is on)
./kde-bell-mute.sh --on       # bell back
```

Only the bell goes quiet. Notification sounds, music and games are untouched.

`--off` also removes the always-running watcher that version 1.0.0 of the script installed
(`~/.config/autostart/kde-bell-mute.desktop`), since it's no longer needed.

### Verify

```bash
./kde-bell-mute.sh --status     # expect: bell is off
```

Then run the stream logger from §1 for a while: no more `event.id = "bell"` lines from KWin.
The fix was checked by ringing the X bell directly (`XkbBell`): with the effect unloaded no
stream appeared; with it loaded, a bell stream appeared at once.

## 4. Then find who is ringing the bell

Silencing hides the noise; it doesn't explain it. A bell every second or two is far more than
any normal app makes. In the case this guide comes from, the bursts lined up with an
automation tool clicking through a Windows game running under Wine: Wine turns the game's
"invalid action" beep into an X bell. Turn the bell back on briefly (`--on`), pause the
suspect, and listen.
