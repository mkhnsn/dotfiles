#!/bin/bash
# Tests for mac-setup, run against stub commands so they work on Linux CI.
# Bash 3.2-compatible, no dependencies. Run with the bash you want to test:
#   tests/render.sh && bash tests/mac-setup.test.sh
# MAC_SETUP_BASH picks the bash that runs mac-setup (default: the one running this).

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD="$HERE/.build"
SCRIPT="$BUILD/mac-setup"
SCRIPT_SERVER="$BUILD/mac-setup-server"
RUN_BASH="${MAC_SETUP_BASH:-$BASH}"
[ -f "$SCRIPT" ] && [ -f "$SCRIPT_SERVER" ] || { echo "run tests/render.sh first"; exit 2; }

PASS=0 FAIL=0 OUT="" RC=0

# ---- Sandbox: a fake HOME whose ~/.local/bin holds stub commands ------------------

# The base defaults stub: Bartender's hotkeys on Hyper+B and Hyper+/, and the
# LaunchServices handlers for any other key.
DEFAULTS_BASE='case "$*" in
  *KeyboardShortcuts_showHiddenItems*) echo "{\"carbonModifiers\":6912,\"carbonKeyCode\":11}" ;;
  *KeyboardShortcuts_quickSearch*) echo "{\"carbonModifiers\":6912,\"carbonKeyCode\":44}" ;;
  *) printf "    {\n        LSHandlerRoleAll = \"com.google.chrome\";\n        LSHandlerURLScheme = http;\n    },\n" ;;
esac'

setup() {
  T="$(mktemp -d)"
  export MAC_SETUP_TM_PREFS="$T/tm-prefs"
  export HOME="$T/home" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/home/.config" MAC_SETUP_APPS="$T/Applications" MAC_SETUP_BREW="$T/none" MAC_SETUP_SYSAPPS="$T/System"
  export GHQ_ROOT="$T/home/src"   # never the real ~/src
  export MAC_SETUP_LOCKHART="$T/lockhart" MAC_SETUP_ONEDRIVE="$T/OneDrive"
  mkdir -p "$T/OneDrive"
  STUBS="$HOME/.local/bin"
  mkdir -p "$STUBS" "$MAC_SETUP_APPS/BetterTouchTool.app" "$T/src/.git" "$T/brew"
  mkdir -p "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents"
  printf '<dict>\n\t<key>CFBundleShortVersionString</key>\n\t<string>8.0.1</string>\n</dict>\n' > "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents/Info.plist"
  mkdir -p "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents/Helpers"
  printf '#!/bin/sh\n' > "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents/Helpers/streamdeck-mcp"; chmod +x "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents/Helpers/streamdeck-mcp"
  export PATH="$STUBS:/usr/bin:/bin"
  # Everything passes by default; tests break one thing at a time.
  stub uname       '[ "${1:-}" = -m ] && echo arm64 || echo Darwin'
  stub arch        'exit 0'
  stub id          '[ "${1:-}" = -u ] && echo 501 || /usr/bin/id "$@"'
  stub ioreg       'echo "    | \"IOPlatformSerialNumber\" = \"TESTSERIAL\""'
  stub scutil      'echo Test-Mac'
  stub sw_vers     'echo 27.2'
  stub profiles    'echo "MDM enrollment: Yes (User Approved)"'
  stub fdesetup    'echo "FileVault is On."'
  stub system_profiler 'printf "        macOS: Firewall:\n        macOS: NinjaOne privacy permissions:\n        macOS: Terminal privacy permissions:\n"'
  stub nc          'exit 0'
  stub tmutil      'case "$1" in isexcluded) echo "[Excluded]  $2" ;; *) echo "Name          : backups" ;; esac'
  stub dscl        'case "$*" in *-list*naprivs*) echo "$(id -un) -1073741569" ;; esac; exit 0'
  stub pmset       'printf "Battery Power:\n sleep                1\nAC Power:\n sleep                0\n displaysleep         10\n"'
  export MAC_SETUP_RM_LAUNCHD="$T/rm-launchd" MAC_SETUP_RM_PREFS="$T/rm-prefs"
  echo enabled > "$MAC_SETUP_RM_LAUNCHD"
  stub dsmemberutil 'echo "user is a member of the group"'
  printf '#!/bin/sh\n' > "$MAC_SETUP_LOCKHART"; chmod +x "$MAC_SETUP_LOCKHART"
  stub pgrep       'exit 0'
  stub xcode-select 'echo /Library/Developer/CommandLineTools'
  stub brew        "case \"\$1 \${2:-}\" in --prefix*) echo $T/brew ;; 'services info') echo '[{\"name\": \"colima\", \"registered\": true}]' ;; *) exit 0 ;; esac"
  stub colima      'exit 0'
  stub security    'exit 0'
  stub ollama      'exit 0'
  mkdir -p "$HOME/.config/claude-ha"; echo http://ha/api/webhook/x > "$HOME/.config/claude-ha/webhook-url"
  echo '{"mcpServers":{"homeassistant":{}}}' > "$HOME/.claude.json"
  stub op          'echo "URL ACCOUNT"'
  stub chezmoi     "case \"\$1\" in source-path) echo $T/src ;; *) exit 0 ;; esac"
  stub gh          'exit 0'
  stub doppler     'exit 0'
  stub tailscale   'printf "{\n  \"BackendState\": \"Running\",\n  \"Self\": {\n    \"DNSName\": \"test-mac.example.ts.net.\",\n    \"Tags\": [\"tag:echo-admin\"]\n  }\n}\n"'
  # The BTT check reads JSON with python3; the bash:3.2 image has none, so there BTT
  # looks up to date and the BTT preset tests are skipped (has_python).
  if command -v python3 >/dev/null 2>&1; then MAC_SETUP_PYTHON="$(command -v python3)"; export MAC_SETUP_PYTHON
  else stub python3 'echo 0'; export MAC_SETUP_PYTHON="$STUBS/python3"; fi
  # BTT has the preset's one global shortcut (⌃⌥←); app-specific ones don't count.
  mkdir -p "$T/src/macos/btt"
  printf '%s' '{"BTTPresetContent":[{"BTTAppBundleIdentifier":"BT.G","BTTTriggers":[{"BTTTriggerClass":"BTTTriggerTypeKeyboardShortcut","BTTShortcutKeyCode":123,"BTTShortcutModifierKeys":786432}]},{"BTTAppBundleIdentifier":"us.zoom.xos","BTTTriggers":[{"BTTTriggerClass":"BTTTriggerTypeKeyboardShortcut","BTTShortcutKeyCode":9,"BTTShortcutModifierKeys":1835008}]}]}' > "$T/src/macos/btt/Default.bttpreset"
  stub osascript   'echo "[{\"BTTTriggerClass\": \"BTTTriggerTypeKeyboardShortcut\", \"BTTShortcutKeyCode\": 123, \"BTTShortcutModifierKeys\": 786432}]"'
  stub open        'exit 0'
  stub hidutil     'exit 0'
  stub mac-defaults 'exit 0'
  # Prints the LaunchServices handlers for any key: a preset with move/resize keys would see
  # them all as missing, so the BTT tests stub defaults themselves.
  stub defaults    "$DEFAULTS_BASE"
  for a in 1Password OpenSCAD Festivitas Cursorful HueForge "MASSO Link" "EXStar Hub" 3DconnexionSettings Nomad Blender "Gridfinity Studio"; do
    mkdir -p "$MAC_SETUP_APPS/$a.app"
  done
  export MAC_SETUP_LIBRARY="$T/Library" MAC_SETUP_VOLUMES="$T/Volumes"
  FUSION_PLUGINS="$HOME/Library/Application Support/Autodesk/ApplicationPlugins"
  for b in SendCutSend ShaperUtilities MapBoardsPro SaveAsSVG QuadRemesher_Fusion360; do mkdir -p "$FUSION_PLUGINS/$b.bundle"; done
  mkdir -p "$HOME/Library/Application Support/Blender/5.3/scripts/addons/quad_remesher_1_4"
  mark_done escrow
  mark_done remote
  mark_done ninja_backup_run
  mark_done licences
  mark_done hueforge_plugins
  export MAC_SETUP_DOWNLOADS="$T/downloads"; mkdir -p "$MAC_SETUP_DOWNLOADS"
  mark_done op_browser
  mark_done app_exports
  mkdir -p "$HOME/.claude/projects/-Users-x-src/memory"; touch "$HOME/.claude/projects/-Users-x-src/memory/user.md"
  mkdir -p "$HOME/.local/share/claude-memory/.git"
  mark_done vm
  mark_done raycast_sync
  mark_done raycast_local
  mark_done zoom
  mark_done streamdeck_perms
  mark_done widgets
  mark_done finder_sidebar
  printf 'device for EPSON_ET_3850_Series: dnssd://a\ndevice for Rollo_X1040: dnssd://b\n' > "$T/lpstat"
  stub lpstat "cat $T/lpstat"
  mkdir -p "$MAC_SETUP_ONEDRIVE/Apps/Mac app exports/Raycast/Test-Mac"
  touch "$MAC_SETUP_ONEDRIVE/Apps/Mac app exports/Raycast/Test-Mac/Raycast.rayconfig"
  stub app-prefs 'exit 0'
  stub 3dx-sync 'exit 0'
  export MAC_SETUP_ECHO_M365="$T/echo-m365"
  mkdir -p "$MAC_SETUP_ECHO_M365" "$HOME/.mg"
  printf "@{\n    TenantId = 'tid-1'\n    AdminAccount = 'admin@example.com'\n}\n" > "$MAC_SETUP_ECHO_M365/tenant.psd1"
  echo '{"username":"admin@example.com","tenantId":"tid-1"}' > "$HOME/.mg/mg.authrecord.tid-1.json"
  mkdir -p "$HOME/Library/Mobile Documents/com~apple~CloudDocs" "$HOME/Desktop" "$HOME/Documents"
  ln -s "$HOME/Desktop" "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Desktop"
  ln -s "$HOME/Documents" "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Documents"
  mkdir -p "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t"
  touch "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
}
teardown() { rm -rf "$T"; }

has_python() { [ "$MAC_SETUP_PYTHON" != "$STUBS/python3" ]; }
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }
mark_done() { mkdir -p "$XDG_STATE_HOME/mac-setup"; touch "$XDG_STATE_HOME/mac-setup/$1"; }
# Run mac-setup with no stdin and a watchdog, so a prompt that escapes the answer
# file (e.g. reads /dev/tty) fails the test instead of hanging it.
run() {
  "$RUN_BASH" "$@" >"$T/out" 2>&1 </dev/null &
  local pid=$! dog
  ( sleep 20; kill "$pid" 2>/dev/null ) & dog=$!
  wait "$pid"; RC=$?
  kill "$dog" 2>/dev/null; wait "$dog" 2>/dev/null
  OUT="$(cat "$T/out")"
}

# ---- Assertions ------------------------------------------------------------------

CUR=""
ok()   { :; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL %s: %s\n' "$CUR" "$1"; printf '%s\n' "$OUT" | sed 's/^/    | /'; }
assert_rc()       { [ "$RC" -eq "$1" ] || fail "exit $RC, want $1"; }
assert_has()      { printf '%s' "$OUT" | grep -qF -- "$1" || fail "missing: $1"; }
assert_lacks()    { printf '%s' "$OUT" | grep -qF -- "$1" && fail "unexpected: $1"; return 0; }
assert_done()     { assert_has "✓ $1"; }
assert_open()     { assert_has "○ $1"; }

t() { CUR="$1"; setup; "$1"; teardown; PASS=$((PASS+1)); }

# ---- Tests -----------------------------------------------------------------------

test_all_done() {
  run "$SCRIPT" --status
  assert_rc 0; assert_has "All done."; assert_lacks "○"
}

test_header_shows_mac() {
  run "$SCRIPT" --status
  assert_has "Test-Mac (TESTSERIAL), 27.2"
}

test_header_shows_role() {
  run "$SCRIPT" --status
  assert_has "Role: workstation"
  run "$SCRIPT_SERVER" --status
  assert_has "Role: server"
}

# A step for the other role is left out: not ticked, not open, not counted, no empty phase.
test_other_role_steps_are_left_out() {
  stub fdesetup 'echo "FileVault is Off."'
  stub mac-defaults 'exit 1'
  run "$SCRIPT_SERVER" --status
  # The sandbox's Tailscale tag is a workstation's, so that one server step is open.
  assert_open "Tailscale tag tag:echo-core"; assert_has "1 step(s) left."
  assert_lacks "FileVault on"; assert_lacks "macOS settings and Dock"
  assert_has "Workstation-only steps are left out."
  printf '%s\n' "$OUT" | grep -qx 'Settings' && fail "empty phase shown: Settings"
  run "$SCRIPT" --status
  assert_rc 1; assert_open "FileVault on"; assert_open "macOS settings and Dock"
  assert_has "2 step(s) left."
  assert_lacks "Workstation-only steps are left out."; assert_lacks "No Tailscale app"
  printf '%s\n' "$OUT" | grep -qx 'Settings' || fail "missing phase: Settings"
}

# The step wants the app, not a signed-in CLI: chezmoi apply and the MCP helpers read Doppler.
# Servers don't have it at all.
test_onepassword_app() {
  stub op 'exit 1'   # a CLI that can't sign in doesn't matter
  run "$SCRIPT" --status
  assert_done "1Password app installed"
  rm -rf "$MAC_SETUP_APPS/1Password.app"; rm -f "$STUBS/op"
  run "$SCRIPT" --status
  assert_open "1Password app installed"
  run "$SCRIPT_SERVER" --status
  assert_lacks "1Password app installed"
  : > "$T/brew.log"
  stub brew "echo \"\$*\" >> $T/brew.log; case \"\$1\" in --prefix) echo $T/brew ;; esac; exit 0"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -qx 'install --cask 1password' "$T/brew.log" || fail "brew install: $(grep install "$T/brew.log")"
}

test_root_is_flagged() {
  stub id 'case "${1:-}" in -u) echo 0 ;; -un) echo root ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_rc 1; assert_open "Running as your own user"; assert_has "1 step(s) left"
}

test_not_enrolled() {
  stub profiles 'echo "MDM enrollment: No"'
  run "$SCRIPT" --status
  assert_open "Enrolled in SimpleMDM"
}

test_filevault_off() {
  stub fdesetup 'echo "FileVault is Off."'
  run "$SCRIPT" --status
  assert_open "FileVault on"
}

test_server_skips_filevault_and_escrow() {
  stub fdesetup 'echo "FileVault is Off."'
  rm -f "$XDG_STATE_HOME/mac-setup/escrow"
  run "$SCRIPT_SERVER" --status
  assert_lacks "FileVault on"; assert_lacks "FileVault key saved to 1Password"
  assert_lacks "Activation Lock code saved to 1Password"
  run "$SCRIPT" --status
  assert_open "FileVault on"
}

test_profiles_need_both() {
  stub system_profiler 'echo "        macOS: Firewall:"'
  run "$SCRIPT" --status
  assert_open "MDM profiles installed"
}

test_ninja_not_running() {
  stub pgrep 'exit 1'
  run "$SCRIPT" --status
  assert_open "NinjaOne agent running"
}

test_stale_clt_via_brew_doctor() {
  stub brew "case \"\$1\" in doctor) exit 1 ;; --prefix) echo $T/brew ;; *) exit 0 ;; esac"
  run "$SCRIPT" --status
  assert_open "Command Line Tools current"; assert_done "Homebrew installed"
}

test_no_brew() {
  rm "$STUBS/brew"
  run "$SCRIPT" --status
  assert_open "Homebrew installed"; assert_open "Brewfile packages installed"
}

test_rosetta_missing_on_apple_silicon() {
  stub arch 'exit 1'
  run "$SCRIPT" --status
  assert_open "Rosetta installed"
  stub uname '[ "${1:-}" = -m ] && echo x86_64 || echo Darwin'
  run "$SCRIPT" --status
  assert_done "Rosetta installed"
}

test_dotfiles_need_git_source() {
  rm -rf "$T/src/.git"
  run "$SCRIPT" --status
  assert_open "Dotfiles applied"
}

test_dotfiles_verify_skips_templates_and_scripts() {
  stub chezmoi "case \"\$1\" in source-path) echo $T/src ;; verify) [ \"\$2\" = --exclude=scripts,templates ] ;; *) exit 0 ;; esac"
  run "$SCRIPT" --status
  assert_done "Dotfiles applied"
}

test_brewfile_check_ignores_outdated() {
  stub brew "case \"\$1 \$2\" in 'bundle check') [ \"\$3\" = --no-upgrade ] ;; --prefix*) echo $T/brew ;; *) exit 0 ;; esac"
  run "$SCRIPT" --status
  assert_done "Brewfile packages installed"
}

test_gh_and_doppler_signed_out() {
  stub gh 'exit 1'; stub doppler 'exit 1'
  run "$SCRIPT" --status
  assert_open "GitHub CLI signed in"; assert_open "Doppler signed in"
}

test_server_flags_personal_logins() {
  stub gh 'echo "  - Token: gho_************************************" >&2; exit 0'
  stub doppler 'echo "{\"type\":\"cli\",\"name\":\"x\"}"'
  run "$SCRIPT_SERVER" --status
  assert_open "GitHub CLI without your personal login"; assert_open "Doppler without your personal login"
  run "$SCRIPT" --status
  assert_done "GitHub CLI signed in"; assert_done "Doppler signed in"
}

test_server_flags_doppler_personal_token() {
  stub doppler 'echo "{\"type\":\"personal\"}"'
  run "$SCRIPT_SERVER" --status
  assert_open "Doppler without your personal login"
}

test_server_gh_env_token_explained() {
  stub gh 'echo "  - Token: ghp_************************************" >&2; exit 0'
  printf 'y\nq\n' > "$T/answers"
  GH_TOKEN=x MAC_SETUP_TTY="$T/answers" run "$SCRIPT_SERVER"
  assert_has "GH_TOKEN or GITHUB_TOKEN"; assert_has "Unset GH_TOKEN/GITHUB_TOKEN first"
}

test_server_accepts_scoped_tokens_or_none() {
  stub gh 'echo "  - Token: github_pat_*************************" >&2; exit 0'
  stub doppler 'echo "{\"type\":\"service_token\"}"'
  run "$SCRIPT_SERVER" --status
  assert_done "GitHub CLI without your personal login"; assert_done "Doppler without your personal login"
  stub doppler 'echo "{\"type\":\"service_account\"}"'
  run "$SCRIPT_SERVER" --status
  assert_done "GitHub CLI without your personal login"; assert_done "Doppler without your personal login"
  stub gh 'exit 1'; stub doppler 'exit 1'
  run "$SCRIPT_SERVER" --status
  assert_done "GitHub CLI without your personal login"; assert_done "Doppler without your personal login"
}

test_tailscale_stopped() {
  stub tailscale 'echo "{ \"BackendState\": \"Stopped\" }"'
  run "$SCRIPT" --status
  assert_open "Tailscale connected"
}

test_tailscale_name_is_dns_label_not_hostname() {
  stub tailscale 'printf "{\n  \"BackendState\": \"Running\",\n  \"Self\": {\n    \"HostName\": \"Test-Mac\",\n    \"DNSName\": \"test-mac-1.example.ts.net.\",\n    \"Tags\": [\"tag:echo-admin\"]\n  }\n}\n"'
  run "$SCRIPT" --status
  assert_open "Tailscale name is test-mac"
}

test_tailscale_found_in_app_bundle() {
  rm "$STUBS/tailscale"
  mkdir -p "$MAC_SETUP_APPS/Tailscale.app/Contents/MacOS"
  printf '#!/bin/sh\nprintf "{ \\"BackendState\\": \\"Running\\" }\\n"\n' > "$MAC_SETUP_APPS/Tailscale.app/Contents/MacOS/Tailscale"
  chmod +x "$MAC_SETUP_APPS/Tailscale.app/Contents/MacOS/Tailscale"
  run "$SCRIPT" --status
  assert_done "Tailscale connected"
}

test_admin_tag_missing() {
  stub tailscale 'printf "{\n  \"BackendState\": \"Running\",\n  \"Self\": {\n    \"DNSName\": \"test-mac.example.ts.net.\",\n    \"Tags\": []\n  }\n}\n"'
  run "$SCRIPT" --status
  assert_open "Tailscale tag tag:echo-admin"
}

test_server_expects_core_tag() {
  run "$SCRIPT_SERVER" --status
  assert_open "Tailscale tag tag:echo-core"
}

test_server_flags_tailscale_app() {
  mkdir -p "$MAC_SETUP_APPS/Tailscale.app"
  run "$SCRIPT_SERVER" --status
  assert_open "No Tailscale app (servers use tailscaled)"
  run "$SCRIPT" --status
  assert_lacks "No Tailscale app (servers use tailscaled)"
}

test_server_tailscale_points_to_playbook() {
  stub tailscale 'echo "{ \"BackendState\": \"Stopped\" }"'
  printf 'q\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT_SERVER"
  assert_has "echo-core playbook"
  assert_lacks "Install the app, open it"
  assert_lacks "Do it now?"
}

test_workstation_tailscale_offers_action() {
  stub tailscale 'echo "{ \"BackendState\": \"Stopped\" }"'
  printf 'q\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Install the app, open it"
  assert_has "Do it now?"
}

test_btt_from_homebrew_is_flagged() {
  mkdir -p "$T/brew/Caskroom/bettertouchtool"
  run "$SCRIPT" --status
  assert_open "BetterTouchTool installed from folivora.ai"
}

test_btt_in_user_applications_is_moved() {
  rm -rf "$MAC_SETUP_APPS/BetterTouchTool.app"; mkdir -p "$HOME/Applications/BetterTouchTool.app"
  stub osascript 'exit 0'; stub pkill 'exit 0'; stub open 'exit 0'
  run "$SCRIPT" --status
  assert_open "BetterTouchTool installed from folivora.ai"
  printf 'y\n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "is in ~/Applications"
  assert_done "BetterTouchTool installed from folivora.ai"
  [ -d "$MAC_SETUP_APPS/BetterTouchTool.app" ] && [ ! -d "$HOME/Applications/BetterTouchTool.app" ] || fail "not moved"
}

test_btt_in_user_applications_from_homebrew_is_not_moved() {
  rm -rf "$MAC_SETUP_APPS/BetterTouchTool.app"; mkdir -p "$HOME/Applications/BetterTouchTool.app" "$T/brew/Caskroom/bettertouchtool"
  stub open 'exit 0'
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "(not Homebrew)"
  assert_lacks "is in ~/Applications"
}

test_btt_move_fails_reopens_old_copy() {
  rm -rf "$MAC_SETUP_APPS/BetterTouchTool.app"; mkdir -p "$HOME/Applications/BetterTouchTool.app"
  stub osascript 'exit 0'; stub pkill 'exit 0'; stub mv 'exit 1'
  stub open "echo \"opened \$1\""
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "opened $HOME/Applications/BetterTouchTool.app"
  [ -d "$HOME/Applications/BetterTouchTool.app" ] || fail "old copy gone"
}

test_streamdeck_7_is_flagged() {
  sed -i.bak 's/8\.0\.1/7.6.1/' "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents/Info.plist"
  rm "$MAC_SETUP_APPS/Elgato Stream Deck.app/Contents/Helpers/streamdeck-mcp"
  run "$SCRIPT" --status
  assert_open "Stream Deck 8 installed (for its MCP server)"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Stream Deck is 7.x"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Stream Deck 8 installed (for its MCP server)"
}

test_btt_preset_missing() {
  has_python || return 0
  stub osascript 'echo "no triggers"'
  run "$SCRIPT" --status
  assert_open "BetterTouchTool preset imported"
}

test_btt_preset_import_out_of_date() {
  has_python || return 0
  # An import from before the preset gained a shortcut: BTT has other triggers, not that one.
  stub osascript 'echo "[{\"BTTTriggerClass\": \"BTTTriggerTypeKeyboardShortcut\", \"BTTShortcutKeyCode\": 13, \"BTTShortcutModifierKeys\": 1179648}]"'
  run "$SCRIPT" --status
  assert_open "BetterTouchTool preset imported"
}

test_btt_move_resize_keys_differ() {
  has_python || return 0
  # shiftMove is off in the preset, so BTT not storing it is fine; optMove stored as 0 differs.
  printf '%s' '{"BTTGeneralSettings":{"cmdMove":true,"optMove":true,"shiftMove":false},"BTTPresetContent":[]}' > "$T/src/macos/btt/Default.bttpreset"
  stub defaults 'case "$*" in *BetterTouchTool\ cmdMove*) echo 1 ;; *BetterTouchTool\ optMove*) echo 0 ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_open "BetterTouchTool preset imported"
  # A modifier the preset turns off still on in BTT (an import from before the preset changed).
  stub defaults 'case "$*" in *BetterTouchTool*) echo 1 ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_open "BetterTouchTool preset imported"
  # Modifiers the preset doesn't list count as off.
  stub defaults 'case "$*" in *BetterTouchTool\ cmdMove*|*BetterTouchTool\ optMove*) echo 1 ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_done "BetterTouchTool preset imported"
}

test_btt_mcp_off() {
  stub nc 'case "$*" in *64832*) exit 1 ;; *) exit 0 ;; esac'
  run "$SCRIPT" --status
  assert_open "BetterTouchTool MCP server on"
}

test_capslock_remapped() {
  has_python || return 0
  # System Settings > Modifier Keys: the built-in keyboard's (0-0) and a disconnected keyboard's
  # Caps Lock go to No Action; the Keychron maps Caps Lock to itself (set back) and Control to
  # Command, neither of which counts.
  cat > "$T/prefs.plist" <<'K'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.keyboard.modifiermapping.0-0-0</key>
<array><dict><key>HIDKeyboardModifierMappingDst</key><integer>30064771072</integer>
<key>HIDKeyboardModifierMappingSrc</key><integer>30064771129</integer></dict></array>
<key>com.apple.keyboard.modifiermapping.13364-53296-0</key>
<array><dict><key>HIDKeyboardModifierMappingDst</key><integer>30064771129</integer>
<key>HIDKeyboardModifierMappingSrc</key><integer>30064771129</integer></dict>
<dict><key>HIDKeyboardModifierMappingDst</key><integer>30064771299</integer>
<key>HIDKeyboardModifierMappingSrc</key><integer>30064771296</integer></dict></array>
<key>com.apple.keyboard.modifiermapping.1133-50475-0</key>
<array><dict><key>HIDKeyboardModifierMappingDst</key><integer>30064771072</integer>
<key>HIDKeyboardModifierMappingSrc</key><integer>30064771129</integer></dict></array>
</dict></plist>
K
  # Services first, then Devices with narrower columns (whose rows mustn't be read with the
  # Services offsets); the built-in keyboard shares 0-0 with a non-keyboard service.
  cat > "$T/hidlist" <<'K'
Services:
VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class                                Product                            UserClass               Built-In 
0x0      0x0       0x0        65280     3     0x10000103c FIFO      AppleHIDTransportHIDDevice           PMU ildo2                          (null)                  1        
0x0      0x0       0xac       1         6     0x100001047 FIFO      AppleHIDKeyboardEventDriverV2        Apple Internal Keyboard / Trackpad (null)                  1        
0x3434   0xd030    0x20342300 1         6     0x1000b32d0 USB       AppleUserHIDEventService             Keychron Link                      AppleUserHIDEventDriver 0        
Devices:
VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class                 Product                            UserClass
0x0      0x0       0xac       1         6     0x100001037 FIFO      AppleHIDTransportHIDDevice Apple Internal Keyboard / Trackpad (null)
K
  stub defaults "case \"\$*\" in *export\ -g*) cat $T/prefs.plist ;; *) exit 1 ;; esac"
  # hidutil's live mapping (BTT's own Caps Lock remap, on every keyboard) is ignored.
  stub hidutil "case \"\$1\" in list) cat $T/hidlist ;; *) echo 'HIDKeyboardModifierMappingSrc = 30064771129' ;; esac"
  run "$SCRIPT" --status
  assert_open "Caps Lock reaches BTT's Hyper key"
  # Run interactively, it stops at this step (the first one open) and names the keyboard, and
  # not the disconnected one.
  printf 'q\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Caps Lock is remapped on: Apple Internal Keyboard / Trackpad. BTT"
  # Can't tell: open, not done (Python fails; the settings can't be read; hidutil fails).
  MAC_SETUP_PYTHON=/nonexistent run "$SCRIPT" --status
  assert_open "Caps Lock reaches BTT's Hyper key"
  stub defaults 'exit 1'
  run "$SCRIPT" --status
  assert_open "Caps Lock reaches BTT's Hyper key"
  stub defaults "case \"\$*\" in *export\ -g*) cat $T/prefs.plist ;; *) exit 1 ;; esac"
  stub hidutil 'exit 1'
  run "$SCRIPT" --status
  assert_open "Caps Lock reaches BTT's Hyper key"
  # The built-in keyboard set back: the disconnected keyboard's remap alone doesn't count.
  stub hidutil "case \"\$1\" in list) cat $T/hidlist ;; esac"
  "${MAC_SETUP_PYTHON:-python3}" - "$T/prefs.plist" <<'P'
import plistlib, sys
p = sys.argv[1]; d = plistlib.load(open(p, "rb"))
d.pop("com.apple.keyboard.modifiermapping.0-0-0")
plistlib.dump(d, open(p, "wb"))
P
  run "$SCRIPT" --status
  assert_done "Caps Lock reaches BTT's Hyper key"
}

test_raycast_backup_missing() {
  # Another Mac's export doesn't count; nor does one from this Mac older than a week.
  mkdir -p "$MAC_SETUP_ONEDRIVE/Apps/Mac app exports/Raycast/Other-Mac"
  mv "$MAC_SETUP_ONEDRIVE/Apps/Mac app exports/Raycast/Test-Mac/Raycast.rayconfig" "$MAC_SETUP_ONEDRIVE/Apps/Mac app exports/Raycast/Other-Mac/"
  run "$SCRIPT" --status
  assert_open "Raycast exports weekly to OneDrive"
  touch -t 202001010000 "$MAC_SETUP_ONEDRIVE/Apps/Mac app exports/Raycast/Test-Mac/old.rayconfig"
  run "$SCRIPT" --status
  assert_open "Raycast exports weekly to OneDrive"
}

test_m365_admin_signed_in() {
  run "$SCRIPT" --status
  assert_done "Generate TAP: echo-m365 signed in as its admin account"
  # Signed in as the daily account: New-Tap would ask Graph for a TAP for itself.
  echo '{"username":"daily@example.com","tenantId":"tid-1"}' > "$HOME/.mg/mg.authrecord.tid-1.json"
  run "$SCRIPT" --status
  assert_open "Generate TAP: echo-m365 signed in as its admin account"
  # MSAL's spacing and UPN case don't matter; tabs and double quotes in tenant.psd1 are read.
  printf '{"username": "Admin@Example.com", "tenantId": "tid-1"}' > "$HOME/.mg/mg.authrecord.tid-1.json"
  printf '@{\n\tTenantId = "tid-1"\n\tAdminAccount = "admin@example.com"\n}\n' > "$MAC_SETUP_ECHO_M365/tenant.psd1"
  run "$SCRIPT" --status
  assert_done "Generate TAP: echo-m365 signed in as its admin account"
  rm -f "$HOME/.mg/mg.authrecord.tid-1.json"
  run "$SCRIPT" --status
  assert_open "Generate TAP: echo-m365 signed in as its admin account"
  rm -f "$MAC_SETUP_ECHO_M365/tenant.psd1"
  run "$SCRIPT" "--status"
  assert_open "Generate TAP: echo-m365 signed in as its admin account"
}

test_m365_admin_not_on_servers() {
  echo '{"username":"daily@example.com","tenantId":"tid-1"}' > "$HOME/.mg/mg.authrecord.tid-1.json"
  run "$SCRIPT_SERVER" --status
  assert_has "Role: server"; assert_done "Homebrew installed"   # it ran
  assert_lacks "Generate TAP: echo-m365 signed in as its admin account"
}

test_manual_steps_start_open() {
  rm -rf "$XDG_STATE_HOME/mac-setup"
  run "$SCRIPT" --status
  assert_open "FileVault key saved to 1Password"; assert_open "Activation Lock code saved to 1Password"
  assert_open "Fusion signed in or activated"; assert_open "Claude signed in or activated"
  assert_open "Chrome signed in to your Google profile"; assert_open "1Password connected to the browser"
  assert_open "1Password Quick Access on Cmd+Shift+Space"; assert_open "AutoFill from 1Password only (Apple Passwords off)"
  assert_open "Stream Deck export restored"; assert_open "BetterDisplay export restored"
  assert_open "Bartender export restored"
  assert_lacks "BetterMouse export restored"
  assert_open "Virtual machines moved"; assert_open "Ninja Remote Screen Recording approved"
  assert_open "First Ninja Backup run succeeded"; assert_done "Ninja Backup deployed to this Mac"
  assert_open "Raycast Cloud Sync on"; assert_open "Raycast per-Mac settings set"
  assert_open "Zoom video shortcut is ⌃⇧⌘V"; assert_open "Desktop widgets placed"; assert_open "Finder sidebar favorites set"
  assert_open "Quad Remesher signed in or activated"
  assert_open "Stream Deck allowed device control and the local network"
  assert_done "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"   # read from Bartender
  assert_has "35 step(s) left"
}

test_workstation_apps_missing() {
  stub brew "case \"\$1 \$2\" in 'bundle check') case \"\$*\" in *Brewfile.workstation*) exit 1 ;; esac ;; --prefix*) echo $T/brew ;; esac; exit 0"
  run "$SCRIPT" --status
  assert_open "Workstation apps installed"; assert_done "Brewfile packages installed"
}

test_workstation_apps_skip_self_managed() {
  # bundle check passes only when brew-why's skip list reaches it.
  stub brew "case \"\$1 \$2\" in 'bundle check') case \"\$*\" in *Brewfile.workstation*) [ \"\$HOMEBREW_BUNDLE_CASK_SKIP\" = onedrive ] ;; esac ;; --prefix*) echo $T/brew ;; esac; exit 0"
  stub brew-why '[ "$1" = --skip ] && echo onedrive'
  run "$SCRIPT" --status
  assert_done "Workstation apps installed"
}

test_workstation_apps_help_has_brew_why() {
  stub brew "case \"\$1 \$2\" in 'bundle check') case \"\$*\" in *Brewfile.workstation*) exit 1 ;; esac ;; --prefix*) echo $T/brew ;; esac; exit 0"
  stub brew-why 'echo "utm: UTM 4.7.4 is installed outside Homebrew (cask: 5.0.9). To let Homebrew replace and manage it: brew install --cask --force utm"'
  printf 'q\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "    utm: UTM 4.7.4 is installed outside Homebrew"; assert_has "brew install --cask --force utm"
}

test_vendor_app_missing_lists_its_site() {
  rm -rf "$MAC_SETUP_APPS/HueForge.app"
  run "$SCRIPT" --status
  assert_open "HueForge installed"; assert_done "Festivitas installed"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Download it from https://shop.thehueforge.com/apps/download"
}

test_vendor_app_installs_from_download() {
  rm -rf "$MAC_SETUP_APPS/HueForge.app"
  touch "$MAC_SETUP_DOWNLOADS/HueForge_MacOS_v0.9.4.4.zip" "$MAC_SETUP_DOWNLOADS/HugeForgePlugin_MacOS_1.2.0.zip"
  # ditto: unzipping makes the app; copying copies it.
  stub ditto 'if [ "$1" = -x ]; then mkdir -p "$4/HueForge.app"; else cp -R "$1" "$2"; fi'
  printf 'y\n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Found HueForge_MacOS_v0.9.4.4.zip in Downloads"
  [ -d "$MAC_SETUP_APPS/HueForge.app" ] || fail "HueForge.app wasn't installed"
}

test_vendor_downloads_match_their_apps() {
  # The real download names; each app must find its own file and nothing else.
  for f in Cursorful-Mac-1.2.0-Installer.dmg "EXStar Hub_v2.1.0-11_Release.pkg" Festivitas-1.9.4.zip \
           FlatForgePlugin_MacOS_1.2.1.zip HueForge_MacOS_v0.9.4.4.zip HugeForgePlugin_MacOS_1.2.0.zip \
           MASSO_Link-2.15.0-macOS-AppleSilicon.dmg OpenSCAD-2026.11-RC0.dmg 3DxWare10-10-9-1.dmg "file 3d.zip" \
           "Nomad mac 2.13.dmg"; do
    touch "$MAC_SETUP_DOWNLOADS/$f"
  done
  for a in 1Password OpenSCAD Festivitas Cursorful HueForge "MASSO Link" "EXStar Hub" 3DconnexionSettings Nomad; do rm -rf "$MAC_SETUP_APPS/$a.app"; done
  printf 'n\ns\nn\ns\nn\ns\nn\ns\nn\ns\nn\ns\nn\ns\nn\ns\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Found OpenSCAD-2026.11-RC0.dmg"; assert_has "Found Festivitas-1.9.4.zip"
  assert_has "Found Cursorful-Mac-1.2.0-Installer.dmg"; assert_has "Found HueForge_MacOS_v0.9.4.4.zip"
  assert_has "Found MASSO_Link-2.15.0-macOS-AppleSilicon.dmg"; assert_has "Found EXStar Hub_v2.1.0-11_Release.pkg"
  assert_has "Found 3DxWare10-10-9-1.dmg"; assert_has "Found Nomad mac 2.13.dmg"
}

test_vendor_dmg_copies_app_and_ejects() {
  rm -rf "$MAC_SETUP_APPS/OpenSCAD.app"
  touch "$MAC_SETUP_DOWNLOADS/OpenSCAD-2026.11-RC0.dmg"
  # hdiutil attach puts OpenSCAD.app at the mountpoint; detach is logged.
  stub hdiutil "case \"\$1\" in attach) shift; while [ \"\$1\" != -mountpoint ]; do shift; done; mkdir -p \"\$2/OpenSCAD.app\" ;; detach) echo detach >> \"$T/hdiutil.log\" ;; esac"
  stub ditto 'cp -R "$1" "$2"'
  printf 'y\n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  [ -d "$MAC_SETUP_APPS/OpenSCAD.app" ] || fail "OpenSCAD.app wasn't installed"
  grep -q detach "$T/hdiutil.log" || fail "the DMG wasn't ejected"
}

test_vendor_pkg_download_uses_installer() {
  rm -rf "$MAC_SETUP_APPS/EXStar Hub.app"
  touch "$MAC_SETUP_DOWNLOADS/EXStar Hub_v2.1.0-11_Release.pkg"
  stub sudo "echo \"sudo \$*\" >> \"$T/sudo.log\""
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -q "installer -pkg $MAC_SETUP_DOWNLOADS/EXStar Hub_v2.1.0-11_Release.pkg" "$T/sudo.log" || fail "installer wasn't run on the pkg"
}

test_hueforge_plugins_step() {
  rm -f "$XDG_STATE_HOME/mac-setup/hueforge_plugins"
  run "$SCRIPT" --status
  assert_open "HueForge plugins installed (FlatForge, HugeForge)"
  run "$SCRIPT_SERVER" --status
  assert_lacks "○ HueForge plugins"
}

test_op_ssh_agent_off() {
  rm -f "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
  run "$SCRIPT" --status
  assert_open "1Password SSH agent on"
  run "$SCRIPT_SERVER" --status
  assert_lacks "1Password SSH agent on"
}

test_app_prefs_differ_lists_apps() {
  stub app-prefs '[ "$1" = diff ] && echo "  com.surteesstudios.Bartender: MenuBarStyle"; exit 1'
  run "$SCRIPT" --status
  assert_open "Saved app settings applied"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "com.surteesstudios.Bartender: MenuBarStyle"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Saved app settings applied"
}

test_spacemouse_settings_differ() {
  stub 3dx-sync 'exit 1'
  run "$SCRIPT" --status
  assert_open "SpaceMouse settings applied"
  run "$SCRIPT_SERVER" --status
  assert_lacks "SpaceMouse settings applied"
}

# A missing printer is added driverless (IPP Everywhere) with its saved address; servers skip it.
test_printer_missing_is_added() {
  printf 'device for Rollo_X1040: dnssd://b\n' > "$T/lpstat"
  run "$SCRIPT" --status
  assert_rc 1; assert_open "Printer EPSON ET-3850 added"; assert_done "Printer Rollo X1040 added"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Printer EPSON ET-3850 added"
  stub lpadmin "echo \"\$*\" >> $T/lpadmin.log; echo \"device for \$2: \$7\" >> $T/lpstat"
  printf 'y\n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "driverless (IPP Everywhere)"
  grep -qxF -- "-p EPSON_ET_3850_Series -E -D EPSON ET-3850 -v dnssd://EPSON%20ET-3850%20Series._ipps._tcp.local./?uuid=cfe92100-67c4-11d4-a45f-dccd2f45a193 -m everywhere -o printer-is-shared=false" "$T/lpadmin.log" ||
    fail "lpadmin: $(cat "$T/lpadmin.log" 2>/dev/null)"
  assert_done "Printer EPSON ET-3850 added"
}

test_printer_add_failure_says_what_to_do() {
  printf 'device for Rollo_X1040: dnssd://b\n' > "$T/lpstat"
  stub lpadmin 'echo "lpadmin: Unable to connect" >&2; exit 1'
  printf 'y\ns\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "lpadmin failed. If the printer is on and reachable, run it again with sudo."
  run "$SCRIPT" --status
  assert_open "Printer EPSON ET-3850 added"
}

# Set by hand (no supported way to write the favorites); the help lists them, with Google
# Drive's folder when it's signed in.
test_finder_sidebar_is_manual_and_lists_favorites() {
  rm -f "$XDG_STATE_HOME/mac-setup/finder_sidebar"
  run "$SCRIPT" --status
  assert_open "Finder sidebar favorites set"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Finder sidebar favorites set"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Home (~), ~/src, Applications, Desktop, Downloads, iCloud Drive, OneDrive - Unstable Studios (~/Library/CloudStorage/OneDrive-UnstableStudios)"
  assert_has "Google Drive (not signed in yet"
  assert_has "Remove Recents, AirDrop and Documents"
  mkdir -p "$HOME/Library/CloudStorage/GoogleDrive-me@example.com/My Drive"
  printf 'n\ny\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Google Drive (~/Library/CloudStorage/GoogleDrive-me@example.com/My Drive)."
  assert_done "Finder sidebar favorites set"
}

test_gridfinity_missing() {
  rm -rf "$MAC_SETUP_APPS/Gridfinity Studio.app"
  run "$SCRIPT" --status
  assert_open "Gridfinity Studio installed"
}

test_login_app_not_running() {
  mkdir -p "$MAC_SETUP_APPS/AltTab.app"
  stub pgrep "echo \"\$*\" >> '$T/pgrep'; case \"\$*\" in *AltTab.app*) exit 1 ;; *) exit 0 ;; esac"
  stub open "echo \"open \$*\" >> '$T/opened'"
  run "$SCRIPT" --status
  grep -qxF -- "-u $(id -u) -f $MAC_SETUP_APPS/AltTab.app/Contents/MacOS/" "$T/pgrep" || fail "pgrep pattern for AltTab: $(grep AltTab "$T/pgrep")"
  assert_open "AltTab running (opened once, starts at login)"
  assert_done "Bartender 7 running (opened once, starts at login)"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Approve Screen Recording (window thumbnails) when macOS asks"
  grep -qF "open -a $MAC_SETUP_APPS/AltTab.app" "$T/opened" || fail "act didn't open AltTab"
}

test_login_app_not_installed() {
  rm -rf "$MAC_SETUP_APPS/BetterDisplay.app"
  stub pgrep "case \"\$*\" in *BetterDisplay.app*) exit 1 ;; *) exit 0 ;; esac"
  stub open "echo \"open \$*\" >> '$T/opened'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "BetterDisplay isn't installed yet"
  assert_lacks "Approve"
  ! grep -qF "BetterDisplay.app" "$T/opened" 2>/dev/null || fail "opened a missing app"
}

test_fusion_addin_missing_opens_its_store_page() {
  rm -rf "$FUSION_PLUGINS/SendCutSend.bundle"
  run "$SCRIPT" --status
  assert_open "Fusion add-in SendCutSend installed"
  stub open "echo \"open \$*\" >> '$T/opened'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "https://marketplace.autodesk.com/apps/b3857552-8436-44e5-8b5a-1b1bdbb99e51"
  grep -qxF "open https://marketplace.autodesk.com/apps/b3857552-8436-44e5-8b5a-1b1bdbb99e51" "$T/opened" ||
    fail "act didn't open the store page"
}

test_fusion_addin_found_in_any_plugin_folder() {
  rm -rf "$FUSION_PLUGINS/SendCutSend.bundle"
  for d in "$HOME/Library/Application Support/Autodesk/Application Plugins" \
           "$MAC_SETUP_LIBRARY/Application Support/Autodesk/ApplicationPlugins" \
           "$HOME/Library/Containers/com.autodesk.mas.fusion360/Data/Library/Application Support/Autodesk/ApplicationPlugins"; do
    mkdir -p "$d/SendCutSend.bundle"
    run "$SCRIPT" --status
    assert_done "Fusion add-in SendCutSend installed"
    rm -rf "$d/SendCutSend.bundle"
  done
}

test_fusion_addin_needs_its_own_bundle() {
  rm -rf "$FUSION_PLUGINS/SendCutSend.bundle"
  mkdir -p "$FUSION_PLUGINS/SendCutSend Helper.bundle"
  run "$SCRIPT" --status
  assert_open "Fusion add-in SendCutSend installed"
}

test_fusion_addins_left_out_on_servers() {
  rm -rf "$FUSION_PLUGINS/SendCutSend.bundle"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Fusion add-in SendCutSend"
}

test_fusion_addin_pkg_installs_for_the_user() {
  rm -rf "$FUSION_PLUGINS/MapBoardsPro.bundle"
  touch "$MAC_SETUP_DOWNLOADS/MapBoardsPro_macos.pkg" "$MAC_SETUP_DOWNLOADS/SaveAsSVG_macos.pkg"
  stub installer "echo \"installer \$*\" >> '$T/installer.log'"
  stub sudo "echo \"sudo \$*\" >> '$T/sudo.log'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "found MapBoardsPro_macos.pkg in"
  grep -qxF "installer -pkg $MAC_SETUP_DOWNLOADS/MapBoardsPro_macos.pkg -target CurrentUserHomeDirectory" "$T/installer.log" ||
    fail "installer wasn't run for the current user"
  [ ! -f "$T/sudo.log" ] || fail "asked for sudo"
  [ -f "$MAC_SETUP_ONEDRIVE/Apps/Installers/MapBoardsPro_macos.pkg" ] || fail "didn't keep a copy in OneDrive"
  [ ! -e "$MAC_SETUP_ONEDRIVE/Apps/Installers/SaveAsSVG_macos.pkg" ] || fail "copied an add-in that wasn't installed"
}

test_fusion_addin_pkg_falls_back_to_all_users() {
  rm -rf "$FUSION_PLUGINS/SendCutSend.bundle"
  touch "$MAC_SETUP_DOWNLOADS/SendCutSend_macos.pkg"
  stub installer 'exit 1'
  stub sudo "echo \"sudo \$*\" >> '$T/sudo.log'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -qxF "sudo installer -pkg $MAC_SETUP_DOWNLOADS/SendCutSend_macos.pkg -target /" "$T/sudo.log" || fail "no fallback to an all-users install"
}

test_fusion_addin_from_onedrive_is_not_copied_again() {
  rm -rf "$FUSION_PLUGINS/SaveAsSVG.bundle" "$MAC_SETUP_ONEDRIVE"
  touch "$MAC_SETUP_DOWNLOADS/SaveAsSVG_macos.pkg"
  stub installer 'exit 0'
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_lacks "Kept a copy"
  [ ! -d "$MAC_SETUP_ONEDRIVE" ] || fail "made a OneDrive folder on a Mac without OneDrive"
}

test_fusion_addin_zip_without_bundle() {
  rm -rf "$FUSION_PLUGINS/QuadRemesher_Fusion360.bundle"
  touch "$MAC_SETUP_DOWNLOADS/QuadRemesher_1.4.3_Fusion360_macOS.zip"
  stub ditto 'mkdir -p "$4/readme"'
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "No add-in bundle in QuadRemesher_1.4.3_Fusion360_macOS.zip"
  [ ! -e "$MAC_SETUP_ONEDRIVE/Apps/Installers/QuadRemesher_1.4.3_Fusion360_macOS.zip" ] || fail "kept a copy of a failed install"
}

test_fusion_addin_installs_from_onedrive_copy() {
  rm -rf "$FUSION_PLUGINS/ShaperUtilities.bundle"
  mkdir -p "$MAC_SETUP_ONEDRIVE/Apps/Installers"
  touch "$MAC_SETUP_ONEDRIVE/Apps/Installers/ShaperUtilities_1.9.0_signed_macos.pkg"
  stub installer "echo \"installer \$*\" >> '$T/installer.log'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -qF "ShaperUtilities_1.9.0_signed_macos.pkg -target CurrentUserHomeDirectory" "$T/installer.log" ||
    fail "didn't install from the OneDrive copy"
}

test_fusion_addin_zip_copies_its_bundle() {
  rm -rf "$FUSION_PLUGINS/QuadRemesher_Fusion360.bundle"
  touch "$MAC_SETUP_DOWNLOADS/QuadRemesher_1.4.3_Fusion360_macOS.zip" "$MAC_SETUP_DOWNLOADS/QuadRemesher_1.4.3_BlenderBridge_macOS.zip"
  # ditto: unzipping makes the bundle (and the Mac resource-fork folder); copying copies it.
  stub ditto 'if [ "$1" = -x ]; then mkdir -p "$4/__MACOSX/QuadRemesher_Fusion360.bundle" "$4/QuadRemesher_Fusion360.bundle/Contents"; else cp -R "$1" "$2"; fi'
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "found QuadRemesher_1.4.3_Fusion360_macOS.zip"
  [ -d "$FUSION_PLUGINS/QuadRemesher_Fusion360.bundle/Contents" ] || fail "the bundle wasn't copied"
}

test_fusion_addin_quad_remesher_old_bundle_name() {
  rm -rf "$FUSION_PLUGINS/QuadRemesher_Fusion360.bundle"
  mkdir -p "$FUSION_PLUGINS/QuadRemesher_F360.bundle"
  run "$SCRIPT" --status
  assert_done "Fusion add-in Quad Remesher installed"
}

test_fusion_addin_quad_remesher_points_to_email_link() {
  rm -rf "$FUSION_PLUGINS/QuadRemesher_Fusion360.bundle"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "https://exoside.com/quadremesher/quadremesher-download/ (enter your purchase email"
}

test_blender_addon_installs_through_blender() {
  rm -rf "$HOME/Library/Application Support/Blender"
  run "$SCRIPT" --status
  assert_open "Blender add-on Quad Remesher installed"
  touch "$MAC_SETUP_DOWNLOADS/QuadRemesher_1.4.3_BlenderBridge_macOS.zip"
  mkdir -p "$MAC_SETUP_APPS/Blender.app/Contents/MacOS"
  printf '#!/bin/sh\necho "$@" > "%s/blender.log"\nmkdir -p "$HOME/Library/Application Support/Blender/5.3/scripts/addons/quad_remesher_1_4"\n' "$T" \
    > "$MAC_SETUP_APPS/Blender.app/Contents/MacOS/Blender"
  chmod +x "$MAC_SETUP_APPS/Blender.app/Contents/MacOS/Blender"
  printf 'y\n\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -qF -- "-b --python-exit-code 1 --python-expr" "$T/blender.log" || fail "Blender wasn't run headless"
  grep -qF -- "-- quad_remesher_ $MAC_SETUP_DOWNLOADS/QuadRemesher_1.4.3_BlenderBridge_macOS.zip" "$T/blender.log" || fail "Blender didn't get the zip"
  assert_done "Blender add-on Quad Remesher installed"
  [ -f "$MAC_SETUP_ONEDRIVE/Apps/Installers/QuadRemesher_1.4.3_BlenderBridge_macOS.zip" ] || fail "didn't keep a copy in OneDrive"
}

test_blender_addon_failure_says_why() {
  rm -rf "$HOME/Library/Application Support/Blender"
  touch "$MAC_SETUP_DOWNLOADS/QuadRemesher_1.4.3_BlenderBridge_macOS.zip"
  mkdir -p "$MAC_SETUP_APPS/Blender.app/Contents/MacOS"
  printf '#!/bin/sh\necho "AssertionError: no add-on module found" >&2\nexit 1\n' > "$MAC_SETUP_APPS/Blender.app/Contents/MacOS/Blender"
  chmod +x "$MAC_SETUP_APPS/Blender.app/Contents/MacOS/Blender"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Blender couldn't install it:"; assert_has "AssertionError: no add-on module found"
  [ ! -e "$MAC_SETUP_ONEDRIVE/Apps/Installers/QuadRemesher_1.4.3_BlenderBridge_macOS.zip" ] || fail "kept a copy of a failed install"
}

test_blender_addon_counts_only_the_installed_version() {
  rm -rf "$HOME/Library/Application Support/Blender"
  mkdir -p "$HOME/Library/Application Support/Blender/4.2/scripts/addons/quad_remesher_1_4"
  printf '<dict>\n\t<key>CFBundleShortVersionString</key>\n\t<string>5.3.0</string>\n</dict>\n' > "$MAC_SETUP_APPS/Blender.app/Info.plist.tmp"
  mkdir -p "$MAC_SETUP_APPS/Blender.app/Contents"; mv "$MAC_SETUP_APPS/Blender.app/Info.plist.tmp" "$MAC_SETUP_APPS/Blender.app/Contents/Info.plist"
  run "$SCRIPT" --status
  assert_open "Blender add-on Quad Remesher installed"
  mkdir -p "$HOME/Library/Application Support/Blender/5.3/scripts/addons/quad_remesher_1_4"
  run "$SCRIPT" --status
  assert_done "Blender add-on Quad Remesher installed"
}

test_blender_addon_waits_for_blender() {
  rm -rf "$HOME/Library/Application Support/Blender" "$MAC_SETUP_APPS/Blender.app"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Blender isn't installed yet"
}

test_blender_addons_left_out_on_servers() {
  rm -rf "$HOME/Library/Application Support/Blender"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Blender add-on"
}

test_login_apps_left_out_on_servers() {
  stub pgrep 'exit 1'
  run "$SCRIPT_SERVER" --status
  assert_lacks "AltTab running"
}

test_settings_differ_shows_diff() {
  stub mac-defaults '[ "$1" = --diff ] && echo "  com.apple.dock autohide: 0 (want true)"; exit 1'
  run "$SCRIPT" --status
  assert_open "macOS settings and Dock"
  printf 'n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "com.apple.dock autohide: 0 (want true)"
}

test_default_browser_safari() {
  stub defaults 'printf "    {\n        LSHandlerRoleAll = \"com.apple.safari\";\n        LSHandlerURLScheme = http;\n    },\n    {\n        LSHandlerRoleAll = \"com.google.chrome\";\n        LSHandlerURLScheme = mailto;\n    },\n"'
  run "$SCRIPT" --status
  assert_open "Default browser is Chrome"
}

test_widgets_step_opens_desktop_settings() {
  rm -f "$XDG_STATE_HOME/mac-setup/widgets"
  stub open "echo \"open \$*\" >> '$T/opened'"
  printf 'y\ny\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Edit Widgets"; assert_has "All done."
  grep -q 'com.apple.Desktop-Settings.extension' "$T/opened" || fail "Desktop & Dock settings not opened"
  [ -f "$XDG_STATE_HOME/mac-setup/widgets" ] || fail "widgets not remembered"
}

test_server_skips_workstation_steps() {
  rm -rf "$MAC_SETUP_APPS"/*.app "$XDG_STATE_HOME/mac-setup/licences" "$XDG_STATE_HOME/mac-setup/widgets"
  stub defaults 'exit 1'
  stub mac-defaults 'echo "  Dock: dockutil not installed"; exit 1'
  stub brew "case \"\$*\" in *Brewfile.workstation*) exit 1 ;; --prefix) echo $T/brew ;; esac; exit 0"
  run "$SCRIPT_SERVER" --status
  assert_has "Role: server"; assert_done "Homebrew installed"   # it ran
  assert_lacks "Workstation apps installed"; assert_lacks "HueForge installed"
  assert_lacks "Gridfinity Studio installed"; assert_lacks "Slack signed in or activated"
  assert_lacks "Default browser is Chrome"
  assert_lacks "BetterTouchTool installed from folivora.ai"
  assert_lacks "macOS settings and Dock"; assert_lacks "Desktop widgets placed"
}

# ---- mac-defaults ------------------------------------------------------------------

DEFAULTS_SCRIPT="$HERE/../dot_local/bin/executable_mac-defaults"

# A fake `defaults` that stores values in files, and a fake dockutil with a Dock list.
fake_prefs() {
  mkdir -p "$T/prefs"
  stub defaults "f=\"$T/prefs/\$2.\${3:-}\"; case \"\$1\" in
    read) if [ -z \"\${3:-}\" ] && [ -f \"\$2\" ]; then cat \"\$2\"; elif [ -f \"\$f\" ]; then cat \"\$f\"; else exit 1; fi ;;
    import) cp \"\$3\" \"$T/prefs/\$2.\" ;;
    export) cp \"$T/prefs/\$2.\" \"\$3\" ;;
    write) v=\"\$5\"; [ \"\$v\" = true ] && v=1; [ \"\$v\" = false ] && v=0; echo \"\$v\" > \"\$f\" ;;
  esac"
  stub killall 'exit 0'
  : > "$T/dock"
  stub dockutil "case \"\$1\" in
    --list) while IFS= read -r n; do printf '%s\tfile:///x/\tpersistentApps\tplist\tid\n' \"\$n\"; done < $T/dock
            while IFS= read -r n; do printf '%s\tfile:///x/\tpersistentOthers\tplist\tid\n' \"\$n\"; done < $T/dock-others ;;
    --remove) : > $T/dock; : > $T/dock-others ;;
    --add) case \"\$2\" in *.app) basename \"\$2\" .app >> $T/dock ;; *) basename \"\$2\" >> $T/dock-others ;; esac ;;
  esac"
  : > "$T/dock-others"
  for a in "Google Chrome" Mail Ghostty; do mkdir -p "$MAC_SETUP_APPS/$a.app"; done
  mkdir -p "$T/Downloads"
  export MAC_DEFAULTS_DOCK_FOLDERS="$T/Downloads"
  echo "shortcuts-v1" > "$T/shortcuts.plist"
  export MAC_DEFAULTS_SHORTCUTS="$T/shortcuts.plist"
}

test_defaults_check_fails_then_apply_fixes_it() {
  fake_prefs
  run "$DEFAULTS_SCRIPT" --check; assert_rc 1
  run "$DEFAULTS_SCRIPT"; assert_rc 0
  run "$DEFAULTS_SCRIPT" --check; assert_rc 0
}

test_defaults_dock_skips_missing_apps_in_order() {
  fake_prefs
  rm -rf "$MAC_SETUP_APPS/1Password.app"   # the default set has it; this test wants it missing
  run "$DEFAULTS_SCRIPT" --dock
  assert_has "left out of the Dock"
  [ "$(paste -sd, - < "$T/dock")" = "Google Chrome,Mail,Ghostty" ] || fail "dock order: $(paste -sd, - < "$T/dock")"
}

test_defaults_diff_names_the_setting() {
  fake_prefs
  "$RUN_BASH" "$DEFAULTS_SCRIPT" >/dev/null 2>&1
  echo 0 > "$T/prefs/com.apple.dock.autohide"
  run "$DEFAULTS_SCRIPT" --diff
  assert_has "com.apple.dock autohide: 0 (want true)"; assert_lacks "tilesize"
}

test_defaults_shortcuts_applied_and_checked() {
  fake_prefs
  run "$DEFAULTS_SCRIPT" --check; assert_rc 1
  "$RUN_BASH" "$DEFAULTS_SCRIPT" >/dev/null 2>&1
  [ "$(cat "$T/prefs/com.apple.symbolichotkeys." 2>/dev/null)" = shortcuts-v1 ] || fail "shortcuts not imported"
  run "$DEFAULTS_SCRIPT" --check; assert_rc 0
  echo changed > "$T/prefs/com.apple.symbolichotkeys."
  run "$DEFAULTS_SCRIPT" --diff; assert_has "Keyboard shortcuts differ"
}

test_defaults_finds_shortcuts_via_chezmoi_source_dir() {
  # Regression: inside `chezmoi apply`, `chezmoi source-path` is empty and shortcuts were skipped.
  fake_prefs
  unset MAC_DEFAULTS_SHORTCUTS
  stub chezmoi 'exit 0'
  mkdir -p "$T/src/macos"; echo shortcuts-v2 > "$T/src/macos/symbolichotkeys.plist"
  CHEZMOI_SOURCE_DIR="$T/src" run "$DEFAULTS_SCRIPT"
  [ "$(cat "$T/prefs/com.apple.symbolichotkeys." 2>/dev/null)" = shortcuts-v2 ] || fail "shortcuts not imported from CHEZMOI_SOURCE_DIR"
}

test_defaults_without_source_skips_shortcuts_cleanly() {
  fake_prefs
  unset MAC_DEFAULTS_SHORTCUTS
  stub chezmoi 'exit 0'
  run "$DEFAULTS_SCRIPT"
  assert_rc 0; assert_has "shortcuts file not found, skipped"
}

test_defaults_export_shortcuts() {
  fake_prefs
  echo mine > "$T/prefs/com.apple.symbolichotkeys."
  run "$DEFAULTS_SCRIPT" --export-shortcuts
  assert_rc 0; [ "$(cat "$T/shortcuts.plist")" = mine ] || fail "not exported"
}

test_defaults_dock_adds_downloads_stack() {
  # Regression: --remove all also removed the Downloads stack, and nothing added it back.
  fake_prefs
  run "$DEFAULTS_SCRIPT"
  [ "$(cat "$T/dock-others")" = Downloads ] || fail "dock folders: $(paste -sd, - < "$T/dock-others")"
  run "$DEFAULTS_SCRIPT" --check; assert_rc 0
  : > "$T/dock-others"
  run "$DEFAULTS_SCRIPT" --check; assert_rc 1
}

test_defaults_new_app_breaks_dock_check() {
  fake_prefs
  "$RUN_BASH" "$DEFAULTS_SCRIPT" >/dev/null 2>&1
  mkdir -p "$MAC_SETUP_APPS/Slack.app"
  run "$DEFAULTS_SCRIPT" --check; assert_rc 1
}

test_reset_forgets_manual_steps() {
  run "$SCRIPT" --reset
  assert_rc 0
  run "$SCRIPT" --status
  assert_open "Ninja Remote Screen Recording approved"
}

test_unknown_flag() {
  run "$SCRIPT" --bogus
  assert_rc 1; assert_has "usage: mac-setup"
}

test_not_macos() {
  stub uname 'echo Linux'
  run "$SCRIPT" --status
  assert_rc 1; assert_has "macOS only"
}

test_guided_needs_a_terminal() {
  MAC_SETUP_TTY="$T/missing" run "$SCRIPT"
  assert_rc 1; assert_has "needs a terminal"
}

test_guided_runs_action_then_rechecks() {
  # gh signed out; the action "logs in" by flipping the stub, then the re-check passes.
  stub gh "if [ \"\$1\" = auth ] && [ \"\$2\" = login ]; then printf '#!/bin/sh\nexit 0\n' > $STUBS/gh; exit 0; fi; exit 1"
  printf 'y\n\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_rc 0; assert_done "GitHub CLI signed in"; assert_has "All done."
}

test_guided_prompts_and_action_output_are_shown() {
  # Regression: `exec 3<tty 2>/dev/null` silenced stderr, hiding prompts and gh's login code.
  stub gh "if [ \"\$1 \$2\" = 'auth login' ]; then echo 'one-time code: ABCD-1234' >&2; printf '#!/bin/sh\nexit 0\n' > $STUBS/gh; exit 0; fi; exit 1"
  rm -f "$XDG_STATE_HOME/mac-setup/escrow"
  # Two escrow items (Done? y each), then gh (Do it now? y, Enter to re-check).
  printf 'y\ny\ny\n\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Done? [y/N/x=don't ask again/q]"
  assert_has "Do it now? [Y/n/s=skip/x=don't ask again/q=quit]"
  assert_has "one-time code: ABCD-1234"
  assert_has "Enter to re-check"
  assert_has "All done."
}

# x at any of the three prompts skips the step for good on this Mac: later runs show it
# without asking and don't count it.
test_skip_for_good_at_each_prompt() {
  local skips="$XDG_STATE_HOME/mac-setup/skipped"
  stub gh 'exit 1'                                   # "Do it now?" (the step has an action)
  stub fdesetup 'echo "FileVault is Off."'           # "Enter to re-check" (no action)
  rm -f "$XDG_STATE_HOME/mac-setup/widgets"          # "Done?" (confirmed by hand)
  # FileVault: x. gh: x. Widgets: n to the action, then x.
  printf 'x\nx\nn\nx\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_rc 0; assert_lacks "All done."; assert_has "Nothing left to do."
  assert_has "3 step(s) skipped, not asking"
  assert_has "won't ask again (mac-setup --unskip to undo)"
  [ "$(ls "$skips" | wc -l | tr -d ' ')" = 3 ] || fail "want 3 skips, got: $(ls "$skips" 2>&1)"
  [ -f "$XDG_STATE_HOME/mac-setup/widgets" ] && fail "a skip was saved as a confirmation"
  : > "$T/answers"                                   # a later run asks nothing
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_rc 0; assert_lacks "All done."; assert_has "3 step(s) skipped, not asking"
  assert_lacks "Do it now?"; assert_lacks "Done?"; assert_lacks "Enter to re-check"
  assert_has "– FileVault on (skipped, not asking)"
  assert_has "– GitHub CLI signed in (skipped, not asking)"
  assert_has "– Desktop widgets placed (skipped, not asking)"
  run "$SCRIPT" --status
  assert_rc 0; assert_lacks "○"; assert_has "– FileVault on (skipped, not asking)"
}

test_skipped_step_that_now_passes_is_ticked() {
  stub fdesetup 'echo "FileVault is Off."'
  printf 'x\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  stub fdesetup 'echo "FileVault is On."'
  run "$SCRIPT" --status
  assert_done "FileVault on"; assert_lacks "skipped, not asking"
}

test_unskip_asks_again_and_keeps_confirmations() {
  stub fdesetup 'echo "FileVault is Off."'
  printf 'x\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  run "$SCRIPT" --unskip
  assert_rc 0; assert_has "Will ask again"
  run "$SCRIPT" --status
  assert_rc 1; assert_open "FileVault on"; assert_has "1 step(s) left."   # hand-confirmed steps still done
}

test_reset_forgets_skips_too() {
  stub fdesetup 'echo "FileVault is Off."'
  printf 'x\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  [ -n "$(ls "$XDG_STATE_HOME/mac-setup/skipped" 2>/dev/null)" ] || fail "no skip was saved"
  run "$SCRIPT" --reset
  run "$SCRIPT" --status
  assert_open "FileVault on"; assert_open "Ninja Remote Screen Recording approved"
}

test_skip_that_cannot_be_saved_stays_open() {
  stub fdesetup 'echo "FileVault is Off."'
  mkdir -p "$XDG_STATE_HOME/mac-setup"; : > "$XDG_STATE_HOME/mac-setup/skipped"   # a file where the folder goes
  printf 'x\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_rc 0; assert_has "skipped for this run only"; assert_has "1 step(s) left."; assert_lacks "won't ask again"
}

test_guided_skip_leaves_step_open() {
  stub doppler 'exit 1'
  printf 's\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "skipped"; assert_has "1 step(s) left"; assert_rc 0
}

test_guided_manual_step_is_remembered() {
  rm -f "$XDG_STATE_HOME/mac-setup/remote"
  printf 'y\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "All done."
  [ -f "$XDG_STATE_HOME/mac-setup/remote" ] || fail "remote not remembered"
}

test_guided_quit() {
  stub doppler 'exit 1'
  printf 'q\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_rc 1; assert_lacks "Tailscale connected"
}

test_profiles_lists_missing_terminal_privacy() {
  stub system_profiler 'printf "        macOS: Firewall:\n        macOS: NinjaOne privacy permissions:\n"'
  run "$SCRIPT" --status
  assert_open "MDM profiles installed"
}

test_hostname_uses_local_hostname() {
  stub scutil 'case "$2" in ComputerName) echo "Test Mac" ;; *) echo Test-Mac ;; esac'
  run "$SCRIPT" --status
  assert_done "Computer name is Test-Mac"
}

test_hostname_must_match() {
  stub scutil 'echo Old-Name'
  run "$SCRIPT" --status
  assert_open "Computer name is Test-Mac"
}

test_ssh_server_needs_listener_and_access_group() {
  run "$SCRIPT" --status
  assert_done "Remote Login on, for you only"
  stub nc 'exit 1'
  run "$SCRIPT" --status
  assert_open "Remote Login on, for you only"
  stub nc 'exit 0'; stub dsmemberutil 'echo "user is not a member of the group"'
  run "$SCRIPT" --status
  assert_open "Remote Login on, for you only"
}

test_screen_sharing_needs_remote_management_for_you_only() {
  run "$SCRIPT" --status
  assert_done "Remote Management on, for you only"
  echo disabled > "$MAC_SETUP_RM_LAUNCHD"
  run "$SCRIPT" --status
  assert_open "Remote Management on, for you only"
  echo enabled > "$MAC_SETUP_RM_LAUNCHD"
  stub defaults "case \"\$*\" in *rm-prefs*ARD_AllLocalUsers*) echo 1; exit 0 ;; esac; $DEFAULTS_BASE"
  run "$SCRIPT" --status
  assert_open "Remote Management on, for you only"
  stub defaults "case \"\$*\" in *rm-prefs*VNCLegacyConnectionsEnabled*) echo 1; exit 0 ;; esac; $DEFAULTS_BASE"
  run "$SCRIPT" --status
  assert_open "Remote Management on, for you only"
  stub defaults "$DEFAULTS_BASE"
  # No privileges, access off (positive mask), access with no privileges, another user with access.
  for list in "nobody -1073741569" "\$(/usr/bin/id -un) 1073742079" "\$(/usr/bin/id -un) -2147483648" \
              "\$(/usr/bin/id -un) -1073741569\nguest -1073741569"; do
    stub dscl "case \"\$*\" in *-list*naprivs*) printf '%b\\n' \"$list\" ;; esac; exit 0"
    run "$SCRIPT" --status
    assert_open "Remote Management on, for you only"
  done
  # Another user without access doesn't count.
  stub dscl "case \"\$*\" in *-list*naprivs*) printf '%s -1073741569\\nguest 1073742079\\n' \"\$(/usr/bin/id -un)\" ;; esac; exit 0"
  run "$SCRIPT" --status
  assert_done "Remote Management on, for you only"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Remote Management on, for you only"
}

test_ac_sleep_reads_the_ac_section_only() {
  run "$SCRIPT" --status
  assert_done "Awake on power, for remote access"
  stub pmset 'printf "Battery Power:\n sleep                0\nAC Power:\n sleep                1\n"'
  run "$SCRIPT" --status
  assert_open "Awake on power, for remote access"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Awake on power, for remote access"
}

test_ninja_backup_needs_lockhart() {
  rm -f "$MAC_SETUP_LOCKHART"
  run "$SCRIPT" --status
  assert_open "Ninja Backup deployed to this Mac"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Ninja Backup deployed to this Mac"
}

test_chezmoi_stale_config_template() {
  stub chezmoi "case \"\$1\" in source-path) echo $T/src ;; verify) echo 'chezmoi: warning: config file template has changed, run chezmoi init to regenerate config file' >&2 ;; esac; exit 0"
  run "$SCRIPT" --status
  assert_open "Dotfiles applied"
}

test_per_item_confirmations_are_separate() {
  rm -f "$XDG_STATE_HOME/mac-setup/licences"
  printf 'n\ny\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  run "$SCRIPT" --status
  assert_done "Microsoft 365 (Office) signed in or activated"
  assert_open "Fantastical signed in or activated"
}

test_combined_confirmation_still_counts() {
  run "$SCRIPT" --status
  assert_done "FileVault key saved to 1Password"; assert_done "Stream Deck export restored"
  assert_done "LightBurn signed in or activated"
}

test_onedrive_must_be_signed_in() {
  rm -rf "$T/OneDrive"
  run "$SCRIPT" --status
  assert_open "OneDrive signed in (Unstable Studios)"
}

test_icloud_docs_needs_both_links() {
  run "$SCRIPT" --status
  assert_done "Desktop & Documents in iCloud"
  rm "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Documents"
  mkdir "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Documents"
  run "$SCRIPT" --status
  assert_open "Desktop & Documents in iCloud"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Desktop & Documents in iCloud"
}

test_icloud_optimize_storage_must_be_off() {
  run "$SCRIPT" --status
  assert_done "iCloud keeps files downloaded"
  stub defaults "case \"\$*\" in *com.apple.bird*) echo 1; exit 0 ;; esac; $DEFAULTS_BASE"
  run "$SCRIPT" --status
  assert_open "iCloud keeps files downloaded"
  run "$SCRIPT_SERVER" --status
  assert_lacks "iCloud keeps files downloaded"
}

test_license_confirmations_saved_as_licence_still_count() {
  rm -f "$XDG_STATE_HOME/mac-setup/licences"
  mark_done licence_Slack
  run "$SCRIPT" --status
  assert_done "Slack signed in or activated"; assert_open "Claude signed in or activated"
}

test_time_machine_needs_a_destination() {
  run "$SCRIPT" --status
  assert_done "Time Machine backs up to echo-nas"
  stub tmutil 'echo "tmutil: No destinations configured."'
  run "$SCRIPT" --status
  assert_open "Time Machine backs up to echo-nas"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Time Machine backs up to echo-nas"
}

test_vms_must_be_excluded_from_time_machine() {
  run "$SCRIPT" --status
  assert_done "Virtual machines kept out of Time Machine"
  mkdir -p "$HOME/Parallels"
  stub tmutil 'case "$1" in isexcluded) echo "[Included]  $2" ;; *) echo "Name          : backups" ;; esac'
  run "$SCRIPT" --status
  assert_open "Virtual machines kept out of Time Machine"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Virtual machines kept out of Time Machine"
}

test_time_machine_action_uses_1password_and_clipboard() {
  export MAC_SETUP_CLIP_SECONDS=0
  stub tmutil "case \"\$1\" in destinationinfo) [ -f $T/tm-set ] && echo 'Name          : backups' || echo 'tmutil: No destinations configured.' ;; isexcluded) echo \"[Excluded]  \$2\" ;; esac; exit 0"
  stub op 'case "$1 $2" in "account list") echo "[{\"user_uuid\": \"U1\"}]" ;; "item get") case "$*" in *label=username*) echo nasuser ;; *label=password*) echo s3cret ;; esac ;; *) echo "URL ACCOUNT" ;; esac'
  stub pbcopy "cat >> $T/clipboard"
  stub sudo "echo \"\$*\" >> $T/sudo-args; touch $T/tm-set"
  printf 'y\n\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Automatic backups on; first backup started."
  grep -q 's3cret' "$T/clipboard" || fail "password not put on the clipboard"
  grep -q 'smb://nasuser@echo-nas/backups' "$T/sudo-args" || fail "destination not set with the 1Password user"
  ! grep -q 's3cret' "$T/sudo-args" || fail "password on the sudo command line"
}

test_time_machine_needs_automatic_backups_on() {
  stub defaults "case \"\$*\" in *tm-prefs*AutoBackup*) echo 0; exit 0 ;; esac; $DEFAULTS_BASE"
  run "$SCRIPT" --status
  assert_open "Time Machine backs up to echo-nas"
  stub sudo "echo \"\$*\" >> $T/sudo-args"
  printf 'y\n\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Automatic backups on."
  grep -q '^tmutil enable' "$T/sudo-args" || fail "tmutil enable not run"
}

test_replaced_apps_must_be_gone() {
  run "$SCRIPT" --status
  assert_done "Replaced apps removed"
  mkdir -p "$MAC_SETUP_APPS/Rectangle.app"
  run "$SCRIPT" --status
  assert_open "Replaced apps removed"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Replaced apps removed"
}

test_replaced_casks_must_be_uninstalled() {
  mkdir -p "$T/brew/Caskroom/docker-desktop"
  run "$SCRIPT" --status
  assert_open "Replaced apps removed"
  printf 'q\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "brew uninstall --cask docker-desktop"
  assert_lacks "does the job of: ."
}

test_colima_and_ollama_must_run() {
  run "$SCRIPT" --status
  assert_done "Docker engine (Colima) runs at login"
  assert_done "Ollama server runs at login"
  stub colima 'exit 1'
  stub ollama 'exit 1'
  run "$SCRIPT" --status
  assert_open "Docker engine (Colima) runs at login"
  assert_open "Ollama server runs at login"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Docker engine (Colima) runs at login"
}

test_colima_running_but_not_at_login() {
  # A one-off `colima start` runs, but nothing starts it at login.
  stub brew "case \"\$1\" in --prefix) echo $T/brew ;; services) echo '[{\"name\": \"colima\", \"registered\": false}]' ;; *) exit 0 ;; esac"
  run "$SCRIPT" --status
  assert_open "Docker engine (Colima) runs at login"
}

test_claude_ha_steps() {
  run "$SCRIPT" --status
  assert_done "Claude Code reports sessions to Home Assistant"
  assert_done "Home Assistant MCP server in Claude Code"
  assert_done "Cloudflare read-only token in the Keychain"
  rm "$HOME/.config/claude-ha/webhook-url"; stub security 'exit 44'
  run "$SCRIPT" --status
  assert_open "Claude Code reports sessions to Home Assistant"
  assert_open "Home Assistant MCP server in Claude Code"
  assert_open "Cloudflare read-only token in the Keychain"
  # The Keychain item the step checks is the one the unst plugin's cf-mcp-headers stores.
  stub security '[ "$*" = "find-generic-password -s cf-mcp -a cloudflare-readonly" ] || exit 44'
  run "$SCRIPT" --status
  assert_done "Cloudflare read-only token in the Keychain"
  stub security 'exit 44'
  run "$SCRIPT_SERVER" --status
  assert_lacks "Claude Code reports sessions to Home Assistant"
  assert_lacks "Cloudflare read-only token in the Keychain"
}

# The token is stored by the cf-mcp-headers in the user-scope unst install that
# `claude plugin list --json` reports, not a project-scope one or another plugin's.
test_cf_mcp_uses_the_plugins_helper() {
  stub security '[ "$*" = "find-generic-password -s cf-mcp -a cloudflare-readonly" ] && exit 44; exit 0'
  local c="$T/plugins"
  for v in other project user; do
    mkdir -p "$c/$v/scripts"; printf '#!/bin/sh\necho "%s helper $*"\n' "$v" > "$c/$v/scripts/cf-mcp-headers"
    chmod +x "$c/$v/scripts/cf-mcp-headers"
  done
  cat > "$T/plugins.json" <<JSON
[
  {
    "id": "other@somewhere",
    "version": "1.0.0",
    "scope": "user",
    "enabled": true,
    "installPath": "$c/other"
  },
  {
    "id": "unst@unstable-studios",
    "version": "0.1.1",
    "scope": "project",
    "enabled": true,
    "installPath": "$c/project"
  },
  {
    "id": "unst@unstable-studios",
    "version": "0.1.2",
    "scope": "user",
    "enabled": true,
    "installPath": "$c/user",
    "mcpServers": {
      "cloudflare": {
        "type": "http"
      }
    }
  }
]
JSON
  stub claude "[ \"\$*\" = 'plugin list --json' ] && cat '$T/plugins.json'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "user helper --store-token"; assert_lacks "project helper"; assert_lacks "other helper"
  stub claude 'echo "[]"'
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "The unst plugin isn't installed; run chezmoi apply, then try again."
}

# The webhook ID comes from Doppler (dotfiles, this machine's config), read from the home
# folder; when Doppler refuses, the step says what to do and writes nothing. `doppler me`
# succeeds throughout, so the Doppler sign-in step (before this one) is done.
test_claude_ha_reads_doppler() {
  rm "$HOME/.config/claude-ha/webhook-url"
  stub doppler "[ \"\$1\" = me ] && exit 0; [ \"\$*\" = 'secrets get HA_CLAUDE_WEBHOOK --plain -p dotfiles -c base --attempts 1' ] && [ \"\$(pwd)\" = '$HOME' ] && echo hook_ID-1"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  [ "$(cat "$HOME/.config/claude-ha/webhook-url" 2>/dev/null)" = "http://echo-homeassistant:8123/api/webhook/hook_ID-1" ] ||
    fail "webhook-url: $(cat "$HOME/.config/claude-ha/webhook-url" 2>/dev/null)"
  [ "$(stat -c %a "$HOME/.config/claude-ha/webhook-url" 2>/dev/null || stat -f %Lp "$HOME/.config/claude-ha/webhook-url")" = 600 ] || fail "webhook-url isn't 0600"
  rm "$HOME/.config/claude-ha/webhook-url"
  stub doppler '[ "$1" = me ] && exit 0; echo "Doppler Error: could not find requested secret" >&2; exit 1'
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Couldn't read HA_CLAUDE_WEBHOOK from Doppler (dotfiles/base); check \`doppler me\`, then try again."
  [ -e "$HOME/.config/claude-ha/webhook-url" ] && fail "wrote a webhook-url while signed out"
  stub doppler '[ "$1" = me ] && exit 0; echo "not a/webhook"'
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "HA_CLAUDE_WEBHOOK in Doppler isn't a webhook ID."
  [ -e "$HOME/.config/claude-ha/webhook-url" ] && fail "wrote a bad webhook-url"
  return 0
}

# The Home Assistant steps read Doppler, so they come after its sign-in step.
test_claude_ha_steps_follow_doppler_sign_in() {
  run "$SCRIPT" --status
  local d h m
  d="$(printf '%s\n' "$OUT" | grep -n "Doppler signed in" | head -1 | cut -d: -f1)"
  h="$(printf '%s\n' "$OUT" | grep -n "Claude Code reports sessions to Home Assistant" | head -1 | cut -d: -f1)"
  m="$(printf '%s\n' "$OUT" | grep -n "Home Assistant MCP server in Claude Code" | head -1 | cut -d: -f1)"
  [ -n "$d" ] && [ -n "$h" ] && [ -n "$m" ] || { fail "steps missing: doppler=$d claude_ha=$h ha_mcp=$m"; return 0; }
  [ "$d" -lt "$h" ] && [ "$d" -lt "$m" ] || fail "Home Assistant steps before Doppler sign-in (lines $d, $h, $m)"
}

# The Cloudflare token step reads Doppler too, so it comes after its sign-in step.
test_cf_mcp_step_follows_doppler_sign_in() {
  run "$SCRIPT" --status
  local d c
  d="$(printf '%s\n' "$OUT" | grep -n "Doppler signed in" | head -1 | cut -d: -f1)"
  c="$(printf '%s\n' "$OUT" | grep -n "Cloudflare read-only token in the Keychain" | head -1 | cut -d: -f1)"
  [ -n "$d" ] && [ -n "$c" ] || { fail "steps missing: doppler=$d cf_mcp=$c"; return 0; }
  [ "$d" -lt "$c" ] || fail "Cloudflare token step before Doppler sign-in (lines $d, $c)"
}

# The VCarve MCP step shows only on a Mac whose Parallels has the VCarve VM, and reads Doppler,
# so it comes after the sign-in step.
test_vcarve_mcp_step_needs_the_vm() {
  run "$SCRIPT" --status
  assert_lacks "VCarve Pro MCP server in Claude Code"
  mkdir -p "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS"
  printf '#!/bin/sh\n[ "$1" = list ] && echo "Other VM     "\n' > "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS/prlctl"
  chmod +x "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS/prlctl"
  run "$SCRIPT" --status
  assert_lacks "VCarve Pro MCP server in Claude Code"
  printf '#!/bin/sh\n[ "$1" = list ] && echo "vWindows 11     "\n' > "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS/prlctl"
  run "$SCRIPT" --status
  local d v
  d="$(printf '%s\n' "$OUT" | grep -n "Doppler signed in" | head -1 | cut -d: -f1)"
  v="$(printf '%s\n' "$OUT" | grep -n "VCarve Pro MCP server in Claude Code" | head -1 | cut -d: -f1)"
  [ -n "$d" ] && [ -n "$v" ] || { fail "steps missing: doppler=$d vcarve_mcp=$v"; return 0; }
  [ "$d" -lt "$v" ] || fail "VCarve MCP step before Doppler sign-in (lines $d, $v)"
  run "$SCRIPT_SERVER" --status
  assert_lacks "VCarve Pro MCP server in Claude Code"
  # Registered, with Parallels' service down: the step still shows.
  rm "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS/prlctl"
  printf '{"mcpServers":{"Vectric-VCarve-Pro":{}}}' > "$HOME/.claude.json"
  run "$SCRIPT" --status
  assert_has "VCarve Pro MCP server in Claude Code"
}

# The step stores the token, then registers the server. The claude stub parses like the real
# CLI (commander): -e/--env takes values up to the next option, then <name> <commandOrUrl>.
test_vcarve_mcp_registers_the_server() {
  mkdir -p "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS"
  printf '#!/bin/sh\n[ "$1" = list ] && echo "vWindows 11     "\n' > "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS/prlctl"
  chmod +x "$MAC_SETUP_APPS/Parallels Desktop.app/Contents/MacOS/prlctl"
  stub vcarve-mcp "echo \"vcarve-mcp \$*\" >> '$T/vcarve.log'"
  stub claude "[ \"\$1 \$2\" = 'mcp add' ] || exit 0; shift 2; name='' cmd='' env=''
while [ \$# -gt 0 ]; do
  case \"\$1\" in
    --scope) shift 2 ;;
    -e|--env) shift; while [ \$# -gt 0 ]; do case \"\$1\" in -*) break ;; esac; env=\"\$env\$1;\"; shift; done ;;
    --) shift; [ -z \"\$name\" ] && { name=\"\$1\"; shift; }; cmd=\"\$1\"; break ;;
    *) if [ -z \"\$name\" ]; then name=\"\$1\"; else cmd=\"\$1\"; break; fi; shift ;;
  esac
done
[ -n \"\$name\" ] && [ -n \"\$cmd\" ] || { echo \"error: missing required argument 'commandOrUrl'\" >&2; exit 1; }
echo \"name=\$name cmd=\$cmd env=\$env\" > '$T/mcp-add'"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_lacks "missing required argument"
  grep -qx "vcarve-mcp --store-token" "$T/vcarve.log" 2>/dev/null || fail "token not stored: $(cat "$T/vcarve.log" 2>/dev/null)"
  [ "$(cat "$T/mcp-add" 2>/dev/null)" = "name=Vectric-VCarve-Pro cmd=$HOME/.local/bin/vcarve-mcp env=VCARVE_VM=vWindows 11;" ] ||
    fail "mcp add: $(cat "$T/mcp-add" 2>/dev/null)"
}

test_claude_memory_step() {
  run "$SCRIPT" --status
  assert_done "Claude Code memories synced (claude-memory)"
  rm -rf "$HOME/.local/share/claude-memory"
  run "$SCRIPT" --status
  assert_open "Claude Code memories synced (claude-memory)"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Claude Code memories synced (claude-memory)"
}

test_claude_code_memories_restored() {
  run "$SCRIPT" --status
  assert_done "Claude Code export restored"
  rm -rf "$HOME/.claude/projects"
  run "$SCRIPT" --status
  assert_open "Claude Code export restored"
  mark_done "export_Claude_Code"
  run "$SCRIPT" --status
  assert_done "Claude Code export restored"
}

test_btt_window_snapping_must_be_on() {
  run "$SCRIPT" --status
  assert_done "BetterTouchTool window snapping on"
  stub defaults "case \"\$*\" in *windowSnappingEnabled*) echo 0; exit 0 ;; esac; $DEFAULTS_BASE"
  run "$SCRIPT" --status
  assert_open "BetterTouchTool window snapping on"
}

# A doppler stub that keeps "scope|project|config" lines in $T/doppler-set: `configure get`
# reads them, `setup` adds the entries of ./doppler.yaml (one-project form or list form).
doppler_table_stub() {
  stub doppler "set='$T/doppler-set'
case \"\$*\" in
  me*) [ -f '$T/doppler-out' ] && exit 1; exit 0 ;;
  'configure get '*) what=\$3; scope=\$(printf '%s' \"\$*\" | sed 's/.*--scope \\(.*\\) --plain.*/\\1/')
    awk -F'|' -v s=\"\$scope\" -v w=\"\$what\" '\$1 == s { print (w == \"project\" ? \$2 : \$3) }' \"\$set\" ;;
  setup*) tr -d '\\r' < doppler.yaml | sed 's/[[:space:]]#.*//; s/[\"]//g' | awk -v d=\"\$PWD\" '
      /project:/ { if (p != \"\") print (q == \"\" ? d : d \"/\" q) \"|\" p \"|\" c; p = \$NF; c = \"\"; q = \"\" }
      /config:/ { c = \$NF } /path:/ { sub(/.*path:[[:space:]]*/, \"\"); sub(/\\/\$/, \"\"); q = \$0 }
      END { print (q == \"\" ? d : d \"/\" q) \"|\" p \"|\" c }' >> \"\$set\" ;;
  *) exit 0 ;;
esac"
  : > "$T/doppler-set"
}

test_doppler_repos_set_up_from_their_doppler_yaml() {
  local org="$GHQ_ROOT/github.com/unstable-studios" tilde='~'
  mkdir -p "$org/done/apps/web" "$org/todo" "$org/todo/node_modules/dep" "$GHQ_ROOT/github.com/outsider/repo"
  printf 'setup:\n  project: web\n  config: base\n' > "$org/done/apps/web/doppler.yaml"
  printf 'setup:\n  project: todo\n  config: base\n' > "$org/todo/doppler.yaml"
  touch "$org/todo/node_modules/dep/doppler.yaml" "$GHQ_ROOT/github.com/outsider/repo/doppler.yaml"
  doppler_table_stub
  echo "$org/done/apps/web|web|base" >> "$T/doppler-set"
  run "$SCRIPT" --status
  assert_open "Doppler set up in each repo with a doppler.yaml"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "$tilde/src/github.com/unstable-studios/todo."
  assert_lacks "unstable-studios/done"; assert_lacks "node_modules"; assert_lacks "outsider"
  grep -qx "$org/todo|todo|base" "$T/doppler-set" || fail "doppler setup didn't run in $org/todo"
  run "$SCRIPT" --status
  assert_done "Doppler set up in each repo with a doppler.yaml"
}

# mac-setup's own Doppler config name mustn't reach doppler children: the CLI reads
# DOPPLER_CONFIG from the environment, as under `doppler run`.
test_doppler_repos_keeps_an_exported_doppler_config() {
  local org="$GHQ_ROOT/github.com/unstable-studios"
  mkdir -p "$org/todo"; printf 'setup:\n  project: todo\n  config: base\n' > "$org/todo/doppler.yaml"
  doppler_table_stub
  mv "$STUBS/doppler" "$STUBS/doppler.table"
  stub doppler "echo \"\$1 \${DOPPLER_CONFIG-unset}\" >> '$T/doppler-env'; exec '$STUBS/doppler.table' \"\$@\""
  printf 'y\nq\n' > "$T/answers"
  DOPPLER_CONFIG=other MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -qx "setup other" "$T/doppler-env" || fail "doppler setup saw: $(cat "$T/doppler-env")"
  grep -q " base\$" "$T/doppler-env" && fail "mac-setup's config leaked into doppler: $(cat "$T/doppler-env")"
  return 0
}

test_doppler_repos_reads_list_form_and_wants_its_projects() {
  local org="$GHQ_ROOT/github.com/unstable-studios"
  mkdir -p "$org/mono/infra/a" "$org/mono/my dir/b"
  # CRLF, quotes, trailing comments and a path with a space
  printf 'setup:\r\n  - project: "a" # the a stack\r\n    config: base\r\n    path: infra/a/ # a\r\n  - project: b\r\n    config: base\r\n    path: "my dir/b"\r\n' > "$org/mono/doppler.yaml"
  doppler_table_stub
  echo "$org/mono/infra/a|a|base" >> "$T/doppler-set"
  run "$SCRIPT" --status
  assert_open "Doppler set up in each repo with a doppler.yaml"
  echo "$org/mono/my dir/b|b|base" >> "$T/doppler-set"
  run "$SCRIPT" --status
  assert_done "Doppler set up in each repo with a doppler.yaml"
  # a project inherited from a parent, or a mapping that changed, isn't the one asked for
  printf 'setup:\n  project: other\n  config: base\n' > "$org/mono/infra/a/doppler.yaml"
  run "$SCRIPT" --status
  assert_open "Doppler set up in each repo with a doppler.yaml"
}

test_doppler_repos_sets_up_each_src_link_too() {
  local org="$GHQ_ROOT/github.com/unstable-studios"
  mkdir -p "$org/app/apps/web"
  printf 'setup:\n  project: web\n  config: base\n' > "$org/app/apps/web/doppler.yaml"
  ln -s "$org/app" "$GHQ_ROOT/app"   # as gget links repos
  doppler_table_stub
  echo "$org/app/apps/web|web|base" >> "$T/doppler-set"
  run "$SCRIPT" --status
  assert_open "Doppler set up in each repo with a doppler.yaml"
  printf 'y\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  grep -q "^$GHQ_ROOT/app/apps/web|web|base$" "$T/doppler-set" || fail "doppler setup didn't run through the ~/src/app link"
}

test_doppler_repos_signs_in_first_and_skips_servers() {
  local org="$GHQ_ROOT/github.com/unstable-studios"
  mkdir -p "$org/todo"; printf 'setup:\n  project: todo\n  config: base\n' > "$org/todo/doppler.yaml"
  doppler_table_stub; touch "$T/doppler-out"
  printf 's\nq\n' > "$T/answers"   # skip "Doppler signed in", then stop at this step
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_has "Doppler isn't signed in. The action signs in"
  [ -s "$T/doppler-set" ] && fail "doppler setup ran while signed out"
  # with no doppler.yaml anywhere there's nothing to do, signed in or not
  rm "$org/todo/doppler.yaml"
  run "$SCRIPT" --status
  assert_done "Doppler set up in each repo with a doppler.yaml"
  run "$SCRIPT_SERVER" --status
  assert_lacks "Doppler set up in each repo with a doppler.yaml"
}

test_bartender_keys_read_from_bartender() {
  run "$SCRIPT" --status
  assert_done "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"
  # Command Bar on ⌃⌥⌘/ (no shift: 6400) instead of Hyper.
  stub defaults 'case "$*" in *KeyboardShortcuts_showHiddenItems*) echo "{\"carbonModifiers\":6912,\"carbonKeyCode\":11}" ;; *KeyboardShortcuts_quickSearch*) echo "{\"carbonModifiers\":6400,\"carbonKeyCode\":44}" ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_open "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"
  # Not set at all.
  stub defaults 'exit 1'
  run "$SCRIPT" --status
  assert_open "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"
  # Fields in the other order still count.
  stub defaults 'case "$*" in *showHiddenItems*) echo "{\"carbonKeyCode\":11,\"carbonModifiers\":6912}" ;; *quickSearch*) echo "{\"carbonKeyCode\":44,\"carbonModifiers\":6912}" ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_done "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"
  # Key code 110 isn't 11, and 69120 isn't 6912.
  stub defaults 'case "$*" in *showHiddenItems*) echo "{\"carbonModifiers\":6912,\"carbonKeyCode\":110}" ;; *quickSearch*) echo "{\"carbonModifiers\":6912,\"carbonKeyCode\":44}" ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_open "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"
  stub defaults 'case "$*" in *showHiddenItems*) echo "{\"carbonModifiers\":69120,\"carbonKeyCode\":11}" ;; *quickSearch*) echo "{\"carbonModifiers\":6912,\"carbonKeyCode\":44}" ;; *) exit 1 ;; esac'
  run "$SCRIPT" --status
  assert_open "Bartender on Hyper+B (hidden items) and Hyper+/ (Command Bar)"
}

test_sidepulse_only_with_the_device() {
  run "$SCRIPT" --status
  assert_lacks "SidePulse running"
  mkdir -p "$T/Volumes/SidePulse"; touch "$T/Volumes/SidePulse/LEDS.LED"
  run "$SCRIPT" --status
  assert_open "SidePulse running, with its Claude Code hooks"
  run "$SCRIPT_SERVER" --status
  assert_lacks "SidePulse running"
}

sidepulse_stubs() {
  mkdir -p "$T/Volumes/SidePulse"; touch "$T/Volumes/SidePulse/LEDS.LED"
  stub gh 'while [ $# -gt 0 ]; do [ "$1" = -D ] && touch "$2/SidePulse-0.4.0.zip"; shift; done; exit 0'
  # ditto: unzipping makes an app whose CLI installs the login item; copying copies it.
  stub ditto "if [ \"\$1\" = -x ]; then h=\"\$4/SidePulse.app/Contents/Helpers\"; mkdir -p \"\$h\"; cp '$T/sp-cli' \"\$h/sidepulse\"; else cp -R \"\$1\" \"\$2\"; fi"
  printf '#!/bin/sh\n[ "$*" = "app install" ] && mkdir -p "$HOME/Library/LaunchAgents" && touch "$HOME/Library/LaunchAgents/io.sidepulse.swift.plist"\n' > "$T/sp-cli"; chmod +x "$T/sp-cli"
  stub codesign "echo \"\$*\" >> '$T/codesign'"; stub spctl 'exit 0'
  stub chezmoi "case \"\$1\" in source-path) echo $T/src ;; apply) echo \"\$*\" >> '$T/applied'; mkdir -p \"\$HOME/.claude\"; echo 'sidepulse hook-log --provider claude' > \"\$HOME/.claude/settings.json\" ;; esac"
}

test_sidepulse_installs() {
  sidepulse_stubs
  printf 'y\n\nq\n' > "$T/answers"
  MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
  assert_done "SidePulse running, with its Claude Code hooks"
  grep -q '"policy": "never"' "$HOME/Library/Application Support/SidePulse/settings.json" || fail "Keep Awake wasn't set to Never"
  grep -qx "apply --force $HOME/.claude/settings.json" "$T/applied" || fail "the hooks weren't applied"
  grep -q 'subject.OU\] = "9S7S229365"' "$T/codesign" || fail "the developer's team wasn't checked"
}

test_sidepulse_refuses_a_bad_signature() {
  local tool
  for tool in codesign spctl; do
    sidepulse_stubs; stub "$tool" 'exit 3'
    printf 'y\nq\n' > "$T/answers"
    MAC_SETUP_TTY="$T/answers" run "$SCRIPT"
    assert_has "signature or notarization didn't check out"
    [ ! -e "$MAC_SETUP_APPS/SidePulse.app" ] || fail "SidePulse.app was installed anyway ($tool)"
  done
}

# ---- Run -------------------------------------------------------------------------


tests="$(grep -oE '^test_[a-z0-9_]+' "$0")"
for name in $tests; do
  before=$FAIL
  t "$name"
  [ "$FAIL" -eq "$before" ] && printf 'ok   %s\n' "$name"
done
echo
echo "$((PASS)) tests, $FAIL failure(s) ($("$RUN_BASH" -c 'echo $BASH_VERSION'))"
[ "$FAIL" -eq 0 ]
