# Shortcut sheets: one list, many views

Status: approved by Mike, 2026-12-29.
Mockup: [2026-12-29-shortcut-sheets-mockup.html](2026-12-29-shortcut-sheets-mockup.html) (open it in a browser). It is the approved look. It is throwaway code: build the page fresh.

## Why

Shortcuts and hints are scattered: BTT triggers, a shortcut registry, hand-written tips, the tmux
help screen, and separate cheat sheets for the Home Assistant desk panel in echo-core. Some keys are
written twice, the only Fusion sheet can't be used outside the desk panel, and KiCad has nothing.

Mike wants one store of shortcuts with several views, including a detailed sheet to keep open beside
the app in use, like the mouse pads printed with an app's shortcuts. While working he mostly asks
"what's the key for this?" and sometimes "what could I be using?".

## Goals

- Each shortcut is written once. Adding one updates every view that should show it.
- A page per app that answers "what's the key for X?" at a glance or in a few typed letters.
- A permanent link to every app's page and every section on it.
- Start with Fusion and KiCad's schematic and PCB editors, and bring over everything listed today.

## Non-goals

- The page doesn't follow the app in front.
- Editing in the browser, a database, a login or a server.
- Shortcut help inside the studio's own apps (vtdb-editor and others) stays in those apps.
- Links to a single shortcut. Sections are enough.
- Replacing `macos/btt/triggers.toml` or `macos/shortcuts.toml`. They configure and check real
  bindings; the views read them.

## What would make it a failure

- A sheet with a wrong key. Keys come from the app's own settings or documentation, never memory.
- A second copy of any list left behind after the move.
- Anything client-specific in it: the repo and the page are public.

## Approaches

1. **Everything in dotfiles, with a generated page (picked by Mike).** One repo, one edit, no server
   or login. Shortcuts are added by editing a file, and the list is public.
2. **Its own repo**, pulled in by dotfiles and echo-core. Cleaner to share, but BTT is generated from
   dotfiles, so the list would span two repos.
3. **A hosted app with a database.** Editing from any device, at the cost of hosting, login, backups
   and the checks that run on files today.

The app files don't depend on the rest of dotfiles, so moving to 2 later stays easy.

## The list

`shortcuts/` at the repo root (added to `.chezmoiignore`: it isn't deployed), one TOML file per app.
The file name is the app's page address and never changes once published.

```toml
# shortcuts/kicad-pcb.toml
title = "KiCad PCB Editor"
tab = "KiCad PCB"                       # short name in the row of apps
apps = ["org.kicad.pcbnew"]             # bundle IDs its hints show in; opening from one shows this page
source = "https://docs.kicad.org/10.0/en/pcbnew/pcbnew.html"
checked = "KiCad 10.0.8, 2026-12-29"    # the version the keys were checked against

[[section]]
id = "route"                            # the link: kicad-pcb/#route
name = "Route"

[[section.shortcut]]
keys = ["X"]
action = "Route a track"
label = "Track"                         # short name on the keyboard picture
essential = true

[[section.shortcut]]
keys = ["W", "⇧W"]
action = "Next / previous width"
names = ["Next width", "Previous width"]  # one per key, when the keys do different things
label = "Width"
```

- `keys` uses the glyphs of `macos/shortcuts.toml` (⌃⌥⇧⌘ + key). A space separates the steps of a
  sequence (`C-a c`). Mouse actions (`⌘Click`) are allowed; they appear on the sheet and not on the
  keyboard picture. `command = "gst"` replaces `keys` for something typed.
- `hint` (optional) is a one-line daily hint. Without it, an essential entry's hint is its keys and
  action. Entries that are neither essential nor have a `hint` never become hints.
- `when` (optional) says when an entry applies, like "while routing". In KiCad, V places a via while
  routing and toggles the layer otherwise. The row and the keyboard's list show it.
- `label` is required for an entry with a single-step key. Without `names`, all keys do `action`.
- Two files may list the same app: tmux and Shell both show hints in Ghostty and Terminal. One of them
  then sets `opens = true`, and Hyper+G opens that one. For the terminals it's tmux.
- `platform = "windows"` on an app shows Windows key names: Ctrl, Alt, Win, Enter and Backspace
  (VCarve). `Arrows`, with a modifier, stands for any arrow key.
- Commands planned but not set in the app stay as TOML comments, so no view shows them. That covers
  the "planned" rows in today's Fusion sheet.

Two pages also read settings the dotfiles already manage, read when the page is built:

| Page | Also reads |
|---|---|
| Mac | everything: `triggers.toml` (grouped by its `group`) and `shortcuts.toml` (grouped by owner). No app file of its own |
| Shell | the aliases it names, from `dot_config/shell/aliases.zsh` |

The VS Code page doesn't read `keybindings.json.tmpl`, unlike today's desk panel sheet. Nearly every
key in it runs a task for client work, which doesn't belong on a public page. The one general key
(⇧Return, newline in the terminal) is written in the VS Code file.

`macos/hints.toml` goes away: its tips become entries with a `hint` in the Chrome, VS Code, Slack,
tmux and Shell files, and its `[shell]` block moves to the Shell file.

## The page

As in the mockup, plus these rules:

- **Sheet:** sections of rows, command on the left, keycaps on the right in the section's color. As
  many columns as fit; one in a narrow window. Colors come from the mockup's six, in section order,
  repeating after six. The sheet is the same blue for every app.
- **Find a command:** filters rows by command, section and short name as you type. Every word must
  match. Results stay under their section headings.
- **Essentials only:** shows entries marked essential.
- **Keyboard:** off by default; each browser remembers the choice. It shows a US layout with the
  unmodified commands on the keys. Hovering over a key lists everything it does with each modifier,
  and lights the matching rows. Hovering over a row lights its keys. Clicking or tapping a key pins
  its list; clicking again, clicking elsewhere or Esc closes it. Dots mark keys that do more with a
  modifier, in the section's color. Under 720 px wide, the keyboard and its checkbox are hidden.
  Sequences aren't drawn on it, so a page with only sequences (tmux) has no keyboard.
- **Links:** `<site>/<app>/` and `<site>/<app>/#<section>`. Clicking a section heading, or the link at
  the bottom of the sheet, copies the full public link and shows "Copied" in its place for two
  seconds. Clicking a heading also puts the section in the address bar. Opening a section link
  scrolls to it and marks it. If copying is blocked, the link is shown selected instead.
- **Apps:** the row of apps at the top links to the other pages. The site root opens the page viewed
  last in that browser, or the first one.
- **Keys taken by the Mac:** if a global shortcut in `shortcuts.toml` or `triggers.toml` takes a key an
  app also uses, the row says so ("Raycast has this key"). KiCad's layer pair presets and Raycast's
  clipboard history both use ⇧⌘V, for example.
- **Offline:** a service worker keeps the last copy of the site, so it opens without a connection.
- Works by keyboard alone and by touch.

It is plain HTML, CSS and JavaScript generated by a Python script, with no framework, matching the
repo's other tools. It uses Avenir Next, which Macs and iPads have, with a system font elsewhere.

## Building and publishing

`sheets` (`dot_local/bin/executable_sheets`, Python 3.11+ standard library, tests in
`tests/sheets_test.py`). It isn't called `shortcuts` because that would hide Apple's command of that
name:

- `sheets open [app[#section]]` opens a page as a Chrome app window. With no argument it opens the
  page for the app in front, or the site root if that app has none.
- `sheets build [folder]` writes the site, to look at a change before pushing.
- `sheets generate` writes the tmux help screen (below).
- `sheets check` fails on an invalid file, the same key twice in an app
  without a `when` on each, an app shared by files where not exactly one
  sets `opens`, a label too long for a key, or a stale
  generated file. It warns about keys the Mac takes. It runs in `make test` and CI.

A new workflow builds the site on every push to `main` and publishes it with GitHub Pages at
`https://mkhnsn.github.io/dotfiles/`. Pull requests build it without publishing. Pages is off for the
repo today and has to be turned on (source: GitHub Actions).

A new named trigger, `shortcut-sheet` on Hyper+G, runs `sheets open`.

## The other views

- **Daily hints:** `hints` reads the app files instead of `hints.toml`. How often hints show, muting
  and retiring after three showings don't change. Hints that moved may be shown again.
- **Hyper+H:** stays the clickable list of Mac controls, since its rows run things. It gains a last
  row, "Shortcuts for this app", which runs `sheets open`.
- **tmux help (`C-a ?`):** `dot_config/tmux/executable_keys.sh` is generated from
  `shortcuts/tmux.toml` and committed, so servers get it with no Python or network. It keeps its
  two-column layout and fits the 66 × 26 popup; the check fails if it doesn't fit.
  The README's table of tmux keys becomes a link to the page. The hint row under the status bar stays
  written by hand in `portable.conf`, the one exception: it's a few keys at four widths, in a file
  `tssh` sends to other hosts as it is. The check fails if it names a key `shortcuts/tmux.toml` lacks.
- **Desk panel (echo-core):** the Cheat sheets button opens one popup showing the site. The generator
  (`homeassistant/tools/cheatsheets.py`), its hand-written sheets and the generated popups are
  deleted. If Home Assistant can't show the site in a popup, the button opens it in a browser tab.

## Order of work

1. The list format, check, page and publishing, with KiCad PCB, KiCad schematic, Fusion, VS Code,
   tmux, Shell, Chrome, Slack and Mac. `sheets open` and Hyper+G.
2. Hints, Hyper+H and tmux help read the list; `hints.toml` is deleted.
3. The desk panel switches over in echo-core, and its generator is deleted.
4. VCarve.

Each step is its own PR. README.md and CLAUDE.md change with the step they describe.

## Checking the keys

- KiCad: the 10.0 manual's action tables, then compared with the hotkey list in KiCad on this Mac.
  The manual writes Ctrl where the Mac uses ⌘; the app's own list decides.
- Fusion: today's desk panel sheet, checked against Autodesk's current shortcut list.
- VS Code, Chrome and Slack: their published macOS lists.
- Essentials are a first guess until Mike has used the sheets. Changing one is a one-word edit.

Tests use made-up app files, not the real ones; the real ones only have to pass `sheets check`.

## Left to the builder

- Splitting the script into parts, the page's markup, and how the build passes data to the page.
- Whether KiCad's editors report their own bundle IDs when opened from the KiCad project window. If
  they don't, use the window title to pick the page.
- The exact wording of `check` messages.
