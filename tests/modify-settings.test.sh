#!/bin/bash
# dot_claude/modify_settings.json: the settings merge, against a fixture of existing settings.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
check() { # name, jq filter that must be true
  if printf '%s' "$OUT" | jq -e "$2" >/dev/null; then echo "ok   $1"; else echo "FAIL $1"; FAIL=1; fi
}
fixture='{
  "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "bash ~/.claude/scripts/guard-main-branch.sh"}]}]},
  "enabledPlugins": {"mine@somewhere": true, "playwright@claude-plugins-official": true, "superpowers@synced": true},
  "extraKnownMarketplaces": {
    "unstable-studios": {"source": {"source": "git", "url": "https://example.com/fork.git", "ref": "dev"}, "autoUpdate": false, "note": "hand-added"},
    "somewhere": {"source": {"source": "github", "repo": "someone/plugins"}}
  },
  "model": "opus"
}'
# A home of its own, so whether this machine has the SidePulse app doesn't matter.
HOME="$(mktemp -d)"; export HOME; trap 'rm -rf "$HOME"' EXIT
OUT="$(printf '%s' "$fixture" | bash "$ROOT/dot_claude/modify_settings.json")" || { echo "FAIL merge exited non-zero"; exit 1; }
studio='guard-main-branch|nudge-speckit|nudge-echo-libs|post-edit-lint'
check "studio hooks absent" "[.hooks[][].hooks[].command | test(\"$studio\")] | any | not"
check "ha-session hooks present" '[.hooks[][].hooks[].command | select(test("ha-session.sh"))] | length == 5'
check "claude-memory hooks present" '[.hooks[][].hooks[].command | select(test("claude-memory hook-(start|end)"))] | length == 2'
check "unst enabled" '.enabledPlugins["unst@unstable-studios"] == true'
check "own plugin kept" '.enabledPlugins["mine@somewhere"] == true'
check "unused synced plugin off" '.enabledPlugins["small-business@synced"] == false'
check "synced plugin turned back on is off again" '.enabledPlugins["superpowers@synced"] == false'
check "playwright off" '.enabledPlugins["playwright@claude-plugins-official"] == false'
check "unstable-studios source replaced whole" '.extraKnownMarketplaces["unstable-studios"].source == {"source": "github", "repo": "unstable-studios/claude-plugins"}'
check "claude-plugins-official declared" '.extraKnownMarketplaces["claude-plugins-official"].source == {"source": "github", "repo": "anthropics/claude-plugins-official"}'
check "both marketplaces auto-update" '[.extraKnownMarketplaces["unstable-studios", "claude-plugins-official"].autoUpdate] == [true, true]'
check "hand-added key kept" '.extraKnownMarketplaces["unstable-studios"].note == "hand-added"'
check "other marketplace untouched" '.extraKnownMarketplaces.somewhere == {"source": {"source": "github", "repo": "someone/plugins"}}'
check "unrelated key kept" '.model == "opus"'
check "session pushes on" '[.agentPushNotifEnabled, .inputNeededNotifEnabled] == [true, true]'
check "no sidepulse hooks without the app" '[.hooks[][].hooks[].command | select(test("sidepulse"))] == []'
mkdir -p "$HOME/.local/bin"; printf '#!/bin/sh\n' > "$HOME/.local/bin/sidepulse"; chmod +x "$HOME/.local/bin/sidepulse"
OUT="$(printf '%s' "$fixture" | bash "$ROOT/dot_claude/modify_settings.json")" || { echo "FAIL merge with sidepulse exited non-zero"; exit 1; }
check "sidepulse hooks on its 12 events" "[.hooks[][].hooks[].command | select(. == \"$HOME/.local/bin/sidepulse hook-log --provider claude ; true\")] | length == 12"
check "ha-session hooks kept with sidepulse" '[.hooks[][].hooks[].command | select(test("ha-session.sh"))] | length == 5'
OUT="$(printf '%s' "$OUT" | bash "$ROOT/dot_claude/modify_settings.json")"
check "sidepulse hooks not doubled by a second apply" '[.hooks[][].hooks[].command | select(test("sidepulse"))] | length == 12'
OUT="$(printf '' | bash "$ROOT/dot_claude/modify_settings.json")" || { echo "FAIL merge of empty settings exited non-zero"; exit 1; }
check "empty settings get both marketplaces" '.extraKnownMarketplaces | keys == ["claude-plugins-official", "unstable-studios"]'
exit "$FAIL"
