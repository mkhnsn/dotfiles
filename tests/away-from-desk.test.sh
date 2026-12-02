#!/bin/bash
# git-ssh and ssh-sign use the on-disk fallback key wherever 1Password can't ask for
# approval (Claude Code, ssh or mosh logins, launchd jobs, no agent) and 1Password at the desk.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GITDIR="$ROOT/dot_config/git"
T="$(mktemp -d /tmp/away.XXXXXX)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }

# The scripts as chezmoi deploys them (git-ssh and ssh-sign are executable_*).
mkdir -p "$T/deploy" "$T/bin" "$T/home/.ssh" "$T/home/Library/Group Containers/2BUA8C4S2C.com.1password/t"
cp "$GITDIR/away-from-desk.sh" "$T/deploy/away-from-desk.sh"
cp "$GITDIR/executable_git-ssh" "$T/deploy/git-ssh"
cp "$GITDIR/executable_ssh-sign" "$T/deploy/ssh-sign"
chmod +x "$T/deploy/git-ssh" "$T/deploy/ssh-sign"
# Stubs that print what they were called with.
for c in ssh ssh-keygen; do
  printf '#!/bin/sh\necho "%s $*"\n' "$c" > "$T/bin/$c"; chmod +x "$T/bin/$c"
done
: > "$T/home/.ssh/id_ed25519_remote"
SOCK="$T/home/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
# A real unix socket (the scripts test -S); bound from its own directory to stay under the path limit.
python3 -I - "$SOCK" <<'P'
import os, socket, sys
d, f = os.path.split(sys.argv[1]); os.chdir(d)
s = socket.socket(socket.AF_UNIX); s.bind(f)
P
[ -S "$SOCK" ] || { echo "could not make a socket"; exit 2; }

# run <env assignments...> -- <script> <args...>: output of the script under a clean environment.
run() {
  local envs=() a
  while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
  a="$1"; shift
  env -u CLAUDECODE -u SSH_CONNECTION -u SSH_CLIENT -u XPC_SERVICE_NAME -u SSH_AUTH_SOCK \
    PATH="$T/bin:/usr/bin:/bin${BASH:+:${BASH%/*}}" HOME="$T/home" ${envs[@]+"${envs[@]}"} "$T/deploy/$a" "$@" 2>&1
}
expect() { # name, output, want (fallback|agent)
  case "$3:$2" in
    fallback:*"-i $T/home/.ssh/id_ed25519_remote"*"IdentityAgent=none"*) ok "$1: fallback key" ;;
    fallback:*"-f $T/home/.ssh/id_ed25519_remote"*) ok "$1: fallback key" ;;
    agent:*id_ed25519_remote*) bad "$1: used the fallback key: $2" ;;
    agent:ssh*) ok "$1: 1Password (plain call)" ;;
    *) bad "$1: expected $3, got: $2" ;;
  esac
}

for who in git-ssh ssh-sign; do
  if [ "$who" = git-ssh ]; then args=(host cmd); else args=(-Y sign -n git -f "$T/pub" -U /tmp/buf); fi
  expect "$who at the desk" "$(run -- "$who" "${args[@]}")" agent
  expect "$who in Claude Code" "$(run CLAUDECODE=1 -- "$who" "${args[@]}")" fallback
  expect "$who over ssh" "$(run SSH_CONNECTION="1.2.3.4 1 5.6.7.8 22" -- "$who" "${args[@]}")" fallback
  expect "$who over mosh (SSH_CLIENT)" "$(run SSH_CLIENT="1.2.3.4 1 22" -- "$who" "${args[@]}")" fallback
  expect "$who from a launchd job" "$(run XPC_SERVICE_NAME=com.unstablestudios.claude-memory -- "$who" "${args[@]}")" fallback
  expect "$who from a terminal (XPC 0)" "$(run XPC_SERVICE_NAME=0 -- "$who" "${args[@]}")" agent
  expect "$who from an app (XPC application.*)" "$(run XPC_SERVICE_NAME=application.com.apple.Terminal.1 -- "$who" "${args[@]}")" agent
  rm -f "$SOCK"
  if [ "$who" = git-ssh ]; then
    expect "$who with no 1Password agent on macOS" "$(run DOTFILES_OSTYPE=darwin24 -- "$who" "${args[@]}")" fallback
    expect "$who with no 1Password agent on Linux" "$(run DOTFILES_OSTYPE=linux-gnu -- "$who" "${args[@]}")" agent
    expect "$who in Claude Code on Linux" "$(run DOTFILES_OSTYPE=linux-gnu CLAUDECODE=1 -- "$who" "${args[@]}")" fallback
  else
    expect "$who with no 1Password agent" "$(run -- "$who" "${args[@]}")" fallback
  fi
  python3 -I - "$SOCK" <<'P'
import os, socket, sys
d, f = os.path.split(sys.argv[1]); os.chdir(d)
s = socket.socket(socket.AF_UNIX); s.bind(f)
P
done

# Verification never swaps the key: -f is the allowed_signers file there.
out="$(run CLAUDECODE=1 -- ssh-sign -Y verify -f "$T/allowed" -n git)"
case "$out" in *id_ed25519_remote*) bad "verify used the fallback key: $out" ;; *) ok "verify keeps its arguments" ;; esac

# A missing helper file must not break pushes and commits: plain call.
mv "$T/deploy/away-from-desk.sh" "$T/away.bak"
out="$(run CLAUDECODE=1 -- git-ssh host cmd)"
[ "$out" = "ssh host cmd" ] && ok "missing helper: plain ssh" || bad "missing helper: $out"
out="$(run CLAUDECODE=1 -- ssh-sign -Y sign -f k)"
[ "$out" = "ssh-keygen -Y sign -f k" ] && ok "missing helper: plain ssh-keygen" || bad "missing helper: $out"
mv "$T/away.bak" "$T/deploy/away-from-desk.sh"

# Without the fallback key there is nothing to switch to: plain call.
rm -f "$T/home/.ssh/id_ed25519_remote"
out="$(run CLAUDECODE=1 -- git-ssh host cmd)"
[ "$out" = "ssh host cmd" ] && ok "no fallback key: plain ssh" || bad "no fallback key: $out"
exit "$FAIL"
