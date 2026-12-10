# Stream Deck from the dotfiles (#122)

Status: the library builder (`streamdeck-library`) and `streamdeck-apply` with the first profile
(Ghostty) are in.

Goal: a fresh Mac gets its Stream Deck profiles from one command after `chezmoi apply`, instead of
restoring an app backup (`Preferences > Profiles > Restore`).

## What there is today

- **The XL** (model `20GAT9902`) has 20 profiles: pack profiles installed by hand (Mac Plain XL
  variants of ADX's Apple, Adobe photo (Lightroom, Lightroom Classic, Photoshop), Microsoft and
  tmux packs, Chrome, Blender, Fusion 360, Shapr3D, Slack, KiCad from its plugin), Terminal (ADX's
  iTerm2 profile linked to Ghostty), and Default.
- **The library**, OneDrive (Unstable Studios) > Apps > Stream Deck library: purchased and
  sideloaded originals (13 packs, 2 plugins, 1 icon pack) and `library.json`, the index with each
  file's SHA-256 and the 678 profile variants inside the packs. It's private, so the files stay
  out of this public repo.
- **Stream Deck 8's MCP server** (Claude Code's `StreamDeck`): profiles, pages, actions, plugins,
  the Marketplace. It can build a profile key by key but can't import or export one.

## The library builder: `streamdeck-library`

`dot_local/bin/executable_streamdeck-library` replaces the builder that lived in
`~/.local/state/streamdeck-library/build_library.py` on echo-macaroni (it wasn't carried over; this
is a rewrite that reproduces its `library.json`).

- `streamdeck-library build` re-indexes the library: SHA-256 and size for every file, and for
  every pack the `.streamDeckProfile` variants inside it with their app, style
  (brand/dark/plain, labelled-dark/light), device (standard, xl, mini, neo, plus, plus-xl, studio,
  galleon) and platform. Hand-written fields (title, requires, installed, note, original name)
  are kept. A new file is added with its id, vendor and version from its name
  (`packs/<vendor>/<id>-<version>.zip`); a file that's gone is dropped. Both are printed.
- `streamdeck-library check` verifies every listed file against its checksum.
- Checked against the real library: rebuilding nine of the packs gives a byte-identical index
  (apart from the date), and its variant parser gives the stored app, style, device and platform
  for all 678 variants. A rebuild keeps the index's order, so its diff shows only real changes.

## How Stream Deck profile files work

Checked on this Mac (Stream Deck 8):

- A `.streamDeckProfile` is a zip of one `<uuid>.sdProfile` folder: a `manifest.json` with the
  profile's `Name` and `Device.Model`, and one folder per page with its own `manifest.json` and
  key images. `Device.Model` is the device type (`20GAT9902` is the XL) and `Device.UUID` is
  empty, so **one file is for one device type**, and fits any device of that type. Packs ship one
  file per device type for that reason.
- Stream Deck registers itself as the viewer for `.streamDeckProfile`, `.streamDeckPlugin` and
  `.streamDeckIconPack` files. Opening one (`open <file>` or a double-click) hands it to the app,
  which shows its import dialog; you confirm there. That step can't be scripted, so applying is
  one click per profile.

## `streamdeck-apply`

Decided 2026-12-09, replacing the file-import design of 2026-11-22 (a `.streamDeckProfile` can only
be imported through the app's own dialog, one click per profile, and the app has no export).

- **Packs are a jumpstart, not installed state.** They're where the custom profiles start:
  layouts, icons, the shortcuts and scripts people have worked out. `streamdeck-library extract
  <pack> [--app A] [--device xl]` pulls a variant out for you to take apart while writing a spec.
- **Our own profiles are text specs in this repo**, `macos/streamdeck/profiles/<name>.toml`,
  replayed through Stream Deck 8's MCP helper. Specs are readable and diffable, and say what a key
  does, not how the app stored it. It's a public repo, so the same rule as the BTT preset applies:
  no hostnames, addresses, tokens or client names in a spec. A key that touches a host sends the
  hotkey of a BTT named trigger.

```
streamdeck-apply check    validate every spec; no app needed
streamdeck-apply plan     print the tool calls it would make
streamdeck-apply          create the profiles this device doesn't have (the app must be running)
```

A spec (see `macos/streamdeck/profiles/Ghostty.toml`):

```toml
name = "Ghostty"
device = "Stream Deck XL"        # the device's `type`; a Mac without one skips the spec
app = "/Applications/Ghostty.app"   # "" for none ("*", the default profile, is untested)

[style]                          # the default title format (a key's `size` overrides font_size)
font_family = "Arial"
font_size = 12
bold = true
alignment = "middle"
color = "#d8d8d8"

[[page]]
[[page.key]]
at = [1, 0]                      # [column, row] from the top left
title = "New\ntab"
group = "app"                    # background: macos/streamdeck/icons/app.png
hotkey = "⌘T"                    # modifiers ⌃⌥⇧⌘ then A–Z, 0–9, F1–F20, arrows, ↩, - = , / \ [ ]

[[page.key]]
at = [0, 1]
title = "tmux\nnew"
group = "tmux"
steps = ["⌃A", "C"]              # a multi action: each step is a hotkey
```

How it works:

- **Discovery**: `generation_start` (every other call carries its id), `device_list` for the
  device by type and its grid, `profile_list` for the name. A name that exists is skipped, and
  `--replace` only prints that the profile must be deleted in the app first: nothing is ever
  deleted or changed, so a hand-edited profile survives.
- **Build**: `profile_create`, `layer_create` per extra page (the new page's id is the one `layer_list` shows after the call that it didn't before), then per key `action_place` (hotkey
  settings or an empty multi action), `container_add_action` per step, `action_set_icon` with the
  background's absolute path, and last `profile_set_app`.
- **Page on screen**: key calls only work on the page that is displayed, and the deck flips back
  whenever the front app changes. On a "not displayed" error the tool calls `profile_switch` and
  repeats the call.
- **Backgrounds** are near-black 144×144 tiles with a dim accent bar per group; the README says
  how they were made.
- A failure part-way leaves a half-built profile; the message says to remove it in the app and run
  again. There's no export: the spec is the source, and the live profile isn't read back.

Pack profiles on the XL stay as they are until a custom one replaces them. Plugins and icon packs
aren't installed by the tool.

## Not chosen

- **Installing pack profiles as they are**: they're a starting point; the custom profiles
  replace them.
- **Own profiles in the private library**: safer by default, but no history or review; the scan
  and the BTT-trigger rule keep private details out of the repo instead.
- **Restoring the app's backup** (today's way): a snapshot, not a spec; it carries whatever the
  old Mac had, including leftovers.
- **Importing `.streamDeckProfile` files** (the 2026-11-22 design): the import dialog needs a
  click per profile, and an exported zip of manifests and images isn't reviewable.
- **Writing `ProfilesV3` directly**: undocumented format, and Stream Deck rewrites it while
  running.
