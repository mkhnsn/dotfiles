# SidePulse Pro: agent and command status

Approved by Mike 2026-12-30: this Mac only, agent status plus long commands, no 3D prints.

## Goal

The SidePulse Pro (eight LEDs in the SD card slot) shows what Claude Code sessions on this Mac
are doing, and how a long command ended, and a new Mac gets the same setup from `mac-setup`.

Not goals: echo-turbine's sessions, 3D prints, music, battery, mic or camera state.

## Approaches

- **App.** Picked [khromov/sidepulse-swift](https://github.com/khromov/sidepulse-swift): one
  signed app that updates itself, with a Stream Deck key. The official Python app adds remote
  sessions, battery and a generic `report` command, at the cost of a Python service and
  interpreter start on every hook, and logs of raw hook payloads (its issue 116).
- **Commands.** Picked reporting a command to the app as a session. The app already merges
  sessions by priority, so a command and the agents share the lights. Writing the lights for
  everything would fight the app, which owns the device; its Manual mode would hide the agents.
- **Success while agents work.** The app's own green waits until nothing is working, which is
  rarely. Picked a short `sidepulse write` on top. Tested on the device: the app puts its state
  back at the next agent event, 1 to 6 seconds later, so the green is repeated until its time is up.

## Design

- `modify_settings.json` adds the app's Claude Code hooks where `~/.local/bin/sidepulse`
  exists. It replaces all hooks on every apply, so hooks the app installs itself would be lost.
  The command is exactly the one the app writes, so its own check recognizes it.
- `mac-setup` has a `sidepulse` step, shown only with a SidePulse mounted or the app installed.
  It installs the latest release after checking its bundle ID, signature and notarization,
  adds the login item and applies the hooks. On a first install it sets Keep Awake to Never
  (`keep-awake` does that job).
- `pulse run <command>` runs the command unchanged and reports it: working, then green, or red
  if it failed. Ctrl-C clears it. Green flashes for three seconds, then the end is reported, which
  brings the app's state back. Red clears after a minute, or sooner with `pulse clear` or the next
  `pulse run`. Both run in the background, so the command's exit isn't delayed. Only the program's name and its first plain argument
  are reported, since the app keeps a log and arguments can hold secrets; `--name` overrides it.
  The folder it ran in is logged too. Without the app, `pulse run` just runs the command.

## Known limits

- The app has no public way to add a session, so `pulse` uses its hook command as a Claude Code
  session. An app update could change that; the command itself would still run.
- The app shows its highest-priority state only: red from a command hides the agents for
  up to a minute.
- The green flash shows only when `sidepulse write --dry-run` says the app will restore its state,
  so not with the app closed or the device in Manual mode. It ignores the app's Dark Hours.
- Any failed tool call in a session shows red until the session's next step (the app's rule).
- The app keeps every card in the built-in reader from being ejected while Eject Prevention is on.
