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
for needle in '~/' '@plugin' 'default-shell' 'run '; do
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
case "$body" in *"tmux -L tester -f \"\$f\" new-session -A -s work") ok "starts tmux on its own socket and session" ;; *) bad "tmux start command is wrong: ${body: -80}" ;; esac
case "$body" in *'XDG_RUNTIME_DIR/tmux-tester.conf'*) ok "config goes to the runtime dir" ;; *) bad "config path is wrong" ;; esac

# The payload is /etc/tmux.conf first, then portable.conf unchanged.
payload="$(printf '%s' "$body" | sed -n 's/.*printf %s \([A-Za-z0-9+/=]*\) | base64 -d.*/\1/p')"
printf '%s' "$payload" | base64 -d > "$T/sent.conf" 2>/dev/null
if [ "$(sed -n 2p "$T/sent.conf")" = 'source-file -q /etc/tmux.conf' ]; then ok "host /etc/tmux.conf is loaded first"; else bad "payload does not load /etc/tmux.conf first"; fi
if tail -n +3 "$T/sent.conf" | cmp -s - "$PORTABLE"; then ok "payload carries portable.conf unchanged"; else bad "payload differs from portable.conf"; fi

# Run the script against a stub tmux: it writes the config and starts tmux with it.
mkdir -p "$T/host/bin" "$T/host/run"
printf '#!/bin/sh\n[ "$3" = has-session ] && exit 1\necho "$*" > "%s/host/tmux.args"\n' "$T" > "$T/host/bin/tmux"
chmod +x "$T/host/bin/tmux"
PATH="$T/host/bin:$PATH" XDG_RUNTIME_DIR="$T/host/run" sh -c "$body"
if cmp -s "$T/host/run/tmux-tester.conf" "$T/sent.conf"; then ok "script writes the config on the host"; else bad "script did not write the config"; fi
if [ "$(cat "$T/host/tmux.args" 2>/dev/null)" = "-L tester -f $T/host/run/tmux-tester.conf new-session -A -s work" ]; then ok "script starts tmux with that config"; else bad "tmux was called with: $(cat "$T/host/tmux.args" 2>/dev/null)"; fi

# Arguments after tssh's own options reach ssh untouched, after -t.
tssh --session work -i "$T/key file" someone@192.0.2.10
if [ "$(sed -n '1,4p' "$T/ssh.args" | tr '\n' '|')" = "-t|-i|$T/key file|someone@192.0.2.10|" ]; then ok "ssh arguments pass through"; else bad "ssh got: $(tr '\n' '|' < "$T/ssh.args" | cut -c1-120)"; fi

# Names that could break out of the remote command are refused.
for name in 'a b' 'x;id' "q'q" '$(id)' ''; do
  if tssh --session "$name" --print host >/dev/null 2>&1; then bad "accepted session name '$name'"; else ok "refuses session name '$name'"; fi
done
if tssh --print >/dev/null 2>&1; then bad "ran without a host"; else ok "needs a host"; fi

# With a real tmux, portable.conf loads cleanly on a throwaway server.
if command -v tmux >/dev/null 2>&1; then
  export TMUX_TMPDIR="$T"
  env -u TMUX tmux -L tssh-test -f /dev/null new-session -d -s t
  if out="$(env -u TMUX tmux -L tssh-test source-file "$T/sent.conf" 2>&1)"; then ok "tmux loads the payload without errors"; else bad "tmux rejected the payload: $out"; fi
  if [ "$(env -u TMUX tmux -L tssh-test show-options -gv prefix)" = C-a ]; then ok "prefix is C-a after loading"; else bad "prefix was not set"; fi
  env -u TMUX tmux -L tssh-test kill-server
fi

exit $FAIL
