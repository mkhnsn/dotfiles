#!/bin/bash
# ~/.ssh/config: one shared connection per host (ControlMaster auto, short %C socket), none
# for github.com, and Colima's own socket untouched, for a workstation and a server.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHEZMOI="$(command -v chezmoi)" || { echo "chezmoi not found"; exit 2; }
command -v ssh >/dev/null || { echo "ssh not found"; exit 2; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }

# have <name> <config> <host> <expected line>
have() { ssh -F "$2" -G "$3" 2>/dev/null | grep -qx "$4" && ok "$1" || bad "$1 (wanted '$4' for $3)"; }

for server in false true; do
  H="$T/home-$server"; mkdir -p "$H/.colima" "$H/.ssh/1Password"
  # Colima's own entry, as Lima writes it.
  printf 'Host colima\n  ControlMaster auto\n  ControlPath "%s/.colima/sock"\n  ControlPersist yes\n  Hostname 127.0.0.1\n' "$H" > "$H/.colima/ssh_config"
  printf '[data]\n  hostname = "test-mac"\n  full_setup = true\n  op_mode = "account"\n  is_server = %s\n' "$server" > "$T/chezmoi-$server.toml"
  out="$(env PATH="/usr/bin:/bin" HOME="$H" "$CHEZMOI" cat --config "$T/chezmoi-$server.toml" \
    --override-data '{"chezmoi":{"os":"darwin"}}' --source "$ROOT" --destination "$H" "$H/.ssh/config" 2>&1)" ||
    { bad "is_server=$server: chezmoi cat failed: $out"; continue; }
  printf '%s\n' "$out" > "$T/config-$server"; C="$T/config-$server"
  have "is_server=$server: echo-turbine shares a master" "$C" echo-turbine "controlmaster auto"
  ssh -F "$C" -G echo-turbine 2>/dev/null | grep -Eq '^controlpath .*/\.ssh/cm-[0-9a-f]{40}$' && ok "is_server=$server: cm-%C path" || bad "is_server=$server: ControlPath isn't ~/.ssh/cm-<hash>"
  have "is_server=$server: ControlPersist 15m" "$C" echo-turbine "controlpersist 900"
  have "is_server=$server: github.com has no master" "$C" github.com "controlmaster false"
  # ssh -G prints no controlpath line for ControlPath none
  ssh -F "$C" -G github.com 2>/dev/null | grep -q "^controlpath" && bad "is_server=$server: github.com has a ControlPath" || ok "is_server=$server: github.com never joins a master"
  if [ "$server" = false ]; then
    have "colima keeps its own socket" "$C" colima "controlpath $H/.colima/sock"
  fi
done
exit "$FAIL"
