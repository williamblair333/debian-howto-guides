# Standards — debian-howto-guides

The bar a senior Linux sysadmin and a technical writer would hold this repo to.
**Goal:** guides and scripts that take a real Debian, MX or Raspberry Pi machine
to a known, working state, and back, without locking anyone out. They should
say plainly what has and hasn't been proven on hardware.

Ranked by impact on that goal, highest first. `partial` counts as open.
Checked by `python3 $STACK_ROOT/features/product-quality/standards_check.py --check .`

```yaml
phase: making it reliable — scripts change real machines, including over SSH
standards:
  - id: no-remote-lockout
    area: operations safety
    bar: A script that changes SSH, the firewall or addressing refuses any step that would cut off the session it runs in, unless --force is given; a test covers each refusal
    why: a sysadmin's first rule on a headless box is never to saw off the branch you sit on
    status: done
    evidence: tests/desktop-to-server.bats
  - id: reversible-changes
    area: change management
    bar: Every script that edits system config records the originals and has an undo or remove mode that a test proves restores them byte for byte
    why: a change without a back-out plan doesn't pass any change review
    status: partial
    evidence: desktop-to-server.sh (--undo, tested); sshfs-add-mount.sh (--remove); cups-usb-printer-fix.sh and kde-bell-mute.sh have no tested restore
  - id: tests-per-script
    area: QA
    bar: Every script has a hermetic test suite (fake root, stubbed admin commands) run by `just test`
    why: scripts that touch /etc are the ones whose bugs cost the most and show up last
    status: partial
    evidence: tests/desktop-to-server.bats; the other six scripts have none
  - id: field-verified
    area: QA
    bar: Each guide's "Verified vs. not" section names the hardware and date of every real run, and nothing unrun is written as fact
    why: a how-to that was only reasoned out fails on the first unusual box
    status: partial
    evidence: debian-desktop-to-server.md (§15 lists what's not yet run on hardware)
  - id: clean-machine-run
    area: QA
    bar: desktop-to-server.sh --apply then --check passes on a fresh Debian 13 VM and on an MX VM booted with sysVinit, and --undo returns each to its starting --check output
    why: a fake root proves the logic, not that Debian's real tools take these arguments
    status: open
    evidence: never run on a VM or real box; bats only
  - id: lint-gate
    area: release engineering
    bar: Every *.sh passes shellcheck and bats before merge, run by one recipe, not by memory
    why: the repo has no CI; a gate that needs remembering gets skipped
    status: open
    evidence: no `just lint` recipe, no CI on the Gitea repo
  - id: both-inits
    area: platform coverage
    bar: Any guide or script that manages services or power covers systemd and MX's sysVinit + elogind, or says up front it needs systemd
    why: MX boots sysVinit by default, and systemd-only steps silently do nothing there (lvo-330, 2026-12-05)
    status: partial
    evidence: debian-desktop-to-server.md and desktop-to-server.sh cover both; the other guides aren't audited
  - id: idempotent
    area: operations safety
    bar: Running a script's apply mode twice makes no second change, and a test asserts it
    why: admins rerun scripts after partial failures; a second run must be safe
    status: partial
    evidence: tests/desktop-to-server.bats (second-run test); other scripts untested
  - id: dry-run
    area: operations safety
    bar: Every script that changes the system has -n that prints each command and file and writes nothing; a test asserts nothing was written
    why: reading the plan before running it is how a careful admin works
    status: partial
    evidence: tests/desktop-to-server.bats (dry-run test); ssh-add-host.sh and sshfs-add-mount.sh have -n untested
  - id: guide-script-parity
    area: documentation
    bar: When a guide has a script, the file names, keys and values in the guide match what the script writes
    why: a reader following the guide by hand must end in the same state as the script
    status: partial
    evidence: debian-desktop-to-server.md (checked by hand 2026-12-17; no test)
  - id: change-log
    area: documentation
    bar: Every merged change has a CHANGELOG entry and HANDOFF states what is in flight and what's unproven
    why: the next session, or person, starts from what's written, not from memory
    status: done
    evidence: CHANGELOG.md
ideas:
  - id: dead-man-revert
    idea: Firewall and address changes arm a timer that reverts them unless confirmed from a new connection within 2 minutes
    from: industrial process control (fail-safe defaults; a dead-man's switch)
    test: on a VM, apply a firewall that excludes the client with --force and don't confirm; access returns within 2 minutes
    kill: the revert misfires on a good change, or confuses more than the refusal guards already prevent
    status: untested
  - id: first-article-inspection
    idea: Before calling a script release-ready, run it end to end on one real target per platform and record the --check output before and after
    from: manufacturing (first-article inspection)
    test: the first VM or real run of desktop-to-server.sh finds at least one defect the bats suite missed
    kill: three platform runs find nothing the bats suite didn't
    status: untested
  - id: read-back-checklist
    idea: --apply prints the --check result before and after and highlights each line that changed, so a reader sees what the run actually achieved
    from: aviation (challenge-and-response checklists)
    test: on a real run, the before/after diff shows a step that reported OK but didn't take
    kill: the diff never differs from what the step messages already said
    status: untested
```
