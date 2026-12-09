# Blink Shell

Blink Shell on the iPad (and iPhone) is the way into the machines away from the desk: mosh
into echo-turbine, where the login lands in tmux (`dot_zshrc`). Blink keeps its settings in
its own UI and has no documented export file, so this file is the record: what to enter on a
new device, and what to copy back here after changing something there. It is repo-only
(`docs/` isn't deployed).

Blink's App Store listing mentions "Host sync over iCloud" (docs.blink.sh doesn't). Whether
it's on, and whether a host's Key choice syncs with it: (to record).

Nothing secret goes in this file: no private keys, no passwords, no tailnet domain.

Docs this is based on (checked 2026-12-08): [Hosts](https://docs.blink.sh/basics/hosts),
[Customize](https://docs.blink.sh/basics/customize),
[Advanced SSH](https://docs.blink.sh/advanced/advanced-ssh),
[Advanced Mosh](https://docs.blink.sh/advanced/advanced-mosh),
[Fonts and themes](https://docs.blink.sh/advanced/creating-fonts-and-themes),
[SSH keys](https://docs.blink.sh/basics/ssh-keys).

## What Blink can carry, and where it lives

| Setting | In Blink | Here |
|---|---|---|
| Hosts (alias, hostname, port, user, key, SSH Config text, mosh server/port/prediction) | `config` > Hosts, UI only (no export file; iCloud sync: (to record)) | [Hosts](#hosts) below |
| Keys | `config` > Keys, in the iOS Keychain; Secure Enclave keys can't leave the device | Public keys only, in `private_dot_ssh/private_authorized_keys.tmpl` |
| Theme | `config` > Appearance > Themes, loaded from the URL of a `.js` file | [Appearance](#appearance) below (the URL) |
| Font | `config` > Appearance > Fonts, loaded from the URL of a `.css` file, or a system font | [Appearance](#appearance) below (the URL or name) |
| Font size, bold, cursor blink | `config` > Appearance | [Appearance](#appearance) below |
| Keyboard (modifiers, Caps Lock, shortcuts, smart keys) | `config` > Keyboard, UI only | [Keyboard](#keyboard) below |

## Hosts

Hostnames are the short tailnet names; the iPad resolves them through MagicDNS while the
Tailscale app is connected. Leave Password empty.

| Alias | Hostname | Port | User | Key | Mosh server | Mosh prediction |
|---|---|---|---|---|---|---|
| `echo-turbine` | `echo-turbine` | 22 | `mkhnsn` | the device's Blink key | `/usr/bin/mosh-server` | Adaptive |

SSH Config field: empty for echo-turbine (the UI fields cover HostName, Port and User).
A host that needs more (a tunnel, `ForwardAgent`) gets its lines recorded here verbatim.

echo-turbine runs Tailscale SSH (`RunSSH` in its Tailscale prefs) and has no
`~/.ssh/authorized_keys`: the tailnet's ACL decides who logs in, not the key Blink offers.

Connect with `mosh echo-turbine`. The login opens tmux on its own (`main`, or a session
grouped with it if `main` is open on another screen); to open another
session, `mosh echo-turbine -- tmux new -A -s <name>`.

A Mac target (one with Remote Login on and the device's key in `authorized_keys`) takes
`/opt/homebrew/bin/mosh-server` as its mosh server (Apple Silicon; check with
`which mosh-server`), since mosh comes from the `Brewfile`.
echo-macaroni's login is `service`, never `mkhnsn`, as in `~/.ssh/config`.

## Keys

Each device has its own key, made in Blink (`config` > Keys > `+`). Prefer **Generate SE
Key**: it lives in the Secure Enclave and can only sign, so it can never be copied off the
device. That also means a new or reset device can't restore it: generate a new one.

1. Generate the key on the device and name it after the device (`ipad`, `iphone`).
2. Copy its public key and replace that device's line in
   `private_dot_ssh/private_authorized_keys.tmpl`, comment `Blink iPad (admin@ipad)` or
   `Blink iPhone (user@iphone)`. Remove the line of a device that's gone.
3. `make test` (`tests/authorized-keys.test.sh` checks each line), open a PR, merge, then
   `chezmoi update` (pulls, then applies) on each Mac.
4. Nothing to do on echo-turbine: it takes Tailscale SSH, so the iPad only has to be on the
   tailnet (and allowed by its ACL).
5. Pick the device key on each host (Hosts > Keys).

## Appearance

| Setting | Value |
|---|---|
| Theme | (to record) |
| Font | (to record) |
| Font size | (to record) |
| External Display Fonts Size | (to record) |
| Enable Bold / Bold as Bright | (to record) |
| Cursor Blink | (to record) |

A theme from the [blinksh/themes](https://github.com/blinksh/themes) gallery goes in as the
raw URL of its `.js` file (Appearance > Themes > New Theme > paste the URL > Save); a font
from [blinksh/fonts](https://github.com/blinksh/fonts) as the raw URL of its `.css` file
(Fonts > New Font). Record the URL here, not the file.

## Keyboard

| Setting | Value |
|---|---|
| Caps Lock | (to record) |
| Modifiers (Ctrl, Option, Command) | (to record) |
| Custom shortcuts | (to record) |

tmux's prefix is `C-a` (`dot_config/tmux/tmux.conf`), so Ctrl has to reach the remote as
Ctrl, not as a Blink shortcut.

## New device

1. Install Blink Shell and Tailscale; sign in to Tailscale and connect.
2. Keys: generate the device key and get it into the Macs' `authorized_keys` ([Keys](#keys)).
3. Hosts: check `config` > Hosts for hosts that already synced (iCloud sync, if it's on) and
   add only the rows of [Hosts](#hosts) that are missing, with their SSH Config text. Check
   each host's Key: pick the device key.
4. Appearance and Keyboard: enter the values above.
5. Check: `mosh echo-turbine` opens tmux (`main`, or a session grouped with it).

## After changing something in Blink

Update the matching table here and open a PR. A host's SSH Config text goes in as is,
unless it holds a secret (a password, a token) or a public hostname or IP outside the
tailnet, which stay out.
