#!/bin/bash
# .chezmoiignore.tmpl: files read from a secret manager are skipped when secrets can't be
# read; authorized_keys, a committed list, isn't.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
# SSH=1 in the environment of a call simulates an SSH session.
render() { env -u OP_SERVICE_ACCOUNT_TOKEN -u SSH_CONNECTION ${SSH:+SSH_CONNECTION=x} chezmoi execute-template --source "$ROOT" --override-data "$1" < "$ROOT/.chezmoiignore.tmpl"; }
expect() { # data, path, want (ignored|kept)
  local got=kept
  render "$1" | grep -qxF "$2" && got=ignored
  if [ "$got" = "$3" ]; then echo "ok   $2 $3 with $1"; else echo "FAIL $2: $got, want $3, with $1"; FAIL=1; fi
}
# authorized_keys is a Mac file (Linux hosts get theirs from cloud-init or a playbook prerequisite, not chezmoi), so
# these pin os=darwin:
# then only the full_setup rule decides, on Linux CI too.
expect '{"chezmoi":{"os":"darwin"},"full_setup":false,"op_mode":"account"}' .ssh/authorized_keys ignored
expect '{"chezmoi":{"os":"darwin"},"full_setup":true,"op_mode":"account"}' .ssh/authorized_keys kept
# A committed list, no secret manager: on a Mac it's kept with no 1Password token and over SSH.
expect '{"chezmoi":{"os":"darwin"},"full_setup":true,"op_mode":"service"}' .ssh/authorized_keys kept
SSH=1 expect '{"chezmoi":{"os":"darwin"},"full_setup":true,"op_mode":"account"}' .ssh/authorized_keys kept
expect '{"full_setup":false,"op_mode":"account"}' .ntfy.yml ignored
expect '{"full_setup":true,"op_mode":"account","is_server":true}'  .duti ignored
expect '{"full_setup":true,"op_mode":"account","is_server":false}' .duti kept
# The claude-memory timer is for workstations (dotfiles#195).
P=Library/LaunchAgents/com.unstablestudios.claude-memory.plist
expect '{"chezmoi":{"os":"darwin"},"full_setup":true,"op_mode":"account","is_server":true}'  "$P" ignored
expect '{"chezmoi":{"os":"darwin"},"full_setup":true,"op_mode":"account","is_server":false}' "$P" kept
exit "$FAIL"
