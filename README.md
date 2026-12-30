# Dotfiles Managed with chezmoi

This repository contains my personal dotfiles managed with [chezmoi](https://www.chezmoi.io).  
The goal is a clean, portable, reproducible setup across macOS, Linux, and GitHub Codespaces.

The repository is designed to support **three installation modes**:

- GitHub Codespaces (automatic)
- Personal machines (full setup)
- Temporary or shared machines (lite setup)

---

## Quick Start

### 1. GitHub Codespaces (automatic)

If this repository is selected as your dotfiles repository in **GitHub Codespaces settings** and  
**“Automatically install dotfiles”** is enabled, setup runs automatically.

No manual steps are required.

This relies on GitHub’s official dotfiles mechanism and does not require `install.sh` to be invoked manually.

---

### 2. Personal machine (full setup) — recommended

Use this on any personal macOS or Linux machine. This is the **recommended** way to install,
even for quick setups, because it puts chezmoi in `~/.local/bin` (which is on PATH) and
handles all dependencies automatically.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/mkhnsn/dotfiles/main/install.sh)"
```

Notes:

- Run it as your own user in Terminal, not as root or from an RMM shell (Ninja's terminal runs as root)
- macOS: installs Homebrew first if it's missing, which also installs the Command Line Tools (git); it asks for your password
- Full setup: templates read Doppler, so `chezmoi apply` doesn't need 1Password. Only
  `dev_openshift` machines (the JFrog template, until #204) run `.install-password-manager.sh`
  (a chezmoi `read-source-state.pre` hook) before any template is rendered; it installs 1Password
  and its CLI on macOS and waits while you sign in and turn on Settings > Developer >
  Integrate with 1Password CLI
- Works on Linux too — installs chezmoi and applies dotfiles in one step

---

### 3. Temporary or shared machine (lite setup)

Use this on machines you don't own long-term (servers, borrowed laptops, CI runners).

> **Important:** The default chezmoi installer puts the binary in `~/bin`, which is
> not on PATH in this setup. Always use `-b ~/.local/bin` to match the managed PATH.

```bash
sh -c "$(curl -fsLS get.chezmoi.io)" -- -b ~/.local/bin init --apply mkhnsn/dotfiles
```

This installs chezmoi to `~/.local/bin` and applies dotfiles without interactive secret setup.
`~/.ntfy.yml` (from Doppler) and `~/.ssh/authorized_keys` are skipped and left as they are.
For the full experience (Homebrew packages, 1Password, etc.), use option 2 instead.

---

### 4. WSL / headless full setup

Machine secrets come from Doppler: give the box a read-only Doppler service token first (see
[Where secrets live](#where-secrets-live)). A 1Password service account is needed only on
`dev_openshift` machines, for the JFrog template (until #204): there is no Linux 1Password
desktop app, so the CLI can't use desktop-app integration and reads with a
**1Password service-account token** instead.

**One-time provisioning (in 1Password):**

1. Create a custom vault named `Automation` for the items templates read (the built-in
   `Private` vault can't be shared with service accounts).
2. Create a service account with read access to `Automation`; copy its token.

The ntfy keys come from Doppler, not 1Password (see [Doppler](#doppler)). On WSL,
`chezmoi init` picks the `wsl` config, which holds only those keys; give the machine a
read-only service token for `dotfiles/wsl` at scope `/`, piped in so it stays out of argv
([Doppler's docs](https://docs.doppler.com/docs/service-tokens)). Start the line with a space,
so it stays out of shell history: zsh leaves such lines out (`HIST_IGNORE_SPACE`, set in
`dot_config/shell/env.zsh`), and so does Ubuntu's default bash (`HISTCONTROL=ignoreboth`), which
a fresh WSL box may still be running before its login shell becomes zsh. A mouse copy of the
line can drop the leading space, so check it's there:
` echo 'dp.st.wsl....' | doppler configure set token --scope /`.

**Install:**

```bash
export OP_SERVICE_ACCOUNT_TOKEN=ops_...
bash -c "$(curl -fsSL https://raw.githubusercontent.com/mkhnsn/dotfiles/main/install.sh)"
```

This is a **persistent install**: `install.sh` clones the repo to chezmoi's source dir
(`~/.local/share/chezmoi`) and keeps the config, so `chezmoi apply` / `chezmoi edit` /
`chezmoi update` work afterward. (Set `DOTFILES_ONESHOT=1` before the curl for a throwaway
init-apply-purge instead.)

`chezmoi init` sees the token and records `op_mode = "service"`; on Linux, WSL and macOS
servers alike, `run_05-op-service-token.sh.tmpl` saves the token to
`~/.config/op/service-account.env` (0600), which `env.zsh` sources, so later `chezmoi apply`
runs and fresh shells stay authenticated without re-exporting it. `~/.zshenv` also adds both
`~/.local/bin` and `~/bin` to PATH, for every zsh, so `chezmoi` is found regardless of where the
installer placed it.

**Switching an already-installed machine to service mode:** `op_mode` is decided at
`chezmoi init` time, and an exported token is authoritative. So if a box was first applied
without the token (and is stuck in `account` mode), just export the token and re-init:

```bash
export OP_SERVICE_ACCOUNT_TOKEN=ops_...     # or: source ~/.config/op/service-account.env
chezmoi init                                # regenerates config -> op_mode = "service"
chezmoi apply
chezmoi data | grep op_mode                 # confirm -> "service"
```

**Rotating the token:** the `op` CLI can only `create` service accounts, not rotate or
delete them — do that in the 1Password admin console (Developer Tools → Service Accounts →
rotate the token, which keeps the same vault grants). Then update the two places the token
lives: the 1Password item where you stashed it, and each machine's persisted file:

```bash
( umask 077; printf 'export OP_SERVICE_ACCOUNT_TOKEN=%q\n' 'ops_NEW...' > ~/.config/op/service-account.env )
chmod 600 ~/.config/op/service-account.env
exec zsh && op whoami   # reload + confirm the new token works
```

`run_05-op-service-token` never overwrites an existing `service-account.env`, so editing it directly is
the rotation path — re-running the installer will not update it. No repo change is needed;
the token never lives in chezmoi.

#### Windows Terminal theming (from WSL)

`run_windows-terminal.sh.tmpl` mirrors the Ghostty look (JetBrains Mono + the `Darkside`
scheme with its bright black lifted to `#7a7a7a`, slight transparency) into Windows Terminal. chezmoi runs inside WSL but Windows
Terminal owns its `settings.json` on the Windows side, so the script **surgically merges**
font / color scheme / opacity / default-profile into the existing file (under
`/mnt/c/Users/<you>/AppData/Local/Packages/Microsoft.WindowsTerminal_*/LocalState/`) rather
than overwriting it — everything the app manages (profiles, GUIDs) is preserved, and a
one-time `settings.json.chezmoi.bak` backup is written.

Two notes:

- **Launch Windows Terminal once first** so `settings.json` and the WSL profile exist; the
  script runs on every `chezmoi apply` and is a no-op until then (and idempotent after).
- **Install the JetBrains Mono Nerd Font on Windows** for starship/eza glyphs (Ghostty has a
  built-in Nerd Font fallback; Windows Terminal does not). With `scoop` (run from Windows
  PowerShell, not WSL):
  `scoop bucket add nerd-fonts && scoop install JetBrainsMono-NF-Mono`. Note the package is
  `JetBrainsMono-NF-Mono` (patched, registers as `JetBrainsMono Nerd Font Mono`) — **not**
  the plain `JetBrains-Mono`, which ships no glyphs despite living in the same bucket. The
  `-Mono` variant keeps icons single-cell-width, best for terminals. `FONT_FACE` in
  `run_windows-terminal.sh.tmpl` must match the family name shown in the WT font dropdown.

#### General dev tools on Linux

On full-setup Linux machines (and `dev_openshift` ones), `run_linux-dev-tools.sh.tmpl` installs
the tools macOS gets from the `Brewfile` (every apply; each step retries until its tool is there):

- **mise** in `~/.local/bin`, a pinned release checked against its SHA-256 (Fedora doesn't
  package it). It provides Node.js and pnpm; see [Node and pnpm](#node-and-pnpm-mise).
- **Python 3** with `venv`/`pip` (`python3-full` on apt).
- **Ansible**, isolated as a uv tool.

#### Node and pnpm (mise)

Node.js and pnpm come from [mise](https://mise.jdx.dev/) on every machine: the `Brewfile` on
macOS, `run_linux-dev-tools.sh.tmpl` on Linux. `run_after_mise-1-install.sh.tmpl` installs what
`~/.config/mise/config.toml` (`dot_config/mise/config.toml`) names on each apply.

- Outside a repo: Node 24 and pnpm 12.
- In a repo: its own pins. `idiomatic_version_file_enable_tools = ["node", "pnpm"]` makes mise
  read Node from `.nvmrc`, `.node-version` or `package.json` `devEngines.runtime`, and pnpm from
  `devEngines.packageManager` or `packageManager`; a version it doesn't have yet installs on
  first use. mise doesn't read `engines.node`. No Corepack (Node 25+ doesn't ship it).
  ([Node in mise](https://mise.jdx.dev/lang/node.html))
- PATH: `~/.zshenv`, which every zsh reads (`zsh -c`, `ssh host 'cd repo && pnpm test'`,
  scripts), puts the mise shims first, then `~/.local/bin` and `~/bin`, and sets `GHQ_ROOT`.
  The shims work without activation ([shims](https://mise.jdx.dev/dev-tools/shims.html)).
  `~/.zprofile` puts them back in front after macOS's `path_helper` reorders PATH in login
  shells. There's no `mise activate`: it puts the versions chosen where the shell started ahead
  of the shims and changes them only from a prompt hook, so a frozen shell snapshot (Claude
  Code's Bash tool) would ignore each repo's pins. `tests/shell-path.test.sh` checks
  non-interactive, login and interactive shells, and fails if `env.zsh` activates. chezmoi owns `~/.zshenv` and
  `~/.zprofile`, so lines an installer adds there (OrbStack, conda, rustup) belong in
  `dot_zshenv`/`dot_zprofile`.
- Global CLIs: add them as `"npm:<package>"` tools in `dot_config/mise/config.toml`, not
  `pnpm add -g` (`PNPM_HOME` isn't set). Edit the chezmoi source, not `~/.config/mise`, and don't
  use `mise use -g`, which rewrites the managed file.
- `run_after_mise-2-cleanup.sh.tmpl` runs once per machine, after mise serves `node` and `pnpm`
  (until then it leaves fnm's files for a retry and adds a todo; a marker in
  `~/.local/state/dotfiles` records that it ran). `env.zsh` stops running fnm on the first apply
  regardless, so until mise works a shell gets whatever other Node the machine has
  (echo-turbine: `/usr/bin/node`; a WSL `dev_openshift` machine may have none). It removes what the fnm setup left: `~/.local/bin/fnm`, fnm's Node versions
  (`~/.local/share/fnm`), the `pnpm`/`pnpx` links in `~/.local/bin` that point into fnm or
  `~/.local/share/pnpm-standalone`, and that directory.
  Other Node installs, the rest of `~/.local/bin` and pnpm's store stay; `npm i -g` packages
  under fnm's Node, old global pnpm commands and, on workstations, Homebrew `node`/`pnpm` become
  todos.
- Server Macs keep Homebrew `node` and `pnpm`, installed by echo-core's `echo-macaroni-base.yml`: they're the CI runner
  pool's tools (echo-macaroni's runners run with `/opt/homebrew/bin` first; echo-core
  `runners/macos/tools.txt`), not the dev toolchain.

#### OpenShift client dev toolchain (`dev_openshift`)

Opt-in additions for the OpenShift client engagement, and nothing else: with it off, a machine
is missing only what that work needs. Enable it at init by answering yes to
the "OpenShift dev toolchain?" prompt, seeding `DOTFILES_OPENSHIFT=1` in the env, or setting
`dev_openshift = true` in the chezmoi config. It's off by default.

When on, **inside WSL/Linux**:

- `run_after_dev-openshift.sh.tmpl` (every apply, idempotent) installs **Node 22 and 24** with
  mise (the versions the client repos pin; a repo gets 22 from its `.nvmrc`, `.node-version` or
  `devEngines.runtime`, and 24 is the default otherwise) and **Helm 3.x** natively in
  `~/.local/bin` (the Windows Helm is 4.x, which breaks Helm 3 charts).
- On WSL it **symlinks the Windows binaries** `podman` and `oc` into `~/.local/bin` (the
  FIPS-approved Windows builds; chezmoi shims, it does not install them). Git stays WSL-native
  on purpose. If a `.exe` isn't found, apply still succeeds and prints a hint.
- `~/.config/shell/openshift.zsh` (`KUBECONFIG`, `k` and `kubectl` as `oc`, `ansiblevenv`) and
  `crc-hosts` are deployed.
- The JFrog credentials, the `~/src/ngde` workspace clone and the work git identity apply.

> Path-translation caveat: the shimmed `podman`/`oc` are Windows binaries, so paths you
> pass them are Windows paths — use `wslpath -w` when handing them a WSL path.

The Windows side is a separate, explicit step — run **`scripts/windows-client.ps1`** once from
**Windows PowerShell** (the repo is reachable at `\\wsl$\<distro>\home\<you>\.local\share\chezmoi\`).
It installs Podman, Podman Desktop, Git for Windows (winget) and `oc` (public mirror); Helm is not installed on Windows.
**CRC and its FIPS bundle** need a Red Hat pull secret and are printed as manual steps.

**`scripts/jetkvm-os-services-fix.ps1`** repairs JetKVM OS Services on a Windows host when
`service.log` repeats `Could not find DeviceInterfaceGUIDs in registry`
([jetkvm/os-services#14](https://github.com/jetkvm/os-services/issues/14)). It re-enumerates
the whole JetKVM with its cached `usbflags` entry cleared (removing only the OS Services
interface doesn't work, Windows re-creates it with the stale state), then restarts the agent and
waits for it to connect. With nothing to fix, it reports the agent's last logged state. It
elevates itself, so copy it to a local path first (`Copy-Item \\wsl$\<distro>\...\jetkvm-os-services-fix.ps1 $env:TEMP`).
`-WhatIf` is an unelevated dry run, `-Force` re-enumerates a healthy interface, and
`-DisableUsbSelectiveSuspend` turns off USB selective suspend in the active power plan.

---

## Updating

Once installed, update configuration at any time with:

```bash
chezmoi apply
```

To force-refresh external dependencies (plugins, git repos):

```bash
chezmoi apply -R
```

---

## Repository Structure (High-Level)

- `dot_*/` — canonical configuration templates managed by chezmoi
- `.chezmoiexternal.toml` — external git‑based dependencies (zsh plugins, etc.)
- `install.sh` — installs chezmoi and applies the dotfiles (Codespaces, curl installs)
- `private_*.tmpl` — secret-backed or machine-specific templates
- `dot_claude/` — personal Claude Code settings, instructions, rules and hooks. The studio's
  skills, agents, hooks and conventions come from the `unst` plugin
  ([unstable-studios/claude-plugins](https://github.com/unstable-studios/claude-plugins)),
  which `chezmoi apply` installs (`/unst:pr`, the `unst:reviewer` agent and so on). Both plugin
  marketplaces have auto-update on, so plugins update in the background in interactive sessions.
  The build hosts rarely start one, so echo-core's Ansible runs `claude-plugins-update` there daily
  (marketplaces, user-scope plugins, and the `autoUpdate` flag); `doctor.sh` warns when a studio
  plugin is behind its latest release

This structure keeps base configuration portable while allowing platform-specific behavior.

---

## VS Code Configuration

VS Code configuration is generated from canonical templates and applied to the correct OS-specific paths.

- Base templates live under `.chezmoitemplates/vscode/`
- macOS and Linux wrappers map these templates to the appropriate VS Code directories

This allows a single source of truth while remaining OS‑correct.

---

## Zsh & Completion Recovery

If zsh completions become stale or corrupted:

```bash
rm -f "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump"* 2>/dev/null || true
exec zsh
```

This clears the completion cache and forces regeneration.

---

## Clipboard

`clip` copies a file or stdin to the clipboard on macOS, WSL, Wayland and X11. In an ssh session it
uses OSC 52, so the copy lands on the machine you're at, not the one you're logged into.

```bash
clip notes.txt
git log -1 | clip
clip --rich report.md   # formatted, for pasting into Gmail, Jira or Slack
```

`--rich` renders Markdown to HTML with `pandoc` (or `npx marked` without it), or takes a `.html`
file, or piped input starting with `<`, as it is. Tables get borders, since Gmail and Jira drop
unstyled ones. On macOS and WSL the plain text goes on the clipboard too, so pasting into a
terminal still works; on Wayland and X11 it's HTML only. Over ssh there is no rich clipboard, so
it copies plain text and says so.

## tmux

Config: `~/.config/tmux/tmux.conf` on every machine. A `~/.tmux.conf` would override it;
`doctor.sh` warns if one exists. It loads `portable.conf` (prefix, keys, status bar, hint
row: everything that needs only tmux) and adds what depends on this machine (zsh, the help
popup, plugins).

A server holds sessions, a session holds windows (the tabs in the status bar), and a window
splits into panes. One session per project works well, with windows for the editor or
Claude, a shell and logs.

ssh and mosh logins open tmux automatically. The first one attaches to `main`. If `main` is
already open on another screen, the new login gets a session of its own grouped with `main`:
the same windows, but you can look at a different one. It closes when you detach. Detaching
ends the connection. To open a separate session instead, run
`mosh <host> -- tmux new -A -s <name>`. To skip tmux, run `ssh -t <host> NO_TMUX=1 zsh -l`.

tmux-resurrect and tmux-continuum save sessions every 15 minutes and restore them after a
reboot.

On a host without these dotfiles, such as a shared account, `tssh <ssh arguments>` gives you
the same prefix, keys and hint row without installing anything there:

```sh
tssh build-box
tssh --session logs -i ~/.ssh/id_rsa someone@192.0.2.10
```

It sends `portable.conf` inside the ssh command, writes it to the host's `$XDG_RUNTIME_DIR`
(memory-backed, emptied at reboot) and starts tmux on a socket named after you, so the
account's default tmux server and other people's sessions keep their own settings. Where
the host has no runtime directory, the file goes to tmux's per-user directory under `/tmp`.
The host's `/etc/tmux.conf` is loaded first, so site settings such as an idle lock still
apply.

Sessions started this way are separate from the default server's: reattach with `tssh`
again, or on the host with `tmux -L <your user name> attach`. tmux reads the config when
that server starts, so after changing `portable.conf` end it with
`tmux -L <your user name> kill-server` on the host. Plugins and `C-a r` are not available
there, and `C-a ?` shows tmux's full key list instead of the popup. Needs tmux 3.2 or newer
on the host.

The prefix is `C-a`; with tmux nested on a Mac, `C-a C-a` reaches the inner one.

The keys are on the [tmux page](https://mkhnsn.github.io/dotfiles/tmux/), and `C-a ?` shows them in
tmux. Both come from `shortcuts/tmux.toml`: after changing it, run `sheets generate` for the `C-a ?`
screen. The hint row is written by hand in `portable.conf`; `sheets check` fails if it names a key the
list doesn't have. The mouse moves between panes too; `C-a m` turns it off if touch input
misbehaves, e.g. on an iPad.

---

## Git, SSH, and Signing

- SSH authentication uses the 1Password SSH agent on supported platforms; git over SSH in
  Claude Code and SSH sessions uses the same per-machine fallback key as signing
- Git commit signing uses SSH keys: 1Password locally, a per-machine fallback key in Claude
  Code and SSH sessions
- `~/.config/git/allowed_signers` is rebuilt from the GitHub account's signing keys on each apply

Which key does what, and how to retire a machine's key: [docs/keys.md](docs/keys.md).

No private keys are stored in this repository.

On Macs chezmoi also writes:

- `~/.ssh/config`: the 1Password agent and its per-host keys, short tailnet names
  (`ssh mikebook-pro`) expanded to MagicDNS, tailnet hosts' keys trusted on first use,
  agent forwarding to tailnet hosts only, and `service` as the login for echo-macaroni.
  The tailnet's domain is read from Tailscale at apply time (it isn't in this public repo),
  so apply again once Tailscale is connected.
  Every host except github.com shares one connection (`ControlMaster auto`, socket `~/.ssh/cm-%C`, kept 15 minutes,
  keepalive every 30 s). After a network change, `ssh -O exit <host>` drops a
  stale one; `-o ControlPath=none` forces a fresh login.
- `~/.ssh/authorized_keys`: the public keys committed in `private_dot_ssh/private_authorized_keys.tmpl`
  (no secret manager): the Echo-Net Admin key and Blink Shell's keys on the iPad and iPhone.
  Blink's hosts, appearance and keyboard settings, and how to set up a new device:
  [docs/blink.md](docs/blink.md).

Incoming SSH needs Remote Login, which `mac-setup` turns on for your user only. Tailscale
SSH isn't used on the Macs: the app build on workstations can't run its SSH server, and server
Macs (`tailscaled`, which could) keep Remote Login until it's been tried there. echo-turbine
(Linux) does take Tailscale SSH, so the tailnet's ACL, not `authorized_keys`, decides who logs in.

### Claude Code sessions on GitHub

In a Claude Code session, `gh` on `unstable-studios` repos runs as the **Unstable Studios
Claude sessions** GitHub App, so comments, labels, issues and PRs show its bot as the author
(the org tracker ignores bots) and Mike can approve a session's PRs. `~/.local/bin/gh` is a
small wrapper: outside Claude Code (no `CLAUDECODE`), or with `GH_TOKEN`/`GITHUB_TOKEN` set,
it is plain gh. In a session it hands the command to `claude-gh`, which picks the identity:

- **The app**: commands on an `unstable-studios` repo (from `-R`/`--repo`, a github.com URL
  argument, `gh api repos/<owner>/…`, `GH_REPO`, or the current checkout's remote). `@me` in
  user flags (`--assignee`, `--author`, `--add-reviewer`, …) and `--search` becomes Mike's
  login, since an installation token has no user of its own.
- **Mike** (gh's own login): approvals (`gh pr review --approve`, or `APPROVE` in a `gh api`
  call), admin merges (`gh pr merge --admin`), any command naming a repo outside the org
  (`issue transfer` and `label clone` targets, a bare `repo clone name`), and what the app
  can't do: `auth`, `search`, `status`, `project` and the `--project` flags, `secret`, `gist`,
  `repo create/edit/fork/…`, `workflow run`, `run rerun`, `gh api` outside `repos/`, repo
  admin, secrets and Actions-write endpoints, and GraphQL that asks for `viewer`.

The app has no Workflows permission, so it can't merge a PR that changes `.github/workflows/`:
run that merge with `CLAUDE_GH_AS=mike`.

`claude-gh --which <gh args>` prints the choice; `CLAUDE_GH_AS=mike` (or `app`) forces one.
The token is an installation token (an hour), minted with the app's ID and private key from
Doppler (`CLAUDE_GH_CLIENT_ID`, `CLAUDE_GH_APP_KEY`) and cached in `~/.cache/claude-gh` (0600).
Without it (secrets missing, offline) a read (`view`, `list`, `diff`, `checks`, a `gh api` GET
with no body, an inline graphql query) runs as Mike and says so on stderr; anything else is
refused, since as Mike a comment or label on an org issue would read as his answer.
`CLAUDE_GH_AS=mike` runs it anyway. After a failed mint it waits 10 minutes before trying again.
The wrapper is installed where the machine's Doppler config holds the app's secrets (`base`).
The app has Contents, Issues and Pull requests (read and write), Actions, Checks, Commit
statuses and Metadata (read; `gh pr checks` needs the middle two), and is installed on all org
repos. Git pushes stay Mike's (SSH).

### Finding and cloning repos

Repos are cloned with ghq under `~/src` (`gget owner/repo` clones and changes into it). `c`
fuzzy-finds a repo and changes into it: the ones you've cloned, plus every repo of yours and
your GitHub organizations' that you haven't (archived ones left out), marked `clone`. Picking
one of those clones it first. The GitHub list is cached in `~/.cache/cproj/remote` and
refreshed in the background once a day; `cproj-refresh` updates it now.

### Reclaiming disk space across clones

`git-sweep` (installed to `~/.local/bin`, also runs as `git sweep`) scans every repo under
your ghq root and reports size, reclaimable build output, and any work that exists only
locally. It changes nothing unless you pass `--apply`:

```bash
git-sweep                                             # dry run with summary
git-sweep --apply --artifacts --branches --only-safe  # clean, skipping repos with local-only work
git-sweep --apply --gone                              # also drop branches whose PR merged
```

For the current repo only, `empty-yard-debris` fetches, lists local branches whose remote
branch was deleted, and removes the ones that are merged or squash-merged (asks first;
`-n` dry run, `-y` no prompt, `-f` also delete unmerged ones). Run either with `--help`.

---

## echo-provision

On full-setup Macs and Linux machines, `chezmoi apply` installs `echo-provision` (guided setup for
drives and YubiKeys) into `~/.local/bin` from the latest release in the private
`unstable-studios/echo-core` repo, and updates it when a new release comes out. It needs `gh`
signed in with access to that repo, and skips quietly otherwise.

---

## New Mac checklist

`mac-setup` walks a Mac through the whole setup and checks each step: MDM enrollment,
FileVault, profiles and the Ninja agent, the escrowed secrets in 1Password, Command Line
Tools, Homebrew, the 1Password app, SSH agent and browser integration, the Cloudflare read-only MCP token, dotfiles and Brewfile, `gh` and Doppler sign-in, the Home Assistant session webhook and MCP token (from Doppler), Doppler set up in every repo with a `doppler.yaml`,
the computer name (renamed in SimpleMDM), Desktop & Documents in iCloud,
Tailscale (name and tag), Remote Login, Remote Management (for you only) and staying awake on power, BetterTouchTool (preset, snapping, MCP server), Raycast (Cloud
Sync, weekly exports, the settings that stay on each Mac, and the echo-m365 sign-in its Generate TAP command needs: the
`AdminAccount` from that repo's `tenant.psd1`), Zoom's video shortcut, Stream Deck's Device Control and Data Access and Local Network switches, workstation apps (Brewfile, vendor
downloads, Gridfinity Studio, the SidePulse lights when one is plugged in, licenses, HueForge plugins, Fusion add-ins, the Quad Remesher Blender add-on), Ninja Remote's Screen Recording approval, Ninja Backup's deployment and a first
backup run, macOS settings and the Dock, desktop widgets, the Finder sidebar favorites (set by hand from the list it prints: Home, `~/src`, Applications, Desktop, Downloads, iCloud Drive, OneDrive, Google Drive; no Recents, AirDrop or Documents), the printers (EPSON ET-3850 and Rollo X1040, added driverless with `lpadmin -m everywhere` when missing), Time Machine to echo-nas (virtual machines excluded), and the default browser. It ticks what's done, says what to do next, offers to do it when it
can, and re-checks before moving on. Re-run it any time; `mac-setup --status` only checks.
For apps with no Homebrew cask it opens the download page, waits for the file in `~/Downloads`
(or uses one already there) and installs it: the `.app` from a `.zip` or `.dmg` goes to
`/Applications`, a `.pkg` runs through `installer`, and anything else opens in Finder.
Fusion add-ins (`FUSION_ADDINS`: SendCutSend, Shaper Utilities, MapBoards Pro, Save As SVG and
Quad Remesher) install from their download in `~/Downloads` or from the copy kept in OneDrive >
Apps > Installers. A store `.pkg` runs through `installer -target CurrentUserHomeDirectory`
(no password: the packages allow only the current user's home), and Quad Remesher's zip has its
`.bundle` copied into `~/Library/Application Support/Autodesk/ApplicationPlugins`. With neither
copy, it opens the add-in's page (Autodesk's store needs your Autodesk sign-in; Exoside emails a
download link to the purchase address) and waits for the download. After installing from
`~/Downloads`, it keeps a copy in OneDrive > Apps > Installers, so the next Mac needs no store
sign-in. The step is done once the bundle is in `ApplicationPlugins` or one of the other places
Autodesk has used for add-ins (`fusion_addin_dirs`). Blender add-ons (`BLENDER_ADDONS`: Quad
Remesher's bridge) install the same way, through headless Blender (`addon_install`,
`addon_enable`, `save_userpref`); the bridge downloads its engine on first use. Quad Remesher's
license (a licenses step) is activated in its License Manager and covers 2 Macs.

Answer `x` at a step's prompt to skip it and not be asked about it again on that Mac; it stays
in the list, marked as skipped, and isn't counted as left, but the run then ends with
"Nothing left to do" and a count of skipped steps instead of "All done". `mac-setup --unskip` asks about those
again, and `mac-setup --reset` also forgets the steps confirmed by hand.

Steps that can only be confirmed by hand are remembered in `~/.local/state/mac-setup`. Multi-part
steps are split per item (each app without a cask, each license, each app export, each
escrowed secret, the browser pieces), so each gets its own tick and its own "Do it now?"
(opening the download page, the app, or the exports folder).

Tests: `make test` renders it, runs shellcheck and `tests/mac-setup.test.sh` (stub commands, no
dependencies), also under bash 3.2 in Docker (the tree is streamed into the container with `tar`, not bind-mounted, so it works from any path; Colima shares only the home folder). CI runs the same on every PR.

Things to know on a FileVault Mac:

- Installers that restart the Mac (3Dconnexion, drivers) leave it at the FileVault unlock
  screen, offline to Ninja, Tailscale and SimpleMDM until you unlock it in person. Click
  Later in the installer and restart with `sudo fdesetup authrestart`, which unlocks once.
- Claude Code may ask for access to other apps' data after each update (it runs from a
  versioned path). Deny it: nothing in this setup needs it.

On a server (`is_server`) it leaves out the workstation-only steps (FileVault, apps, licenses,
iCloud, Time Machine, the 1Password app and the like).
The Tailscale tag it expects is `tag:echo-core` on servers and
`tag:echo-admin` otherwise. Servers run the open-source `tailscaled` set up by
echo-core's playbook (decision 0006), so `mac-setup` flags the Tailscale app there instead
of installing it. The always-on servers (echo-turbine, echo-macaroni) are set up by
echo-core's Ansible, so `run_once_02-tailscale` skips them: it runs on WSL servers only,
which stay outside the Ansible inventory (an echo-core script mints their auth keys). The
hostname, no-suspend, Fedora system (`run_03`, `run_07`, `run_08`, `run_09`) and
remote-desktop scripts skip them too; their playbooks own those settings. Mac
workstations get the Tailscale app from `Brewfile.workstation` and `mac-setup`. The claude-memory timer (a launchd agent) is
for workstations too; a server's apply removes one an older apply loaded. The full runbook is
in `unstable-studios/echo-core` (`docs/devices/README.md`).

On servers, `gh` and Doppler mustn't carry your personal logins (an always-on Mac has no
FileVault): `mac-setup` flags a GitHub web login or classic token and any Doppler login
that isn't a service token, and offers to sign them out. Use a fine-grained GitHub token or a Doppler service
token scoped to what runs there, or none. On workstations, each folder in our repos (`github.com/unstable-studios` and
`github.com/mkhnsn` under the ghq root) with a `doppler.yaml` needs `doppler setup` before
`doppler run` works there. `mac-setup` finds the ones whose project or config isn't what the file
names and runs `doppler setup` in each, also through the `~/src/<repo>` links `gget` makes, since
Doppler matches the path you `cd` through. Secrets in the dotfiles come from Doppler (see
[Where secrets live](#where-secrets-live)).

## Workstation apps and macOS settings

- `Brewfile`: CLI tools for every Mac, including the `claude` CLI (`claude-code` cask). An entry
  that fails to install (a formula that became a cask, a moved tap) doesn't stop the apply:
  it's listed in the end-of-apply summary, and the rest of the setup carries on.
  `make test` (and CI) checks each entry exists in Homebrew as the type it's listed as
  (`tests/brewfile_check.py`), so a `brew` line for a cask fails in the repo first.
- PowerShell modules: on macOS, after the Brewfile installs `pwsh`, the install script adds the modules in
  `PWSH_MODULES` (`run_install-packages.sh.tmpl`) for the current user. Today that's
  `Microsoft.Graph.Authentication`, which the echo-m365 and mclean-iac tenant scripts need.
- `Brewfile.workstation`: GUI apps and fonts for workstation Macs (casks, plus App Store apps through
  `mas`; sign in to the App Store first). Installed after the base Brewfile unless
  `is_server`, with `--adopt` so apps already in `/Applications` are taken over. Apps
  without a cask, licenses and sign-ins are `mac-setup` steps.
- `dot_duti`: VS Code Insiders as the default app for dev files (JSON, YAML, Markdown,
  shell, Terraform, ...), applied with `duti`. Workstations only: servers (`is_server`)
  skip it.
- `mac-defaults`: applies Dock, Finder and system settings (among them hot corners: top right
  Notification Center, bottom right Desktop; and Spaces kept in their order), the Dock apps in order
  and the Downloads stack (`dockutil`), and the system keyboard shortcuts in `macos/symbolichotkeys.plist`
  (screenshots, Spotlight off for Raycast, input sources, ...). Runs on apply when it
  changes, on workstations only. `--check`, `--diff`, `--dock`; after changing shortcuts in System Settings,
  `mac-defaults --export-shortcuts` and commit.
- Desktop widgets: `mac-defaults` shows them on the desktop and in Stage Manager. Which
  widgets, where they sit and their settings are kept in containers macOS protects
  (per display, with personal data like Home accessories and contacts), so `mac-setup` has a
  manual step to place them (right-click the desktop > Edit Widgets).
- `3dx-sync`: SpaceMouse settings (per-app navigation in `navlib/*.user.config`, button
  assignments in `Cfg/*.xml`, per-application settings in `Applications/`) in
  `macos/3dconnexion/`. `3dx-sync export` after changing them in 3DxWare, review and commit;
  `mac-setup` imports them (`3dx-sync import`). `3DxNLServer/server.xml` (the navigation
  server's ports and IDs) stays out. 3Dconnexion Home's own setting (news on startup off) is
  in app-prefs (`com.3dconnexion.3DMouseHome`).
- Default browser: Chrome, set by `mac-setup` with `defaultbrowser` (macOS asks to confirm).
- `app-prefs`: chosen app settings (Bartender, including its hotkeys and triggers, BetterMouse, AltTab, Festivitas,
  OpenSCAD, KeyboardCleanTool) in `macos/prefs/`, allow-list only (`macos/prefs/allowlist`),
  so licenses and app state stay out of this public repo. `app-prefs export` on the Mac
  you changed them on, review and commit; `app-prefs apply` merges them in (runs on apply,
  skipping running apps; `app-prefs apply --restart`, which `mac-setup` uses, quits a running
  app that differs, applies and opens it again). `check` and `diff` list differing key names, never values. A test
  fails if a committed setting looks like a license, token or email address.
  BetterMouse is compared by content: it re-saves its maps in a new order on every launch
  and keeps one entry per mouse per connection (Bolt, Bluetooth), so a reorder or a newly
  seen connection isn't a difference, and `apply` keeps devices only this Mac has.
  AltTab's `preferencesVersion` is written only when the Mac has none (AltTab writes its own
  on every start), and any version here matches. Re-export after updating AltTab.
- `streamdeck-library`: indexes the Stream Deck library (OneDrive (Unstable Studios) > Apps >
  Stream Deck library: purchased profile packs and sideloaded plugins, kept out of this repo).
  `build` after adding or replacing a file rewrites its `library.json` (checksums and the profile
  variants in each pack); `check` verifies the files; `extract <pack> --app <app>` copies a pack's
  profile out, as a starting point for our own.
- `streamdeck-apply`: builds our own Stream Deck profiles from text specs
  (`macos/streamdeck/profiles/*.toml`: device, linked app, title style, pages of keys that send a
  hotkey or a multi action of hotkeys, in the glyphs of `macos/btt/triggers.toml`). It is a
  client of Stream Deck 8's own MCP helper, so the app must be running. `check` validates the
  specs (no app needed), `plan` prints the calls, and `streamdeck-apply` creates each profile the
  device doesn't have: one whose name exists is skipped, and `--replace` only says to delete it in
  the app first (the tool never deletes). Key backgrounds are the 144×144 PNGs in
  `macos/streamdeck/icons/` (one per `group`); they were made once with Pillow: a (14, 14, 16)
  square with a rounded (24, 24, 28) tile and a rounded accent bar (x 28 to 115, y 18 to 24, radius 3) near the top in a
  muted color per group (the hardware is easier on the eyes dark). `STREAMDECK_MCP` overrides the helper's path.
  Design and how to add a profile: [docs/streamdeck.md](docs/streamdeck.md). On a new Mac, run
  `streamdeck-apply` once `mac-setup` has Stream Deck 8 installed.
- PrusaSlicer user presets (filament, print) are plain dotfiles under
  `Library/Application Support/PrusaSlicer`; after changing one, `chezmoi re-add` it.
- Kept private, through each app's own export saved to OneDrive (Unstable Studios) > Apps >
  Mac app exports: Stream Deck profiles, BetterDisplay settings, HueForge's configuration, Bartender's layout (Settings › Advanced › Export Configuration, to Mac app exports › Bartender; import it before app-prefs runs, since import replaces Bartender's settings too; app-prefs carries its plain settings, hotkeys and triggers) and Claude Code's prompt history (`claude-sync export` on the old Mac before wiping it; mac-setup runs `claude-sync import`). Claude Code's memories sync on their own through a private repo (`claude-memory`, docs/claude-memory-sync.md). `mac-setup` checks OneDrive is signed in first and reminds you to restore them.

When workstation apps fail to install, the end-of-apply summary lists each one with its cause and the
command that fixes it. Apps that are already installed in a way Homebrew can't take over (an installer
that updates itself, like OneDrive or Fusion, or a newer copy) are skipped on that Mac and still installed on
the others. Run `brew-why` any time for the same list (`brew-why <cask>` for one app).

## Keyboard shortcuts

`macos/shortcuts.toml` lists every keyboard shortcut once, with the app that owns it. `shortcut-check`
(also in `make test` and CI) reads the bindings the dotfiles manage — macOS system shortcuts
(`macos/symbolichotkeys.plist`), the BTT preset, AltTab's settings — and fails on a **conflict**
(two owners on the same keys), an **undeclared** binding, or a **stale** entry. Raycast's settings
are encrypted, so its hotkeys are entered by hand (`source = "manual"`) and only checked for
conflicts, as are app settings changed by hand (Zoom's video shortcut). `shortcut-check --list` prints the whole map.

Each job has one owner, picked as the best tool for it; an app can own several jobs, and the
same feature in other apps is turned off (BTT's clipboard manager is pinned off, for example).
Owners now: window management BTT (drag-to-snap, the ⌃⌥ keys, ⌃⌥⌘ move and ⌃⇧⌘ resize), the
Caps Lock Hyper key and Hyper+key shortcuts BTT,
app switching AltTab (⌘Tab), menu bar Bartender, launcher, clipboard history (⇧⌘V) and link
cleaning Raycast (Link Cleaner, on demand: BTT cleans links only inside its clipboard manager, which
is off). After changing a shortcut in an
app, export it (`btt-sync export`, `app-prefs export`), update the registry, and run
`shortcut-check`. The keys of BTT named triggers are listed in `macos/btt/triggers.toml`
instead (below), and `shortcut-check` reads them from there.

### Shortcut sheets

<https://mkhnsn.github.io/dotfiles/> has a page of shortcuts per app, grouped by task, to keep
open beside the app. **Hyper+G** opens the page for the app in front in its own window; after that it stays
on that page until you pick another. `sheets open fusion` or `sheets open kicad-pcb#route` opens
one by name.

- **On the page**: search, "Essentials only", and a keyboard picture (point at a key for
  everything it does, click to keep the list open). Clicking a section's name copies a link to
  it; the address at the bottom copies a link to the page. A page you have visited works offline.
- **The list** is `shortcuts/<app>.toml`, one file per app: its sections, and each shortcut's
  keys, action and optional `label` (for the keyboard picture), `essential`, `hint` and `when`.
  `sheets --help` describes every field. Take keys from the app or its official documentation and
  note the version in `checked`.
- **Mac** has no file: its page is built from the triggers and `macos/shortcuts.toml`. Shell
  takes its aliases from `dot_config/shell/aliases.zsh`.
- `sheets check` (in CI) fails on an invalid file, a key listed twice, or a label too long for its key. It warns when a
  Mac-wide shortcut takes an app's key, and the page says so on that row.
- `sheets build [folder]` writes the site. Merging to `main` publishes it (`.github/workflows/sheets.yml`).

The pages are public, like this repo: no client names or tasks.

## BetterTouchTool

BTT is installed from [folivora.ai](https://folivora.ai), not Homebrew (BTT warns about
Homebrew installs: `brew upgrade` replaces the app under its own updater). Its Default preset,
with general settings, lives in `macos/btt/Default.bttpreset` and isn't deployed by chezmoi:

- `btt-sync import` on a new Mac, after installing BTT
- `btt-sync export` after changing triggers, then review and commit the diff. Export sorts the
  preset, drops machine state (launch counts, lid state) and keeps the pinned settings in
  `btt-sync`: no Imgur uploads, no usage logging, BTT off the Stream Deck (Elgato's app
  owns it; its keys call BTT actions), and BTT's clipboard manager and link cleaning off
  (Raycast's jobs). Export also drops per-trigger update times, which change on every import.
  A test checks the committed preset.

`mac-setup` compares BTT's global keyboard shortcuts and move/resize modifier keys with the
preset's, so it asks for a re-import when they differ after an earlier import. If BTT then lists two
presets named Default, delete the older one.

Caps Lock is the Hyper key (⌃⌥⇧⌘) on every keyboard, set in the preset; holding it alone for
0.65 s and releasing toggles Caps Lock. Hyper+key shortcuts belong to BTT (see
`macos/shortcuts.toml`), except Hyper+B and Hyper+/, which are Bartender's (carried by app-prefs and checked by
mac-setup's `bartender_keys` step). BTT only sees Caps Lock while System Settings › Keyboard ›
Modifier Keys leaves it as Caps Lock; mac-setup's `capslock` step names any connected keyboard
set otherwise there. It reads that setting, not `hidutil`'s live key mapping: BTT's Hyper key sets
Caps Lock to No Action on every keyboard itself, so `hidutil` shows the same remap either way.

### Named triggers

Every action the controls run (mic mute, Keep Awake, …) is a BTT named
trigger defined once in `macos/btt/triggers.toml`: its name, what it does, a one-line hint, the
command in `~/.local/bin` (or BTT action) it runs, its keys, and the other surfaces that fire it
(Stream Deck, Q6 knob, mouse, touch, iPad). A key, a Stream Deck button and a gesture then all
run the same thing.

- `btt-sync generate` (`trigger-check --write`) writes the named triggers and their key bindings
  into the preset; `btt-sync import` loads it and refuses while the preset is out of date. The
  generator owns the preset's named triggers and the keys that fire them; edit those in
  `triggers.toml`, not in BTT (one made in BTT is reported, and dropped on the next generate). It
  keeps what BTT adds on export and the order BTT gives triggers, so an export stays clean, even
  with other triggers added in BTT.
- `trigger <name> [source]` fires one from a script or the Stream Deck. Every firing, keys
  included, is logged to `~/.local/state/triggers.log` with its source; past 256 KB it's trimmed
  to the last 1000 lines. A Stream Deck button that sends a shortcut (the Mic key's ⌃⌥⌘M) logs
  as `key`; one that runs `trigger <name> streamdeck` logs as `streamdeck`.
- `trigger-check` (in `make test` and CI) fails when an entry is invalid, a Hyper key is taken
  elsewhere or in `macos/shortcuts.toml`, the preset is stale, or a trigger can't be reached in
  every setup (docked with the
  lid closed, docked with the lid open, laptop only). The keyboard is the one surface in all three,
  so every trigger has a Hyper key.

A trigger with `apps` is generated into those apps' sections in BTT: its keys work only there,
so Hyper+V can be the camera in each call app.

Now: Hyper+M mic mute (also ⌃⌥⌘M, the Stream Deck's Mic key), Hyper+V
camera in Zoom, Teams and Chrome for Meet (also F13 on the Q6 Max, and ⌃⌥⌘V, the Stream Deck's
Camera key; each sends that app's own video shortcut), Hyper+K Keep Awake (`keep-awake`,
caffeinate until pressed again), Hyper+H the cheat sheet (also F19), Hyper+G the shortcut
sheet for the app in front (see [Shortcut sheets](#shortcut-sheets)), and the window
keys below. The Q6 Max's F14 and F15 stay macOS's display brightness; F17 and F18 stay unbound, because
turning its knob fires them in BTT. `trigger-check --list`
prints them.

Windows (the window in front; the ⌃⌥ keys are the ones Raycast used, which the Stream Deck's
window buttons send):

| Hyper | Also | Window |
|---|---|---|
| ← / → | ⌃⌥← / ⌃⌥→ | Left half / right half |
| ↩ | ⌃⌥↩ | Maximize |
| 1 / 2 / 3 | ⌃⌥D / F / G | Left / center / right third |
| 4 / 5 | ⌃⌥E / T | Left / right two thirds |
| ↑ | ⌃⌥⇧↩ | Full height, same width |
| ↓ | | Center, same size |
| [ / ] | ⌃⌥⇧← / ⌃⌥⇧→ | One desktop left / right |
| N | F16 | Next display |

### Layouts

Arrange a desktop's windows by hand, then save it under a name and put it back later. Nothing is
defined in a file. `layout` (`~/.local/bin`):

| Hyper | Command | What it does |
|---|---|---|
| S | `layout save [name]` | Saves where every window on this desktop is (asks for a name without one) |
| L | `layout pick` | Lists the saved layouts; the one you choose is restored |
| | `layout restore <name>` | Restores one: its name in any case, or a unique start of it |
| | `layout list`, `layout rm <name>` | Lists them, forgets one |

- **Per setup**: docked with the lid open, docked with it closed, and the laptop alone each have
  their own layouts, since positions differ. The setup is read from the displays, as `hints` does.
- **Restore**: launches a saved app that isn't running (only those: a running app whose windows
  are on another desktop is left alone) and waits up to 10 s for its windows. An app's windows
  are matched by title first, then in order. Windows it can't find, and apps that won't open, are
  listed as skipped; windows the layout doesn't know about stay where they are. From Hyper+S and
  Hyper+L, results and errors (like missing Accessibility access) show as notifications.
- **Displays**: each window is saved relative to its display (by UUID), so rearranging displays
  doesn't break a layout. A window whose display is gone goes to the main display, kept inside it.
- **Limits**: the current desktop only (no moving windows between desktops); full-screen and
  minimized windows are skipped. It works through System Events, so whatever runs it (BTT, a
  terminal) needs Accessibility access. Saved in `~/.local/state/layouts.json`.

### Hints

The controls teach themselves from the same file: each trigger's `hint` is one line naming its
Hyper key.

- **Cheat sheet**: Hyper+H opens a panel with a row per trigger (its key, what it does, the other
  surfaces that fire it); clicking a row runs it (logged as `menu`). A trigger with `apps` has a
  row only while one of those apps is in front (`hints app` shows and hides it, and the panel
  sizes to its rows). Rows sit under a header per `group` (Calls, Mac, Windows) and start with
  the trigger's `icon`, an SF Symbol; a group whose rows are all app rows shows its header with
  them. BTT draws each symbol at its own width with the text straight after it, so every icon is
  centered in a box as wide as the widest, indented under the headers' text, and the row text
  starts just after the box; the widths
  are in `macos/btt/symbols.toml`, written by `trigger-check --measure` on a Mac (run it after
  giving a trigger a new icon). The last rows are Next hint
  and Mute these hints. `trigger-check` generates it, a BTT floating menu named "Hints". BTT keeps
  an existing row's place, so when a row is added or moved, it and the rows after it are
  generated as new rows and land in order.
- **Hint of the day**: the first time each day you switch to any app, a notification titled
  "Hint" shows one general hint (a trigger without `apps`). The first switch to an app that a
  trigger lists in `apps` brings one hint for that app. Unseen hints come first, then the least
  shown; a trigger fired 3 times, from anywhere including the cheat sheet
  (`~/.local/state/triggers.log`), isn't hinted again (until the log is trimmed). BTT closes
  each hint after 4 seconds, while its banner is still up, so none pile up in Notification Center.
  Focus and Do Not Disturb silence them like any notification.
- **More than triggers**: hints also come from the shortcut registry (`macos/shortcuts.toml`:
  every entry but the stock macOS and app-menu ones; `hint = false` leaves one out) and
  from the [shortcut sheets](#shortcut-sheets): every shortcut marked `essential` or given a
  `hint`, and the shell aliases, shown in the apps its file lists. In each scope (general,
  or an app) the sources take turns, so one doesn't crowd out the rest.
  Their use can't be measured, so each of these stops after it has been shown 3 times.
  An invalid app file gives no hints until it's fixed (`sheets check` says what's wrong), and the
  others carry on. `hints status` counts each source. The cheat sheet
  stays triggers only.
- **Setups**: docked with the lid closed, docked with the lid open, or laptop only, read from the
  online displays, sleeping and mirrored ones included (an external one means docked; the
  built-in one awake means the lid is open; no displays at all is left alone). BTT runs
  `hints setup` when a screen connects or disconnects and when the lid opens or closes; `hints app`
  keeps the rows current after a dock with no event or a BTT restart. The cheat sheet's rows then name only the
  surfaces this setup has (no Stream Deck on the laptop), and so do the hints. The first 3 times
  in each setup a hint says what works there (`hints mute setup` stops those); the first run on a
  Mac only notes where it is.
- `btt-sync import` resets the rows to the preset's, so it runs `hints refresh` afterwards.
- `hints next` shows one now; `hints mute` stops the kind of hint shown last today (an app's, or
  `general` or `setup`), or else the app in front's, `hints unmute <bundle-id|general|setup>`
  brings it back; `hints off` / `hints on` for all of
  them (the cheat sheet stays); `hints status`. State: `~/.local/state/hints.json`.
- Raycast's **Search Triggers** (`triggers [words]`, a script command in `~/.local/bin`) lists
  the triggers matching every word, with their keys, other surfaces and hints.
- BTT runs `hints app` when the app in front changes; it needs Python 3.11 (Homebrew's: BTT's PATH
  finds macOS's 3.9, so `hints` switches to `/opt/homebrew/bin/python3`).

The Stream Deck camera key sends ⌃⇧⌘V to Zoom, so on a new Mac set Zoom › Settings › Keyboard
Shortcuts › Start/Stop Video to ⌃⇧⌘V (Zoom's default ⇧⌘V is Raycast's Clipboard History).
`mac-setup` asks for it.

BTT's MCP server (port 64832, turned on in BTT's settings) lets Claude Code read and change
triggers; `mac-setup` checks it's on.

VCarve Pro runs in a Parallels Windows VM (`vWindows 11`; `VCARVE_VM` overrides it). Its MCP
bridge (`McpBridge.exe`, which VCarve installs under `%LOCALAPPDATA%\Vectric\Mcp`) speaks stdio,
so `~/.local/bin/vcarve-mcp` runs it in the VM with `prlctl exec --current-user` and Claude Code
talks to it as the `Vectric-VCarve-Pro` server. The bridge is a console program and would open a
terminal window on the Windows desktop for every session, so the wrapper starts it through a small
launcher without one, which it builds in the VM on first use (`C:\Program Files\vcarve-mcp`; needs
Windows 11 24H2, older versions still show the window). mac-setup's `vcarve_mcp` step shows only on a
Mac whose Parallels has that VM; it stores the token (see [Doppler](#doppler)) and registers the
server, carrying `VCARVE_VM` into the registration. VCarve must be open with its AI integration
on; the wrapper resumes a paused VM but doesn't boot a stopped or restore a suspended one.
VCarve serves 4 bridges at a time, and a 5th hangs on every request after `initialize`, so the
wrapper refuses to start one at the limit. A bridge whose `prlctl exec` was killed keeps running in
the VM and holds a slot; each bridge is tagged with its Mac-side owner, and the wrapper ends tagged
bridges whose owner is gone before it starts a new one. Put the token from VCarve's MCP setup screen in Doppler with
`doppler secrets set VCARVE_MCP_TOKEN -p dotfiles -c base`; it is passed to the bridge on its
command line, the only way the bridge takes it. The post processors and other VCarve files are in
unstable-studios/vectric-config.

This repo is public: keep secrets out of BTT triggers.

## SidePulse lights

The SidePulse Pro in the SD card slot shows what Claude Code sessions on this Mac are doing,
through [sidepulse-swift](https://github.com/khromov/sidepulse-swift). `mac-setup` installs it when
a SidePulse is plugged in; the app updates itself. Its Claude Code hooks are in
`dot_claude/modify_settings.json`, not added by the app, because an apply replaces all hooks.

- `pulse run <command>` shows a long command too: working, then a green flash, or red if it failed. It
  exits with the command's status. Ctrl-C clears it. Aliases and shell functions don't work, only
  programs. `--name` sets what the menu shows; without it that's the program and its first plain
  argument, since the app keeps a log.
- The lights show one state for everything: failed, then waiting for you, then working, then
  done. A command that succeeds flashes green for three seconds over any of them; the green stays,
  for up to 20 minutes, only when nothing else is working.
- Red from a failed command (double blink; waiting is solid) hides what agents are doing. It clears
  after a minute, or sooner with `pulse clear` or the next `pulse run`.
- **Swapping SD cards**: turn off Eject Prevention in SidePulse's settings first. While it's on, no
  card in the built-in reader can be ejected.
- The app's log (`~/Library/Application Support/SidePulse/logs`) keeps prompt text, on this Mac only.

## Raycast

Raycast's settings live in an encrypted database, so the dotfiles don't hold them. Instead:

- **Cloud Sync** (Pro) carries quicklinks, snippets, extensions (turned on per Mac), AI
  commands, MCP servers and hotkeys between Macs. A new Mac can reset some hotkeys when it first joins: check them
  against `shortcut-check --list`.
- **Weekly exports** (Settings › Advanced › Export, set on each Mac) go to OneDrive › Apps ›
  Mac app exports › Raycast › <computer name>, last 5 kept. The `.rayconfig` is encrypted; its passphrase is in 1Password. Import
  Settings & Data restores it, category by category.
- **Per-Mac settings** don't sync and are set by hand: Script Folders (`~/.local/bin`, whose
  scripts carry Raycast headers), MCP Server › Connect App › Claude Code with Store off under
  Shared Extensions, and per-extension choices: duplicate and Parallels apps unticked in
  Extensions › Applications (KiCad's inner tools, the second Feedback Assistant, 3Dconnexion's
  helpers), Auto Quit after 15 minutes for Photoshop, Illustrator and Lightroom, Fantastical as
  Calendar's default application, the Safari extension off, Home Assistant limited to Lights, Scenes,
  Scripts, Assist and Ask Home Assistant, Tailscale's menu bar and Raycast Notes off (Rabbithole
  holds notes), and the Rabbithole MCP server if Cloud Sync didn't bring it. Raycast's MCP server
  can change most of these by ID, so Claude Code can do the toggles, but not Calendar's default
  application or installing an MCP server.

`mac-setup` walks through all three.

## Where secrets live

| Secret | Lives in | Read by |
|---|---|---|
| Machine secrets: ntfy (`NTFY_USER_KEY`, `NTFY_API_TOKEN`), Home Assistant (`HA_MCP_TOKEN`, `HA_CLAUDE_WEBHOOK`), Cloudflare read-only (`CF_MCP_TOKEN`), VCarve Pro's MCP bridge (`VCARVE_MCP_TOKEN`, only on the Mac with the VCarve VM), the Unstable Studios Claude sessions GitHub App (`CLAUDE_GH_CLIENT_ID`, `CLAUDE_GH_APP_KEY`, its private key) | Doppler, project `dotfiles`: config `base` (all seven) for the Macs, echo-turbine and echo-macaroni; config `wsl` (its own environment, the ntfy pair only) for WSL boxes. Access per machine: [below](#doppler) | `chezmoi apply` (`~/.ntfy.yml`), `ha-mcp --store-token`, `vcarve-mcp --store-token` and mac-setup (copied to the Keychain or `~/.config/claude-ha`), the `unst` plugin's `cf-mcp-headers`, `claude-gh` (each time its hourly token runs out) |
| Human secrets: SSH keys (agent), git commit signing, logins | 1Password (the app and its SSH agent) | ssh, `git-ssh`, `ssh-sign`, you |
| Per-machine fallback key `~/.ssh/id_ed25519_remote` | On disk, one per machine | `git-ssh` and `ssh-sign` away from the desk (below) |
| JFrog credentials (`dev_openshift` machines only, until #204) | 1Password, `Automation` vault | `dot_config/private_jfrog-env.tmpl` |

Nothing in `chezmoi apply` needs 1Password except that JFrog template; every other secret a
template or helper reads comes from Doppler. `docs/keys.md` lists the SSH keys.

**A new machine's Doppler access.** `doppler login` on a workstation (you're there to approve
it in the browser). A headless box (a server, a WSL box) gets a read-only service token scoped
to its config instead, never your login (`mac-setup` flags a personal login on a server Mac):
create one in Doppler for `dotfiles/base` (`dotfiles/wsl` on WSL) and save it for the home
folder, with a leading space so it stays out of shell history:

```bash
 doppler configure set token <dp.st.token> --scope ~    # WSL: --scope /
```

Piping it in (` echo 'dp.st....' | doppler configure set token --scope ~`) also keeps it out of
the process list ([Doppler service tokens](https://docs.doppler.com/docs/service-tokens)).
`chezmoi init` picks the config (`wsl` on WSL, `base` elsewhere; `DOTFILES_DOPPLER_CONFIG`
overrides), and templates read with `doppler` from the home folder, so a token scoped to `~`
(or `/`) applies.

**Away from the desk.** Where nobody can approve a 1Password prompt, the human-secret paths
degrade instead of hanging: `away_from_desk` (`dot_config/git/away-from-desk.sh`) is true in
Claude Code (`CLAUDECODE`, Remote Control included), in ssh and mosh logins (`SSH_CONNECTION`
or `SSH_CLIENT`; inside tmux also the session's `SSH_CONNECTION`, which tmux sets on each
attach, so a pane opened at the desk counts once attached over mosh) and in launchd jobs
(`XPC_SERVICE_NAME` is the job's label; terminals and apps have `0` or `application.*`).
There, `ssh-sign` signs commits with `~/.ssh/id_ed25519_remote` (only `-Y sign`; verifying is
untouched) and `git-ssh` authenticates with it (`IdentityAgent=none`, so 1Password is never
asked). A missing 1Password agent socket counts as away too: for `ssh-sign` on every OS, for
`git-ssh` on macOS only (Linux uses other agents). Without the fallback key both pass through
to 1Password. Machine secrets don't wait on an approval prompt: Doppler reads with its saved
login or token, and the MCP tokens are read from the Keychain. In account mode an apply over
SSH skips the JFrog file (left as it is) instead of failing on `op`. Known gap: a pane opened
at the desk still counts as the desk over a mosh session that attached before the last local
attach (tmux updates its environment only on attach); detach and re-attach.
`tests/away-from-desk.test.sh` covers the cases.

## Doppler

The machine secrets templates read come from Doppler, project `dotfiles`, through chezmoi's
[`doppler`](https://www.chezmoi.io/reference/templates/doppler-functions/doppler/) function:
one `doppler secrets download` per apply, run from the home folder. Today that's `~/.ntfy.yml`
(`NTFY_USER_KEY`, `NTFY_API_TOKEN`).

- The config comes from the chezmoi data `doppler_config`: `chezmoi init` sets `wsl` on WSL
  and `base` elsewhere (seed it with `DOTFILES_DOPPLER_CONFIG`). `base` holds every secret;
  `wsl`, for the Enfuse laptop, only the ntfy keys.
- Access, per machine (a login for Macs Mike sits at, a read-only service token for everything
  headless):

  | Machine | Config | Doppler access |
  |---|---|---|
  | Workstation Macs | `base` | Mike's `doppler login` (the CLI) |
  | echo-turbine | `base` | read-only service token `echo-turbine-dotfiles`, scope `~` |
  | echo-macaroni (the `service` user) | `base` | read-only service token, scope `~` |
  | The WSL laptop | `wsl` (its own environment, ntfy keys only) | read-only service token, scope `/` |

  See [Where secrets live](#where-secrets-live) for how a new machine gets its token.
- A file is skipped, not failed, on a lite setup, before the Doppler CLI is installed (the
  end-of-apply summary then says to apply again), or where the machine's config doesn't hold
  its keys (`.chezmoitemplates/doppler-keys` lists which config holds which).
- With the CLI there but not signed in or offline, the apply stops within seconds with what to run.

The Home Assistant secrets for Claude Code come from the same project, read with
`doppler secrets get --plain -p dotfiles -c <config>` from the home folder:

- `ha-mcp --store-token` (mac-setup's `ha_mcp` step) copies `HA_MCP_TOKEN` to the Keychain,
  where `ha-mcp` reads it when the MCP server starts, so starting it needs neither Doppler
  nor the network.
- mac-setup's `claude_ha` step writes the session hooks' webhook URL from `HA_CLAUDE_WEBHOOK`
  to `~/.config/claude-ha/webhook-url` (0600).
- `vcarve-mcp --store-token` (mac-setup's `vcarve_mcp` step) copies `VCARVE_MCP_TOKEN` to the
  Keychain the same way. It isn't in `.chezmoitemplates/doppler-keys`: no rendered file needs
  it, and only the Mac with the VCarve VM has it.

Both fail at once with what to run when Doppler isn't signed in. `claude-gh` reads the
GitHub App's `CLAUDE_GH_CLIENT_ID` and `CLAUDE_GH_APP_KEY` the same way when it needs a new
token ([Claude Code sessions on GitHub](#claude-code-sessions-on-github)). The Cloudflare token's
`cf-mcp-headers --store-token` is in the `unst` plugin (unstable-studios/claude-plugins).

## 1Password Integration

1Password keeps the human secrets: the app, the SSH agent (`IdentityAgent`, `SSH_AUTH_SOCK`)
and git commit signing. Machine secrets are in Doppler, so `chezmoi apply` and the MCP helpers
don't need 1Password. Away from the desk (ssh or mosh into a Mac, Claude Code and Remote
Control sessions, launchd jobs, no agent socket) `git-ssh` and `ssh-sign` use
`~/.ssh/id_ed25519_remote` instead of waiting on an unlock prompt (`dot_config/git/away-from-desk.sh`,
`tests/away-from-desk.test.sh`); `doctor.sh` checks the key and that no template reads `op`.

For non‑interactive environments (e.g. CI or Codespaces), secrets are optional and not required for a successful apply.

---

## Devcontainers & Codespaces

Devcontainers and GitHub Codespaces rely on:

- GitHub’s native dotfiles integration
- Automatic invocation of supported bootstrap files (`install.sh`, `bootstrap.sh`, etc.)

No duplicate initialization logic is required.

---

For detailed behavior, consult the chezmoi documentation or inspect `install.sh`.
