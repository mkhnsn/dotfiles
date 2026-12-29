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
# argument per line, so the test sees how arguments with spaces were split. `exec ... powershell`
# is the setup (launcher, orphans, bridge count): the script on its stdin goes to setup.ps1, and it
# prints PRLCTL_STUB_ERROR as a build error and the bridge count PRLCTL_STUB_BRIDGES (nothing when
# unset, as when PowerShell fails). `exec ... --current-user` is the bridge: its stdin goes to
# bridge-stdin.
cat > "$T/prlctl" <<STUB
#!/bin/sh
{ echo "--"; for a in "\$@"; do printf '%s\n' "\$a"; done; } >> "$T/prlctl.log"
[ "\$1" = list ] && printf '%-32s %s\n' "vWindows 11" "\${PRLCTL_STUB_STATE:-running}"
case "\$1 \$3" in
  "exec powershell")
    cat > "$T/setup.ps1"
    [ -n "\${PRLCTL_STUB_HANG:-}" ] && exec sleep 60
    [ -n "\${PRLCTL_STUB_ERROR:-}" ] && printf 'error=%s\r\n' "\$PRLCTL_STUB_ERROR"
    [ -n "\${PRLCTL_STUB_BRIDGES:-}" ] && echo "bridges=\$PRLCTL_STUB_BRIDGES" ;;
  "exec --current-user") cat > "$T/bridge-stdin" ;;
esac
exit 0
STUB
chmod +x "$T/bin/doppler" "$T/bin/security" "$T/prlctl"

chezmoi execute-template --source "$ROOT" --override-data '{"doppler_config":"base"}' \
  < "$ROOT/dot_local/bin/executable_vcarve-mcp.tmpl" > "$T/vcarve-mcp"
SH="$(command -v sh)"
run() { (cd / && env -u DOPPLER_TOKEN HOME="$T/home" PATH="${RUNPATH:-$T/bin:/usr/bin:/bin}" PRLCTL="$T/prlctl" "$SH" "$T/vcarve-mcp" "$@" 2>&1 <"${RUNIN:-/dev/null}"); }
# The last prlctl call in the log, the owner tag replaced so it compares exactly.
last_call() { awk '/^--$/ { n++ } { c[n] = c[n] $0 "\n" } END { printf "%s", c[n] }' "$T/prlctl.log" |
  sed -E 's/^VCARVE_MCP_OWNER=[0-9]+\.[0-9a-f]{8}$/VCARVE_MCP_OWNER=<owner>/; s/vcarve-mcp-[0-9a-f]{12}\.exe$/vcarve-mcp-<hash>.exe/'; }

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
want="$(printf '%s\n' -- exec "vWindows 11" --current-user 'C:\Program Files\vcarve-mcp\vcarve-mcp-<hash>.exe' 'VCARVE_MCP_OWNER=<owner>' '%LOCALAPPDATA%\Vectric\Mcp\VCarve Pro\McpBridge.exe' "VCarve Pro" --token "$TOKEN")"
[ "$rc" -eq 0 ] && [ "$(last_call)" = "$want" ] && ok "runs the bridge as the signed-in user, tagged with its owner" || bad "exec: rc=$rc $(cat "$T/prlctl.log")"
# Anything else run as the signed-in user opens a window on the Windows desktop.
[ "$(grep -cx -- --current-user "$T/prlctl.log")" -eq 1 ] && ok "only the launcher runs on the Windows desktop" || bad "desktop: $(cat "$T/prlctl.log")"
[ "$(awk 'length > n { n = length } END { print n }' "$T/prlctl.log")" -lt 2000 ] && ok "no argument is near prlctl's length limit" || bad "an argument is too long for prlctl"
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

# Setup: launcher and orphans
printf 'initialize\n' > "$T/stdin"; : > "$T/prlctl.log"; rm -f "$T/setup.ps1" "$T/bridge-stdin"
(exec -a "prlctl exec vWindows launcher VCARVE_MCP_OWNER=4242.0badf00d bridge" sleep 30) & LIVE=$!
for _ in $(seq 50); do ps axww -o command= | grep -q "OWNER=4242.0badf00d bridge" && break; sleep 0.1; done
out="$(RUNIN="$T/stdin" run)"; rc=$?; kill "$LIVE"; wait "$LIVE" 2>/dev/null
[ "$rc" -eq 0 ] && grep -qx powershell "$T/prlctl.log" && ok "runs the setup before the bridge" || bad "setup: rc=$rc $out"
! grep -q initialize "$T/setup.ps1" && [ "$(cat "$T/bridge-stdin")" = initialize ] &&
  ok "the client's first request reaches the bridge, not the setup" || bad "stdin: bridge got '$(cat "$T/bridge-stdin")'"
exe="$(grep -o 'vcarve-mcp-[0-9a-f]\{12\}\.exe' "$T/prlctl.log")"
[ -n "$exe" ] && grep -qxF "\$launcher = Join-Path \$dir \"$exe\"" "$T/setup.ps1" && ok "builds the launcher it runs" || bad "launcher '$exe': $(grep 'launcher =' "$T/setup.ps1")"
grep -qF '>detached</consoleAllocationPolicy>' "$T/setup.ps1" && grep -qF 0x08000000 "$T/setup.ps1" &&
  grep -qF 'startup.flags = 0x100;' "$T/setup.ps1" &&
  ok "no console window, and the bridge gets the launcher's stdin and stdout" || bad "launcher: $(cat "$T/setup.ps1")"
grep -qF 'Move-Item "$build.exe" $launcher ' "$T/setup.ps1" && grep -qF 'if (-not (Test-Path $launcher)) { throw' "$T/setup.ps1" &&
  ok "a launcher that isn't there after the build is an error" || bad "build check: $(grep -A1 Move-Item "$T/setup.ps1")"
awk '/-TypeDefinition @"/ { on = 1; next } /^"@/ { on = 0 } on' "$T/setup.ps1" | grep -q '[$`]' &&
  bad "launcher source has a character PowerShell expands" || ok "PowerShell leaves the launcher source as it is"
grep "^\$live = " "$T/setup.ps1" | grep -qF "'4242.0badf00d'" && ok "tells the VM which owners are alive" || bad "live owners: $(grep 'live =' "$T/setup.ps1")"
grep -q 'CommandLine -match "VCARVE_MCP_OWNER=' "$T/setup.ps1" && grep -qF -- '$live -notcontains $Matches[1] -and $p.CreationDate -lt $cut' "$T/setup.ps1" &&
  grep -qF 'StartTime.AddSeconds(-30)' "$T/setup.ps1" && grep -qx '$reap = $true' "$T/setup.ps1" &&
  ok "ends only tagged bridges of dead owners, over 30 s old" || bad "setup.ps1: $(cat "$T/setup.ps1")"
if command -v pwsh >/dev/null 2>&1; then
  errs="$(SETUP_PS1="$T/setup.ps1" pwsh -NoProfile -NonInteractive -Command '$e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($env:SETUP_PS1, [ref]$null, [ref]$e); ($e | ForEach-Object { $_.Message }) -join "; "' 2>&1)"
  [ -z "$errs" ] && ok "the setup script parses" || bad "setup parse: $errs"
  # The C# is only a string to the parser, so compile it too.
  awk '/-TypeDefinition @"/ { on = 1; next } /^"@/ { on = 0 } on' "$T/setup.ps1" > "$T/launcher.cs"
  errs="$(LAUNCHER_CS="$T/launcher.cs" pwsh -NoProfile -NonInteractive -Command 'try { Add-Type -TypeDefinition (Get-Content -Raw $env:LAUNCHER_CS) -ErrorAction Stop; if (-not [VCarveMcpLauncher]) { "no class" } } catch { "$_" }' 2>&1)"
  [ -z "$errs" ] && ok "the launcher compiles" || bad "launcher compile: $errs"
  # The setup against made-up processes, the launcher already built.
  cat > "$T/reap-test.ps1" <<'PS1'
$now = Get-Date
function row($id, $parent, $name, $age, $line) {
  [pscustomobject]@{ ProcessId = $id; ParentProcessId = $parent; Name = $name; CreationDate = $now.AddSeconds(-$age); CommandLine = $line } }
$rows = @(
  (row 10 1 "vcarve-mcp-0.exe" 300 "x VCARVE_MCP_OWNER=1.dead bridge"), (row 11 10 "McpBridge.exe" 300 "bridge")
  (row 20 1 "vcarve-mcp-0.exe" 300 "x VCARVE_MCP_OWNER=4242.0badf00d bridge"), (row 21 20 "McpBridge.exe" 300 "bridge")
  (row 30 1 "vcarve-mcp-0.exe" 5 "x VCARVE_MCP_OWNER=2.dead bridge"), (row 31 30 "McpBridge.exe" 5 "bridge")
  (row 40 1 "findstr.exe" 300 "x VCARVE_MCP_OWNER=3.dead bridge"), (row 50 1 "McpBridge.exe" 300 "bridge"))
function Get-CimInstance { $rows }
function Test-Path { $true }
function Wait-Process { param($Id, $Timeout, $ErrorAction) Write-Output "waited=$Id" }
function taskkill { Write-Host "ended=$($args[-1])" }
. $env:SETUP_PS1
PS1
  got="$(SETUP_PS1="$T/setup.ps1" pwsh -NoProfile -NonInteractive -File "$T/reap-test.ps1" 2>&1 | tr '\n' ' ')"
  [ "$got" = "ended=10 waited=11 bridges=4 " ] && ok "ends the dead owner's bridge and no other" || bad "cleanup: $got"
fi
# No process list: every owner would look dead, so nothing is ended.
mkdir -p "$T/noproc"; printf '#!/bin/sh\nexit 1\n' > "$T/noproc/ps"; chmod +x "$T/noproc/ps"
out="$(RUNPATH="$T/noproc:$T/bin:/usr/bin:/bin" run)"; rc=$?
[ "$rc" -eq 0 ] && grep -qx '$reap = $false' "$T/setup.ps1" && ok "ps fails: ends no bridges" || bad "ps fails: rc=$rc $(grep 'reap =' "$T/setup.ps1")"
: > "$T/prlctl.log"; out="$(PRLCTL_STUB_BRIDGES=4 run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "VCarve Pro is serving 4 MCP bridges, its limit is 4" && ! grep -qx -- --current-user "$T/prlctl.log" &&
  ok "at the bridge limit: says so, starts no bridge" || bad "limit: rc=$rc $out"
: > "$T/prlctl.log"; out="$(PRLCTL_STUB_BRIDGES=3 run)"; rc=$?
[ "$rc" -eq 0 ] && grep -qx -- --current-user "$T/prlctl.log" && ok "under the limit: starts the bridge" || bad "under limit: rc=$rc $out"
out="$(PRLCTL_STUB_ERROR='access denied' run)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "couldn't build the bridge launcher in the vWindows 11 VM: access denied\$" &&
  ok "launcher build fails: says why" || bad "build error: rc=$rc $out"
# A setup that hangs: the bridge still starts, within the 10 s it's given.
: > "$T/prlctl.log"; s0=$(date +%s); out="$(PRLCTL_STUB_HANG=1 run)"; rc=$?; s1=$(date +%s)
[ "$rc" -eq 0 ] && grep -qx -- --current-user "$T/prlctl.log" && [ $((s1 - s0)) -le 13 ] && printf '%s' "$out" | grep -q "didn't finish; if the bridge doesn't start, reconnect" && ok "hung setup: gives up, starts the bridge" || bad "hung setup: rc=$rc $((s1 - s0)) s $out"
exit "$FAIL"
