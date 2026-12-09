# Keys

Which key does what, and where each one lives. No private keys are in this repo.

## Where secrets live

- **Machine secrets** (what templates and helpers read without a person): Doppler, project
  `dotfiles`. Config `base` holds all of them (`NTFY_USER_KEY`, `NTFY_API_TOKEN`,
  `HA_MCP_TOKEN`, `HA_CLAUDE_WEBHOOK`, `CF_MCP_TOKEN`, and the Unstable Studios Claude sessions
  GitHub App's `CLAUDE_GH_CLIENT_ID` and private key `CLAUDE_GH_APP_KEY`) for the Macs, echo-turbine and
  echo-macaroni; config `wsl` holds only the ntfy pair, for WSL boxes. Which config holds which
  keys: `.chezmoitemplates/doppler-keys`.
- **Human secrets** (the SSH agent and the keys below, git commit signing, logins): 1Password,
  the app. The only template that still reads 1Password is the JFrog one on `dev_openshift`
  machines (`Automation` vault, until #204).
- **Doppler access on a new machine**: workstation Macs use Mike's `doppler login`.
  echo-turbine and echo-macaroni (the `service` user) each get a read-only service token for
  `dotfiles/base` (echo-turbine's is named `echo-turbine-dotfiles`); a WSL box gets one for
  `wsl`, its own Doppler environment with the ntfy pair only. Save the token for the home
  folder: `doppler configure set token <token> --scope ~` (`--scope /` on WSL; start the line
  with a space to keep it out of history). Never your own login on a server.
- **Away from the desk**: the fallback key below stands in for 1Password (see the end of SSH
  keys); machine secrets never need the desk. README, "Where secrets live", has the details.

## SSH keys

| Key | Lives in | Used for |
|---|---|---|
| Github (mkhnsn) | 1Password (SSH agent) | Signing commits; GitHub auth for SSH remotes (repos use HTTPS through `gh`, so this is rarely used) |
| Echo-Net Admin SSH Key | 1Password (SSH agent) | SSH into the Macs and servers. Macs get it in `authorized_keys` from the public keys committed in `private_dot_ssh/private_authorized_keys.tmpl`; the Pis get it from cloud-init at provisioning (`echo-provision`). |
| DigitalOcean SSH Key | 1Password (SSH agent) | The DigitalOcean droplet; 1Password writes its `Match` block to `~/.ssh/1Password/config` |
| `~/.ssh/id_ed25519_remote` | On disk, one per machine | Fallback for signing (and SSH remotes) when 1Password can't ask for approval: Claude Code sessions and SSH logins |
| `~/.ssh/claude-memory` (echo-turbine) | On disk, echo-turbine only | Deploy key (read-write) for the private `mkhnsn/claude-memory` repo, set as that clone's `core.sshCommand` (`docs/claude-memory-sync.md`). echo-core's `echo-turbine-claude-memory.yml` playbook makes it if missing. The Macs use HTTPS through `gh` instead. |
| Blink Shell keys | Blink on the iPad and iPhone | SSH into the Macs (Blink can't use 1Password); listed in the same committed `authorized_keys`. Replacing a device: `docs/blink.md` |

To let another key into the Macs, add its public key (with a comment) to
`private_dot_ssh/private_authorized_keys.tmpl` and apply; `tests/authorized-keys.test.sh` checks each
line is a public key.

echo-turbine's `service` key is a prerequisite of the echo-core playbooks; Ansible doesn't write `authorized_keys`.

`~/.ssh/config` sends every host to the 1Password agent. `~/.config/git/git-ssh` (git's
`core.sshCommand`) and `~/.config/git/ssh-sign` (`gpg.ssh.program`) switch to the
fallback key when `~/.config/git/away-from-desk.sh` says nobody can approve a 1Password
prompt: `CLAUDECODE` (Claude Code, Remote Control), `SSH_CONNECTION` or `SSH_CLIENT` (ssh,
mosh; inside tmux also the session's `SSH_CONNECTION` from `tmux show-environment`, which
tmux sets on each attach, so a pane opened at the desk counts as away once attached over mosh;
tmux can only add "away", never remove it), a launchd job (`XPC_SERVICE_NAME` is the job's label), or no 1Password agent socket (`ssh-sign` on any OS, `git-ssh` only on macOS).
Both need the fallback key to exist; without it they pass through to 1Password. `ssh-sign`
rewrites only `-Y sign` calls, so verification (`git log --show-signature`) is unchanged.
Known gap: a pane opened at the desk still counts as the desk over a mosh session that
attached before the last local attach (tmux updates its environment only on attach); detach
and re-attach. `tests/away-from-desk.test.sh` covers each case.

## Commit signing

- Commits are signed with SSH keys (`gpg.format = ssh`), never GPG. GnuPG is on the Macs
  only as a Homebrew dependency (poppler); there are no GPG keys.
- `user.signingkey` is the Github (mkhnsn) public key, so local commits go through
  1Password. Claude Code and SSH sessions sign with the machine's fallback key.
- GitHub's signing-key list is the source of truth. `~/.config/git/allowed_signers` is
  rebuilt from it on each `chezmoi apply` (`dot_config/git/modify_allowed_signers`, using
  the public `users/mkhnsn/ssh_signing_keys` API), so `git log --show-signature` trusts
  exactly what GitHub does.
- A new machine generates its fallback key once (`run_once_11-remote-signing-key`). The
  end-of-apply summary reminds you to add it to GitHub as a signing key and as an
  authentication key (git over SSH uses it in Claude Code and SSH sessions) until each is there.

## Retiring a machine

Remove its fallback key from GitHub (Settings > SSH and GPG keys, both the signing and the
authentication lists), then `chezmoi apply` on the other machines to drop it from
`allowed_signers`. Listing or deleting keys with `gh` needs these extra scopes:

```bash
gh auth refresh -h github.com -s admin:public_key,admin:ssh_signing_key
```
