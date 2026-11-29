#!/bin/bash
# ~/.ssh/authorized_keys: rendered from the committed list with no secret manager (as on a
# Mac; Linux hosts get theirs from Ansible), and every entry in that list is a public key.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIST="$ROOT/private_dot_ssh/private_authorized_keys.tmpl"
CHEZMOI="$(command -v chezmoi)" || { echo "chezmoi not found"; exit 2; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }

# A stub op that fails and logs: rendering must not call it.
mkdir -p "$T/bin" "$T/home"
printf '#!/bin/sh\necho "op $*" >> "%s/op.log"\nexit 1\n' "$T" > "$T/bin/op"; chmod +x "$T/bin/op"
printf '[data]\n  hostname = "test-mac"\n  full_setup = true\n  op_mode = "account"\n  is_server = false\n' > "$T/chezmoi.toml"
out="$(env -u SSH_CONNECTION PATH="$T/bin:/usr/bin:/bin" HOME="$T/home" "$CHEZMOI" cat --config "$T/chezmoi.toml" \
  --override-data '{"chezmoi":{"os":"darwin"}}' \
  --source "$ROOT" --destination "$T/home" "$T/home/.ssh/authorized_keys" 2>&1)" ||
  bad "chezmoi cat failed: $out"
# The template is its comment block and then the keys, verbatim.
keys="$(sed '1,/\*\/ -}}$/d' "$LIST")"
[ "$out" = "$keys" ] && ok "renders the committed keys" || bad "rendered file differs from the keys in the list"
grep -q '{{' <<< "$keys" && bad "template actions after the comment" || ok "no template actions in the keys"
[ -e "$T/op.log" ] && bad "1Password was called: $(cat "$T/op.log")" || ok "no 1Password calls"

# Every non-comment line is one public key (ssh-keygen reads it), and nothing private.
n=0
while IFS= read -r line; do
  case "$line" in ''|'#'*) continue ;; esac
  n=$((n+1))
  printf '%s\n' "$line" > "$T/key.pub"
  ssh-keygen -l -f "$T/key.pub" >/dev/null 2>&1 || bad "line isn't a public key: ${line:0:40}"
  case "$line" in ssh-ed25519\ *|ecdsa-sha2-nistp*\ *|ssh-rsa\ *|sk-*\ *) ;; *) bad "line has options or isn't a key: ${line:0:40}" ;; esac
done <<< "$keys"
[ "$n" -ge 1 ] && ok "$n public keys" || bad "no keys in the list"
grep -q 'PRIVATE KEY' "$LIST" && bad "the list has a private key" || ok "no private key"
exit "$FAIL"
