#!/bin/bash
# Tests for 3dx-sync in a fake HOME and source dir (uname stubbed, so they run on Linux CI).
# Bash 3.2-compatible: bash tests/3dx-sync.test.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="$ROOT/dot_local/bin/executable_3dx-sync"
FAIL=0 CUR=""
fail() { FAIL=1; echo "FAIL $CUR: $1"; }

setup() {
  T="$(mktemp -d)"
  mkdir -p "$T/bin" "$T/home" "$T/src/macos"
  printf '#!/bin/sh\necho Darwin\n' > "$T/bin/uname"; chmod +x "$T/bin/uname"
  LIVE="$T/home/Library/Preferences/3Dconnexion"; REPO="$T/src/macos/3dconnexion"
  mkdir -p "$LIVE/navlib" "$LIVE/Cfg" "$LIVE/Applications" "$LIVE/3DxNLServer"
  echo nav > "$LIVE/navlib/Fusion 360.user.config"
  echo cfg > "$LIVE/Cfg/Fusion.xml"
  echo app > "$LIVE/Applications/Fusion 360.xml"
  echo noise > "$LIVE/Applications/.DS_Store"
  echo '<NavigationServerCfg/>' > "$LIVE/3DxNLServer/server.xml"
}
sync3dx() { HOME="$T/home" CHEZMOI_SOURCE_DIR="$T/src" PATH="$T/bin:$PATH" bash "$TOOL" "$@"; }

t() { CUR="$1"; setup; "$1"; rm -rf "$T"; echo "ok   $1"; }

test_export_carries_settings_folders() {
  sync3dx export >/dev/null || fail "export failed"
  [ -f "$REPO/navlib/Fusion 360.user.config" ] || fail "navlib not exported"
  [ -f "$REPO/Cfg/Fusion.xml" ] || fail "Cfg not exported"
  [ -f "$REPO/Applications/Fusion 360.xml" ] || fail "Applications not exported"
  [ -e "$REPO/Applications/.DS_Store" ] && fail "dotfile exported"
  [ -e "$REPO/3DxNLServer" ] && fail "server.xml exported (ports and IDs stay out)"
  return 0
}

test_import_restores_and_check_compares() {
  sync3dx export >/dev/null
  sync3dx check || fail "check after export"
  echo changed > "$LIVE/Applications/Fusion 360.xml"
  sync3dx check && fail "check missed a changed Applications file"
  rm -rf "$LIVE/Applications"
  sync3dx import >/dev/null || fail "import failed"
  [ "$(cat "$LIVE/Applications/Fusion 360.xml")" = app ] || fail "Applications not restored"
  sync3dx check || fail "check after import"
}

test_empty_folders_export_nothing() {
  rm -f "$LIVE/Cfg/Fusion.xml" "$LIVE/Applications/Fusion 360.xml"
  sync3dx export >/dev/null || fail "export failed"
  [ -e "$REPO/Applications" ] && fail "empty Applications folder exported"
  [ -e "$REPO/Cfg" ] && fail "empty Cfg folder exported"
  return 0
}

for name in $(grep -oE '^test_[a-z0-9_]+' "$0"); do t "$name"; done
exit "$FAIL"
