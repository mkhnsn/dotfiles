# Shortcut sheets implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One list of app shortcuts in dotfiles, shown as a public page per app, daily hints, tmux help and the desk panel.

**Architecture:** `shortcuts/<app>.toml` is the list. `sheets` (one Python script) loads and checks it, adds the pages built from settings (Mac, Shell aliases), and writes the site, the tmux help and the hints' entries. The page is one HTML template with a data block per app.

**Tech stack:** Python 3.11+ standard library, plain HTML/CSS/JS, GitHub Pages through Actions.

**Spec:** [2026-12-29-shortcut-sheets-design.md](../specs/2026-12-29-shortcut-sheets-design.md)

## Global constraints

- Python 3.11+ standard library only; re-exec under Homebrew's Python like `hints` (BTT's PATH finds 3.9).
- The repo and page are public: no client content.
- Keys come from official docs or the app itself, never memory. A key that can't be confirmed is left out.
- Tests use made-up app files. Each new test runs in both `Makefile` and `.github/workflows/test.yml`.
- No compatibility code: replaced files and readers are deleted in the same PR.
- Site address: `https://mkhnsn.github.io/dotfiles/`. Links: `<site>/<app>/#<section>`.
- Conventional commits. Every PR gets an `unst:reviewer` pass. Nothing is merged without Mike's ask.

## Review focus

1. Keys that are also syntax (`,` `+` `/` `` ` `` `\` `<`) parse, render escaped and land on the right key. (Tasks 1, 2)
2. A link to a section that no longer exists opens the page at the top, with no error. (Task 2)
3. Blocked storage or clipboard: the page still works, and the link is shown selected. (Task 2)
4. A page visited before an update shows the new version when online. The service worker is network-first. (Task 2)
5. One broken app file never stops the other hints; BTT runs `hints` on every app switch. (Task 4)

## Task 1: the list and `sheets check` (PR 1)

**Files:** create `dot_local/bin/executable_sheets`, `tests/sheets_test.py`, `shortcuts/{kicad-pcb,kicad-schematic,fusion,vscode,chrome,slack,tmux,shell}.toml`; modify `.chezmoiignore`, `Makefile`, `.github/workflows/test.yml`.

**Produces:**
- `parse_keys(s) -> list[dict]`: one `{"mods": "⇧⌘", "key": "Z"}` per step; modifiers in ⌃⌥⇧⌘ order; tmux's `C-a` becomes `⌃A`. A bad string raises `ValueError`.
- `load_apps(src) -> list[dict]`: each file plus `id` (file name), in the order of `order` (an integer in each file).
- `problems(src) -> tuple[list[str], list[str]]`: errors and warnings.
- `pages(src) -> list[dict]`: the app files, plus Mac, with Shell's aliases filled in; each shortcut gets `taken` (the owner's name) when a global shortcut has its key.

- [ ] Write failing tests: `parse_keys` for `X`, `⇧⌘Z`, `⌘,`, `⌘+`, `⌘K ⌘S`, `C-a |`, `⌘Click`, and a bare `⌘` (error).
- [ ] Write failing tests that `problems` reports: unknown field; missing title, order, source, checked, section id, name or action; duplicate section id; `names` of a different length than `keys`; both or neither of `keys` and `command`; a missing or over-long `label` (10 characters a line, two lines) on a single-step key; the same key twice without `when` on each; a shared app without exactly one `opens`; invalid TOML, naming the file.
- [ ] Write failing tests that ⇧⌘V owned by Raycast gives a warning and `taken == "Raycast"`, that a scoped registry entry doesn't, and that Mac groups triggers by `group` and the registry by owner.
- [ ] Implement until they pass: `python3 -I tests/sheets_test.py`.
- [ ] Write the eight app files from the official pages named in `source`. Compare KiCad's with its own hotkey list. Confirm in the apps the tips the docs don't list (Chrome's ⇧⌘A) or drop them.
- [ ] Run `sheets check` (expect `ok:`) and commit.

## Task 2: the page (PR 1)

**Files:** create `shortcuts/site/{page.html,sheet.css,sheet.js,sw.js}`; modify `executable_sheets`, `tests/sheets_test.py`.

**Consumes:** `pages(src)`. **Produces:** `build(src, out)`, writing `index.html`, `<id>/index.html`, the assets and `sw.js` with a version made from the content's hash.

- [ ] Write failing tests: a page per app and Mac; `</script>` and `<` in an action can't break out of the data block; the version changes with content; relative asset paths work under `/dotfiles/`.
- [ ] Build the page to the spec and mockup: rows readable without JavaScript, then search, essentials, keyboard, links and copying.
- [ ] Check in a browser at 1280, 768 and 390 px: no wrapped or clipped rows or key labels in any app; hover, click and Esc; touch-size targets; search; copy with the clipboard allowed and blocked; an unknown section link; keyboard-only use; offline after one visit.
- [ ] Commit.

## Task 3: publishing and opening it (PR 1)

**Files:** create `.github/workflows/sheets.yml`; modify `executable_sheets`, `macos/btt/triggers.toml`, `macos/btt/symbols.toml`, `macos/btt/Default.bttpreset` (generated), `tests/no_pycache_test.py`, `README.md`, `CLAUDE.md`.

- [ ] Write failing tests with stubbed `open` and `lsappinfo`: `open kicad-pcb#route` opens Chrome with `--app=<site>/kicad-pcb/#route`; no argument uses the app in front, then the site root; an unknown app or section exits 1 and lists the valid ones.
- [ ] Implement `open`. It loads `hints` from next to it for `front_app()`.
- [ ] Add the trigger `shortcut-sheet` (Hyper+G, group Mac), then `trigger-check --measure` and `--write`.
- [ ] Add the workflow: build on pull requests, build and deploy on `main`, workflow-level concurrency.
- [ ] Turn on Pages with Actions as the source. `make test` passes. Open PR 1.

## Task 4: hints, Hyper+H and tmux help (PR 2)

**Files:** modify `executable_hints`, `executable_trigger-check`, `executable_sheets` and their tests; regenerate `dot_config/tmux/executable_keys.sh` and the preset; delete `macos/hints.toml`; modify `README.md`, `CLAUDE.md`.

**Produces:** `sheets.hint_entries(src) -> list[dict]` (`name` = `sheet:<app>:<section>:<action>`, `hint`, `apps`, `tip`); `sheets.tmux_help(src) -> str`.

- [ ] Write failing tests: entries that are essential or have a `hint` become hints and others don't; aliases still read "In the shell, gst runs: …"; one broken app file drops only its own hints; the triggers' hints survive all of them breaking.
- [ ] Replace `check_tips` and the tips and aliases part of `load_extra` with `hint_entries`. Delete `hints.toml` and `hints check`.
- [ ] Write failing tests: `tmux_help` fits 66 × 26; `check` fails on a stale `keys.sh` and on a hint-row key that `tmux.toml` lacks. Implement `sheets generate`.
- [ ] Add the Hyper+H row "Shortcuts for this app" before "Next hint", and regenerate the preset.
- [ ] Replace the README's tmux key table with a link. `make test` passes. Open PR 2, stacked on PR 1.

## Task 5: desk panel (echo-core PR, after PR 1 is live)

**Files:** modify `homeassistant/config/dashboards/desk.yaml`, `homeassistant/README.md`; delete `homeassistant/tools/cheatsheets.py`, `homeassistant/cheatsheets/`, `homeassistant/config/dashboards/cheatsheets/`.

- [ ] Point the Cheat sheets button at a popup holding the site, with clipboard access allowed. If Home Assistant blocks it, open a browser tab.
- [ ] Run the config checks, open the PR, and check the button on the panel once applied.

## Task 6: VCarve (PR 3)

- [ ] Add `shortcuts/vcarve.toml` with `platform = "windows"` from Vectric's own shortcut list, with a test that modifiers show as Ctrl, Alt and Shift. Open PR 3.
