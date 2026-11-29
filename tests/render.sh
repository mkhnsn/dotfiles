#!/bin/bash
# Render templated scripts into tests/.build with fixed test data, for tests and shellcheck.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/tests/.build"
mkdir -p "$OUT"
# --override-data merges with this machine's own chezmoi data, so every key the script
# reads is set here.
render() { chezmoi execute-template --source "$ROOT" --override-data "$2" < "$ROOT/$1"; }
render dot_local/bin/executable_mac-setup.tmpl '{"hostname":"Test-Mac","is_server":false,"op_mode":"account","doppler_config":"base"}' > "$OUT/mac-setup"
render dot_local/bin/executable_mac-setup.tmpl '{"hostname":"Test-Mac","is_server":true,"op_mode":"account","doppler_config":"base"}'  > "$OUT/mac-setup-server"
render dot_local/bin/executable_ha-mcp.tmpl '{"doppler_config":"base"}' > "$OUT/ha-mcp"
echo "rendered into $OUT"
