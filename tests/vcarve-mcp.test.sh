#!/bin/bash
# vcarve-mcp: --store-token copies VCARVE_MCP_TOKEN from Doppler to the Keychain, and the server
# runs VCarve's MCP bridge in the Parallels VM, against stub doppler, security and prlctl.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }
mkdir -p "$T/bin" "$T/home"
TOKEN="vmcp_abc123def456"
cat > "$T/bin/doppler" <<STUB
#!/bin/sh
echo "\$* @\$(pwd)" >> "$T/doppler.log"
[ -n "\${DOPPLER_STUB_SIGNED_OUT:-}" ] && { echo "Doppler Error: you must provide a token" >&2; exit 1; }
[ "\$1 \$2 \$3" = "secrets get VCARVE_MCP_TOKEN" ] && echo "\${DOPPLER_STUB_TOKEN:-$TOKEN}"
STUB
cat > "$T/bin/security" <<STUB
#!/bin/sh
case "\$1" in
  -i) echo "argv: \$*" >> "$T/security.log"; sed -n 's/.* -w //p' > "$T/keychain" ;;
  find-generic-password) cat "$T/keychain" 2>/dev/null ;;
esac
STUB
# prlctl: `list` prints the VM and its state (PRLCTL_STUB_STATE); every call is logged, one
# argument per line, so the test sees how arguments with spaces were split.
cat > "$T/prlctl" <<STUB
#!/bin/sh
{ echo "--"; for a in "\$@"; do echo "\$a"; done; } >> "$T/prlctl.log"
[ "\$1" = list ] && printf '%-32s %s\n' "vWindows 11" "\${PRLCTL_STUB_STATE:-running}"
exit 0
STUB
chmod +x "$T/bin/doppler" "$T/bin/security" "$T/prlctl"

chezmoi execute-template --source "$ROOT" --override-data '{"doppler_config":"base"}' \
  < "$ROOT/dot_local/bin/executable_vcarve-mcp.tmpl" > "$T/vcarve-mcp"
SH="$(command -v sh)"
run() { (cd / && env -u DOPPLER_TOKEN HOME="$T/home" PATH="${RUNPATH:-$T/bin:/usr/bin:/bin}" PRLCTL="$T/prlctl" "$SH" "$T/vcarve-mcp" "$@" 2>&1 </dev/null); }

# --store-token
out="$(run --store-token)"; rc=$?
[ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q "Stored the VCarve Pro MCP token" && ok "stores the token" || bad "store: rc=$rc $out"
[ "$(cat "$T/keychain")" = "$TOKEN" ] && ok "Keychain holds the Doppler token" || bad "Keychain: $(cat "$T/keychain")"
grep -q "secrets get VCARVE_MCP_TOKEN --plain -p dotfiles -c base --attempts 1 @$T/home\$" "$T/doppler.log" &&
  ok "reads dotfiles/base from the home folder" || bad "doppler call: $(cat "$T/doppler.log")"
grep -qF "$TOKEN" "$T/security.log" && bad "token in security's argv" || ok "token not in security's argv"
cp "$T/keychain" "$T/keychain.good"; rm -f "$T/keychain"
out="$(DOPPLER_STUB_SIGNED_OUT=1 run --store-token)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "couldn't read VCARVE_MCP_TOKEN from Doppler (dotfiles/base)" &&
  ok "signed out: fails with what to run" || bad "signed out: rc=$rc $out"
[ -e "$T/keychain" ] && bad "signed out: wrote the Keychain" || ok "signed out: Keychain untouched"
out="$(DOPPLER_STUB_TOKEN='vmcp_x; rm -rf ~' run --store-token)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "isn't a VCarve MCP token" && ok "rejects an odd token" || bad "odd token: rc=$rc $out"
[ -e "$T/keychain" ] && bad "odd token: wrote the Keychain" || ok "odd token: Keychain untouched"

# Server start
out="$(run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "no VCarve Pro MCP token in the Keychain; run: vcarve-mcp --store-token" &&
  ok "no token: says what to run" || bad "no token: rc=$rc $out"
cp "$T/keychain.good" "$T/keychain"
: > "$T/prlctl.log"; out="$(run)"; rc=$?
want="$(printf '%s\n' -- exec "vWindows 11" --current-user cmd /d /c call '%LOCALAPPDATA%\Vectric\Mcp\VCarve Pro\McpBridge.exe' "VCarve Pro" --token "$TOKEN")"
[ "$rc" -eq 0 ] && [ "$(sed -n '/^exec$/,$p' "$T/prlctl.log" | sed '1i\
--')" = "$want" ] && ok "runs the bridge as the signed-in user" || bad "exec: rc=$rc $(cat "$T/prlctl.log")"
grep -qx resume "$T/prlctl.log" && bad "resumed a running VM" || ok "running VM: no resume"
: > "$T/prlctl.log"; PRLCTL_STUB_STATE=paused run >/dev/null
grep -qx resume "$T/prlctl.log" && grep -qx exec "$T/prlctl.log" && ok "paused VM: resumes, then runs" || bad "paused: $(cat "$T/prlctl.log")"
: > "$T/prlctl.log"; out="$(PRLCTL_STUB_STATE=stopped run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "the vWindows 11 VM is stopped" && ! grep -qx exec "$T/prlctl.log" &&
  ok "stopped VM: says so, doesn't start it" || bad "stopped: rc=$rc $out"
: > "$T/prlctl.log"; out="$(PRLCTL_STUB_STATE=suspended run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "the vWindows 11 VM is suspended" && ! grep -qx resume "$T/prlctl.log" &&
  ok "suspended VM: says so, doesn't restore it" || bad "suspended: rc=$rc $out"
out="$(VCARVE_VM=Other run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'no VM named "Other"' && ok "unknown VM: says so" || bad "unknown VM: rc=$rc $out"
exit "$FAIL"
