#!/bin/bash
# Which machines run the role-gated setup scripts (dotfiles#195): Tailscale, the hostname,
# no-suspend, Fedora system and remote-desktop scripts on Linux workstations and WSL boxes, not
# on the hosts echo-core's Ansible manages (.chezmoitemplates/ansible-host); the claude-memory
# timer on workstation Macs only.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
# CS=1 in the environment of a call simulates a Codespace (chezmoi reads env CODESPACES).
render() { env -u CODESPACES ${CS:+CODESPACES=true} chezmoi execute-template --source "$ROOT" --override-data "$2" < "$ROOT/$1"; }
expect() { # script, label, data, grep pattern, want (runs|skips)
  local got=skips out
  # A template that fails to render must fail here, not count as a skip.
  out="$(render "$1" "$3")" || { echo "FAIL $1 on $2: render failed"; FAIL=1; return; }
  printf '%s' "$out" | grep -qF -- "$4" && got=runs
  if [ "$got" = "$5" ]; then echo "ok   $1 $5 on $2"; else echo "FAIL $1 on $2: $got, want $5"; FAIL=1; fi
}
TS=run_once_02-tailscale.sh.tmpl
WSL='"kernel":{"osrelease":"6.6.87.2-microsoft-standard-WSL2"}'
FED='"kernel":{"osrelease":"6.17.1-300.fc43.x86_64"}'
expect $TS "a WSL server"         "{\"chezmoi\":{\"os\":\"linux\",$WSL},\"full_setup\":true,\"is_server\":true}"  "tailscale up" runs
expect $TS "a WSL workstation"    "{\"chezmoi\":{\"os\":\"linux\",$WSL},\"full_setup\":true,\"is_server\":false}" "tailscale up" skips
expect $TS "a Linux workstation"  "{\"chezmoi\":{\"os\":\"linux\",$FED},\"full_setup\":true,\"is_server\":false}" "tailscale up" skips
expect $TS "echo-turbine (Ansible)" "{\"chezmoi\":{\"os\":\"linux\",$FED},\"full_setup\":true,\"is_server\":true}" "tailscale up" skips
expect $TS "a Mac server (Ansible)" '{"chezmoi":{"os":"darwin"},"full_setup":true,"is_server":true}'   "tailscale up" skips
expect $TS "a Mac workstation"    '{"chezmoi":{"os":"darwin"},"full_setup":true,"is_server":false}'  "tailscale up" skips
expect $TS "a lite setup"         "{\"chezmoi\":{\"os\":\"linux\",$WSL},\"full_setup\":false,\"is_server\":false}" "tailscale up" skips
CS=1 expect $TS "a Codespace"     "{\"chezmoi\":{\"os\":\"linux\",$FED},\"full_setup\":true,\"is_server\":false}" "tailscale up" skips

HN=run_once_01-set-hostname.sh.tmpl
NS=run_no-suspend.sh.tmpl
for S in "$HN:hostnamectl set-hostname" "$NS:masked"; do
  F="${S%%:*}"; P="${S#*:}"
  expect $F "a WSL server"        "{\"chezmoi\":{\"os\":\"linux\",$WSL},\"is_server\":true}"  "$P" runs
  expect $F "echo-turbine (Ansible)" "{\"chezmoi\":{\"os\":\"linux\",$FED},\"is_server\":true}" "$P" skips
done
expect $HN "a Linux workstation"  "{\"chezmoi\":{\"os\":\"linux\",$FED},\"is_server\":false}" "hostnamectl set-hostname" skips
expect $NS "a Linux workstation"  "{\"chezmoi\":{\"os\":\"linux\",$FED},\"is_server\":false}" "masked" runs

# The Fedora sudo scripts and GNOME RDP: every full-setup Linux machine except the Ansible hosts
# (echo-core#621).
for S in "run_03-fedora-repos.sh.tmpl:rpmfusion-free" "run_07-fedora-gpu.sh.tmpl:akmod-nvidia" \
         "run_08-fedora-desktop.sh.tmpl:gnome-tweaks" "run_09-fedora-system.sh.tmpl:snapper" \
         "run_once_06-remote-desktop.sh.tmpl:grdctl"; do
  F="${S%%:*}"; P="${S#*:}"
  expect $F "a Linux workstation"    "{\"chezmoi\":{\"os\":\"linux\",$FED},\"full_setup\":true,\"is_server\":false}" "$P" runs
  expect $F "a WSL server"           "{\"chezmoi\":{\"os\":\"linux\",$WSL},\"full_setup\":true,\"is_server\":true}"  "$P" runs
  expect $F "echo-turbine (Ansible)" "{\"chezmoi\":{\"os\":\"linux\",$FED},\"full_setup\":true,\"is_server\":true}"  "$P" skips
  expect $F "a lite setup"           "{\"chezmoi\":{\"os\":\"linux\",$FED},\"full_setup\":false,\"is_server\":false}" "$P" skips
  expect $F "Linux, no is_server key" '{"chezmoi":{"os":"linux"},"full_setup":true}' "$P" runs
  expect $F "a Mac server"           '{"chezmoi":{"os":"darwin"},"full_setup":true,"is_server":true}' "$P" skips
done

MEM=run_onchange_after_claude-memory-timer.sh.tmpl
expect $MEM "a Mac workstation"   '{"chezmoi":{"os":"darwin"},"is_server":false}' "launchctl bootstrap" runs
expect $MEM "a Mac server"        '{"chezmoi":{"os":"darwin"},"is_server":true}'  "launchctl bootstrap" skips
expect $MEM "a Mac server (removes an old agent)" '{"chezmoi":{"os":"darwin"},"is_server":true}' 'rm -f "$plist"' runs
expect $MEM "Linux"               "{\"chezmoi\":{\"os\":\"linux\",$FED},\"is_server\":false}" "launchctl" skips
exit "$FAIL"
