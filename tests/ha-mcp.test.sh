#!/bin/bash
# ha-mcp --store-token: copies HA_MCP_TOKEN from Doppler (dotfiles, this machine's config) to
# the Keychain, against stub doppler and security; no 1Password (a stub op fails).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }
mkdir -p "$T/bin" "$T/home"
TOKEN="aaa.bbb_ccc-1.ddd"
cat > "$T/bin/doppler" <<STUB
#!/bin/sh
echo "\$* @\$(pwd)" >> "$T/doppler.log"
[ -n "\${DOPPLER_STUB_SIGNED_OUT:-}" ] && { echo "Doppler Error: you must provide a token" >&2; exit 1; }
[ "\$1 \$2 \$3" = "secrets get HA_MCP_TOKEN" ] && echo "\${DOPPLER_STUB_TOKEN:-$TOKEN}"
STUB
# security: `-i` reads one add-generic-password command on stdin; find-generic-password -w reads it back.
cat > "$T/bin/security" <<STUB
#!/bin/sh
case "\$1" in
  -i) echo "argv: \$*" >> "$T/security.log"; sed -n 's/.* -w //p' > "$T/keychain" ;;
  find-generic-password) cat "$T/keychain" 2>/dev/null ;;
esac
STUB
printf '#!/bin/sh\necho "op $*" >> "%s/op.log"\nexit 1\n' "$T" > "$T/bin/op"
chmod +x "$T/bin/doppler" "$T/bin/security" "$T/bin/op"

for c in base wsl; do
  chezmoi execute-template --source "$ROOT" --override-data "{\"doppler_config\":\"$c\"}" \
    < "$ROOT/dot_local/bin/executable_ha-mcp.tmpl" > "$T/ha-mcp-$c"
done
SH="$(command -v sh)"
run() { (cd / && env -u DOPPLER_TOKEN HOME="$T/home" PATH="${RUNPATH:-$T/bin:/usr/bin:/bin}" "$SH" "$T/ha-mcp-${CFG:-base}" --store-token 2>&1); }

out="$(run)"; rc=$?
[ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q "Stored the Home Assistant token" && ok "stores the token" || bad "store: rc=$rc $out"
[ "$(cat "$T/keychain")" = "$TOKEN" ] && ok "Keychain holds the Doppler token" || bad "Keychain: $(cat "$T/keychain")"
grep -q "secrets get HA_MCP_TOKEN --plain -p dotfiles -c base --attempts 1 @$T/home\$" "$T/doppler.log" &&
  ok "reads dotfiles/base from the home folder" || bad "doppler call: $(cat "$T/doppler.log")"
grep -qF "$TOKEN" "$T/security.log" && bad "token in security's argv" || ok "token not in security's argv"
: > "$T/doppler.log"; CFG=wsl run >/dev/null
grep -q -- "-c wsl " "$T/doppler.log" && ok "the wsl config reads dotfiles/wsl" || bad "wsl call: $(cat "$T/doppler.log")"

rm -f "$T/keychain"
out="$(DOPPLER_STUB_SIGNED_OUT=1 run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "couldn't read HA_MCP_TOKEN from Doppler (dotfiles/base); check \`doppler me\`, then run ha-mcp --store-token again" &&
  ok "signed out: fails with what to run" || bad "signed out: rc=$rc $out"
[ -e "$T/keychain" ] && bad "signed out: wrote the Keychain" || ok "signed out: Keychain untouched"
out="$(DOPPLER_STUB_TOKEN='bad token' run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "unexpected token format" && ok "rejects an odd token" || bad "odd token: rc=$rc $out"
# No doppler anywhere on PATH (Fedora's rpm puts one in /usr/bin, so not the system dirs).
mkdir -p "$T/nodoppler"; ln -s "$T/bin/security" "$T/bin/op" "$T/nodoppler/"
out="$(RUNPATH="$T/nodoppler" run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "the Doppler CLI isn't installed" && ok "no CLI: says so" || bad "no CLI: rc=$rc $out"
[ -e "$T/op.log" ] && bad "1Password was called: $(cat "$T/op.log")" || ok "no 1Password calls"
exit "$FAIL"
