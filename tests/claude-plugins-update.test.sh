#!/bin/bash
# claude-plugins-update (dotfiles#238): updates the marketplaces, then each user-scope plugin
# from a marketplace on disk (not built-in or synced ones); turns on autoUpdate where
# settings.json declares it; exits 1 when an update fails.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export CLAUDE_CONFIG_DIR="$T/claude" CLAUDE_BIN="$T/claude-cli" CALLS="$T/calls"
TOOL="$ROOT/dot_local/bin/executable_claude-plugins-update"
check() { # description, condition...
  local d="$1"; shift
  if "$@"; then echo "ok   $d"; else echo "FAIL $d"; FAIL=1; fi
}
jqq() { jq -e "$@" >/dev/null; }
# Fake claude: records each call; `plugin update <FAIL_ID>` fails.
cat > "$CLAUDE_BIN" <<'EOF'
#!/bin/sh
echo "$*" >> "$CALLS"
case "$*" in
  "plugin list --json") printf '%s' '[{"id":"unst@unstable-studios","scope":"user"},{"id":"ctx@official","scope":"user"},{"id":"proj@official","scope":"project"},{"id":"design@synced","scope":"synced"},{"id":"tel@builtin","scope":"user"}]' ;;
  "plugin update --scope user ${FAIL_ID:-none}") echo "network down"; exit 1 ;;
  "plugin update"*) echo "already at the latest version" ;;
esac
EOF
chmod +x "$CLAUDE_BIN"
mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
cat > "$CLAUDE_CONFIG_DIR/settings.json" <<'EOF'
{"extraKnownMarketplaces":{"unstable-studios":{"autoUpdate":true},"official":{"autoUpdate":true},"absent":{"autoUpdate":true},"manual":{}}}
EOF
cat > "$CLAUDE_CONFIG_DIR/plugins/known_marketplaces.json" <<'EOF'
{"unstable-studios":{"installLocation":"/x"},"official":{"autoUpdate":true},"manual":{}}
EOF
chmod 600 "$CLAUDE_CONFIG_DIR/plugins/known_marketplaces.json"

bash "$TOOL" > "$T/out"; rc=$?
K="$CLAUDE_CONFIG_DIR/plugins/known_marketplaces.json"
check "exits 0 when all updates work"     test "$rc" = 0
check "updates the marketplaces"          grep -qx "plugin marketplace update" "$CALLS"
check "updates unst"                      grep -qx "plugin update --scope user unst@unstable-studios" "$CALLS"
check "updates a plugin from official"    grep -qx "plugin update --scope user ctx@official" "$CALLS"
check "skips project, synced, built-in"   test "$(grep -c '^plugin update' "$CALLS")" = 2
check "turns on autoUpdate"               jqq '."unstable-studios".autoUpdate == true and ."unstable-studios".installLocation == "/x"' "$K"
check "leaves undeclared marketplaces"    jqq '.manual == {} and (has("absent") | not)' "$K"
check "keeps the file's mode"             test "$(ls -l "$K" | cut -c1-10)" = "-rw-------"
check "logs the flag change"              grep -q "unstable-studios: turned on autoUpdate" "$T/out"

: > "$CALLS"
FAIL_ID=ctx@official bash "$TOOL" > "$T/out"; rc=$?
check "exits 1 when an update fails"      test "$rc" = 1
check "logs the failure and its output"   grep -q "ctx@official: update failed" "$T/out"
check "still updates the others"          grep -qx "plugin update --scope user unst@unstable-studios" "$CALLS"
check "flag already on: no change logged" sh -c '! grep -q autoUpdate "$1"' _ "$T/out"

cp "$CLAUDE_CONFIG_DIR/settings.json" "$T/settings.good"; echo '{bad' > "$CLAUDE_CONFIG_DIR/settings.json"
bash "$TOOL" > "$T/out"; rc=$?
check "unreadable settings.json: exits 1" test "$rc" = 1
check "unreadable settings.json: logged"  grep -q "couldn't read .*settings.json" "$T/out"
check "unreadable settings.json: plugins still updated" grep -q "unst@unstable-studios:" "$T/out"
cp "$T/settings.good" "$CLAUDE_CONFIG_DIR/settings.json"

CLAUDE_BIN="$T/none" bash "$TOOL" >/dev/null 2>&1; rc=$?
check "exits 2 without the claude CLI"    test "$rc" = 2
exit "$FAIL"
