# Request (QF worker session [6d88eb], via spore #65, 2026-12-16): tmux per-window logging targets a pane that doesn't exist

**Bug:** `debian-tmux-motd-setup-guide.md` §2 sets `setw -g pane-base-index 1` (line 47), so a new window's first
pane is `.1`. The §3 log starter `~/.tmux-log-window.sh` then runs
`tmux pipe-pane -t "${SESSION}:${WIDX}.0" -o "cat >> '${LOGFILE}'"` (line 88). Pane `.0` doesn't exist, so
`pipe-pane` fails and per-window logging never starts. The guide's auto-logging (§ "How It Works") silently records
nothing.

**Fix spore used** (roles/tmux, spore PR #65): target `.1`, matching `pane-base-index 1`. A starter that doesn't
depend on the index would be sturdier: run it from the `after-new-window` hook with `-t "#{pane_id}"`, or use
`tmux display -p -t "${SESSION}:${WIDX}" '#{pane_id}'` to get the pane id first.

**Also seen (not a bug in the guide's bash, only when templating it):** the `tm` wrapper's
`[[ ${#files[@]} -gt 0 ]]` contains `{` + `#`, which opens a Jinja comment. Spore's template tests `${files[0]:-}`
under `nullglob` instead. Same behaviour; mention it only if the guide ever ships a template.

**Checked 2026-12-16** on a throwaway tmux server (own socket, `-f /dev/null`, `pane-base-index 1`): a new window's
only pane is `1.1`; `pipe-pane -t p:1.0` fails "can't find pane: 0" (rc 1), `pipe-pane -t p:1.1` works (rc 0).
Spore's VM test for the whole tmux role is written, not run yet.

---

**Done 2026-12-17** (branch `fix/tmux-pipe-pane-target`). Took the sturdier option: the hook passes `#{pane_id}`
and the script runs `pipe-pane -t "$PANE"`. Also added `after-new-session`, because `after-new-window` never fires
for a session's first window, so window 1 was never logged either. Checked with the guide's own hook and script
on a private tmux 3.5a server with `pane-base-index 1`: both windows `pane_pipe=1`, and output reached both logs.
The Jinja note needs no change, because the guide ships no template.
