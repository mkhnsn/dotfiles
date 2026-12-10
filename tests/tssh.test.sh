#!/bin/bash
# tssh sends only the portable tmux config, keeps the host's /etc/tmux.conf in force,
# and builds a remote command that is safe to pass through sh -c.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TSSH="$ROOT/dot_local/bin/executable_tssh"
PORTABLE="$ROOT/dot_config/tmux/portable.conf"
T="$(mktemp -d /tmp/tssh.XXXXXX)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }

# A stub ssh that records its arguments, one per line.
mkdir -p "$T/bin"
printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a"; done > "%s/ssh.args"\n' "$T" > "$T/bin/ssh"
chmod +x "$T/bin/ssh"
tssh() { PATH="$T/bin:$PATH" TSSH_CONF="$PORTABLE" TSSH_SOCKET=tester /bin/bash "$TSSH" "$@"; }

# portable.conf must not depend on this machine.
# shellcheck disable=SC2088
for needle in '~/' '$HOME' '@plugin' 'default-shell' 'run ' 'run-shell' 'if-shell' '#('; do
  if grep -qF -- "$needle" <(grep -v '^#' "$PORTABLE"); then bad "portable.conf contains '$needle'"; else ok "portable.conf has no '$needle'"; fi
done
if grep -qx 'source-file ~/.config/tmux/portable.conf' "$ROOT/dot_config/tmux/tmux.conf"; then
  ok "tmux.conf loads portable.conf"
else
  bad "tmux.conf does not load portable.conf"
fi

# The printed command wraps one script in single quotes, with none inside it.
remote="$(tssh --session work --print some-host)"
body="${remote#"sh -c '"}"; body="${body%"'"}"
case "$remote" in "sh -c '"*"'") ok "remote command is sh -c '...'" ;; *) bad "remote command is not sh -c '...'" ;; esac
case "$body" in *"'"*) bad "script contains a single quote" ;; *) ok "script has no single quotes" ;; esac
case "$body" in *"exec tmux -L tester -f \"\$f\" new-session -A -s work") ok "starts tmux on its own socket and session" ;; *) bad "tmux start command is wrong: ${body: -80}" ;; esac
case "$body" in *'!'*|*$'\n'*) bad "script contains ! or a newline (breaks csh login shells)" ;; *) ok "script has no ! or newline" ;; esac

# The payload is /etc/tmux.conf first, then portable.conf unchanged.
payload="$(printf '%s' "$body" | sed -n 's/.* p=\([A-Za-z0-9+/=]*\); .*/\1/p')"
printf '%s' "$payload" | base64 -d > "$T/sent.conf" 2>/dev/null
if [ "$(sed -n 2p "$T/sent.conf")" = 'source-file -q /etc/tmux.conf' ]; then ok "host /etc/tmux.conf is loaded first"; else bad "payload does not load /etc/tmux.conf first"; fi
if tail -n +3 "$T/sent.conf" | cmp -s - "$PORTABLE"; then ok "payload carries portable.conf unchanged"; else bad "payload differs from portable.conf"; fi

# Run the whole remote command, as the host's login shell would, against a stub tmux.
mkdir -p "$T/host/bin" "$T/host/run" "$T/host/tmp"
chmod 700 "$T/host/run"   # as a real runtime dir is
printf '#!/bin/sh\necho "$*" > "%s/host/tmux.args"\necho "$TERM" > "%s/host/tmux.term"\n' "$T" "$T" > "$T/host/bin/tmux"
chmod +x "$T/host/bin/tmux"
PATH="$T/host/bin:$PATH" XDG_RUNTIME_DIR="$T/host/run" TERM=no-such-terminal-type sh -c "$remote"
if cmp -s "$T/host/run/tmux-tester.conf" "$T/sent.conf"; then ok "writes the config to the runtime dir"; else bad "did not write the config to the runtime dir"; fi
if [ "$(cat "$T/host/tmux.args" 2>/dev/null)" = "-L tester -f $T/host/run/tmux-tester.conf new-session -A -s work" ]; then ok "starts tmux with that config"; else bad "tmux was called with: $(cat "$T/host/tmux.args" 2>/dev/null)"; fi
if [ "$(cat "$T/host/tmux.term" 2>/dev/null)" = xterm-256color ]; then ok "unknown terminal type falls back to xterm-256color"; else bad "TERM was: $(cat "$T/host/tmux.term" 2>/dev/null)"; fi

# Without a runtime dir the config goes to a private per-user directory, reused each time.
fallback="$T/host/tmp/tmux-$(id -u)"
for _ in 1 2; do
  env -u XDG_RUNTIME_DIR PATH="$T/host/bin:$PATH" TMPDIR="$T/host/tmp" sh -c "$remote"
done
if cmp -s "$fallback/tmux-tester.conf" "$T/sent.conf"; then ok "falls back to a per-user directory"; else bad "no config in the fallback directory"; fi
if [ "$(find "$T/host/tmp" -type f | wc -l | tr -d ' ')" = 1 ]; then ok "fallback leaves one file, not one per connection"; else bad "fallback left $(find "$T/host/tmp" -type f | wc -l) files"; fi
if [ "$(find "$fallback" -maxdepth 0 -perm 700 | wc -l | tr -d ' ')" = 1 ]; then ok "fallback directory is private"; else bad "fallback directory is not mode 700"; fi

# A directory someone else could have prepared is refused, and tmux is not started.
refused() { # name, TMPDIR to use
  rm -f "$T/host/tmux.args"
  if env -u XDG_RUNTIME_DIR PATH="$T/host/bin:$PATH" TMPDIR="$2" sh -c "$remote" 2>/dev/null || [ -e "$T/host/tmux.args" ]; then bad "$1"; else ok "$1"; fi
}
mkdir -p "$T/open/tmux-$(id -u)" "$T/link" "$T/elsewhere"
chmod 755 "$T/open/tmux-$(id -u)"
ln -s "$T/elsewhere" "$T/link/tmux-$(id -u)"
chmod 700 "$T/elsewhere"
refused "refuses a directory other users can read" "$T/open"
refused "refuses a symlink in place of the directory" "$T/link"
if [ -z "$(ls -A "$T/elsewhere")" ]; then ok "writes nothing through the symlink"; else bad "wrote through the symlink"; fi

# Arguments after tssh's own options reach ssh untouched, after -t.
tssh --session work -i "$T/key file" someone@192.0.2.10
if [ "$(sed -n '1,4p' "$T/ssh.args" | tr '\n' '|')" = "-t|-i|$T/key file|someone@192.0.2.10|" ]; then ok "ssh arguments pass through"; else bad "ssh got: $(tr '\n' '|' < "$T/ssh.args" | cut -c1-120)"; fi

# Names that could break out of the remote command are refused.
for name in 'a b' 'x;id' "q'q" '$(id)' ''; do
  if tssh --session "$name" --print host >/dev/null 2>&1; then bad "accepted session name '$name'"; else ok "refuses session name '$name'"; fi
done
if tssh --print >/dev/null 2>&1; then bad "ran without a host"; else ok "needs a host"; fi
msg="$(TSSH_SOCKET=first.last /bin/bash "$TSSH" --print host 2>&1)"
case "$msg" in *--socket*) ok "a bad default socket name points to --socket" ;; *) bad "bad socket name message does not mention --socket: $msg" ;; esac

# With a real tmux, portable.conf loads cleanly on a throwaway server.
if command -v tmux >/dev/null 2>&1; then
  export TMUX_TMPDIR="$T"
  env -u TMUX tmux -L tssh-test -f /dev/null new-session -d -s t
  if out="$(env -u TMUX tmux -L tssh-test source-file "$T/sent.conf" 2>&1)"; then ok "tmux loads the payload without errors"; else bad "tmux rejected the payload: $out"; fi
  if [ "$(env -u TMUX tmux -L tssh-test show-options -gv prefix)" = C-a ]; then ok "prefix is C-a after loading"; else bad "prefix was not set"; fi
  env -u TMUX tmux -L tssh-test kill-server
fi

exit $FAIL
