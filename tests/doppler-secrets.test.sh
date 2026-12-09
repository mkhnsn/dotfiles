#!/bin/bash
# Doppler-backed templates (private_dot_ntfy.yml.tmpl) and their .chezmoiignore.tmpl gating,
# against a stub `doppler` for the base and wsl configs. No 1Password: a stub `op` fails.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHEZMOI="$(command -v chezmoi)" || { echo "chezmoi not found"; exit 2; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()   { echo "ok   $1"; }
bad()  { echo "FAIL $1"; FAIL=1; }

mkdir -p "$T/bin" "$T/nodoppler" "$T/home"
# The stub answers `doppler me` (signed in unless DOPPLER_STUB_SIGNED_OUT is set) and
# `doppler secrets download --json --no-file --project P --config C`, logging each call.
cat > "$T/bin/doppler" <<'STUB'
#!/bin/sh
echo "$* @$(pwd)" >> "$DOPPLER_STUB_LOG"
case "$1" in
  me) [ -z "${DOPPLER_STUB_SIGNED_OUT:-}" ] || { echo "Doppler Error: you must provide a token" >&2; exit 1; }; echo '{}' ;;
  secrets)
    case "$*" in
      *"--config base"*) echo '{"NTFY_USER_KEY":"base-user","NTFY_API_TOKEN":"base-token","CF_MCP_TOKEN":"cf","HA_MCP_TOKEN":"ha","HA_CLAUDE_WEBHOOK":"wh","CLAUDE_GH_CLIENT_ID":"1","CLAUDE_GH_APP_KEY":"k"}' ;;
      *"--config wsl"*)  echo '{"NTFY_USER_KEY":"wsl-user","NTFY_API_TOKEN":"wsl-token"}' ;;
      *) echo "Doppler Error: config not found" >&2; exit 1 ;;
    esac ;;
  *) exit 1 ;;
esac
STUB
printf '#!/bin/sh\necho "op $*" >> "%s/op.log"\nexit 1\n' "$T" > "$T/bin/op"
cp "$T/bin/op" "$T/nodoppler/op"
# A PATH with no doppler at all: /usr/bin has one on Fedora (the rpm), so only links to sh.
ln -s "$(command -v sh)" "$T/nodoppler/sh"
chmod +x "$T/bin/doppler" "$T/bin/op" "$T/nodoppler/op"
export DOPPLER_STUB_LOG="$T/doppler.log"

# config <doppler_config> [full_setup]: a chezmoi config like the one .chezmoi.toml.tmpl writes
# (an empty doppler_config leaves it out, like a config from before it existed).
config() {
  printf '[data]\n  hostname = "test-host"\n  ntfy_title = "Test Host"\n  full_setup = %s\n  op_mode = "account"\n' "${2:-true}" > "$T/chezmoi.toml"
  [ -z "$1" ] || printf '  doppler_config = "%s"\n' "$1" >> "$T/chezmoi.toml"
}
render() { # path-dir template; $T/nodoppler is used alone, the others with the system dirs
  local path="$1:/usr/bin:/bin"; [ "$1" = "$T/nodoppler" ] && path="$1"
  cd / && env -u SSH_CONNECTION -u DOPPLER_TOKEN PATH="$path" HOME="$T/home" \
    "$CHEZMOI" execute-template --config "$T/chezmoi.toml" --source "$ROOT" < "$ROOT/$2" 2>&1
}

for c in base wsl; do
  config "$c"; : > "$DOPPLER_STUB_LOG"
  out="$(render "$T/bin" private_dot_ntfy.yml.tmpl)"
  if printf '%s' "$out" | grep -qx "  user_key: \"$c-user\"" && printf '%s' "$out" | grep -qx "  api_token: \"$c-token\""; then
    ok "$c: ntfy keys from dotfiles/$c"; else bad "$c: ntfy render: $out"; fi
  printf '%s' "$out" | grep -qx 'title: "Test Host"' && ok "$c: title" || bad "$c: title"
  [ "$(printf '%s' "$out" | head -n 1)" = "---" ] && ok "$c: starts with ---" || bad "$c: first line isn't ---"
  grep -q -- "--project dotfiles" "$DOPPLER_STUB_LOG" && grep -q -- "--config $c" "$DOPPLER_STUB_LOG" &&
    ok "$c: reads project dotfiles, config $c" || bad "$c: doppler calls: $(cat "$DOPPLER_STUB_LOG")"
  # Started from /, both the sign-in check and the read run in the destination dir.
  [ "$(grep -c "@$T/home\$" "$DOPPLER_STUB_LOG")" -eq 2 ] && ok "$c: doppler runs in the destination dir" ||
    bad "$c: doppler cwd: $(cat "$DOPPLER_STUB_LOG")"
  [ "$(grep -c '^secrets' "$DOPPLER_STUB_LOG")" -eq 1 ] && ok "$c: one secrets download" || bad "$c: $(grep -c '^secrets' "$DOPPLER_STUB_LOG") downloads"
  ign="$(render "$T/bin" .chezmoiignore.tmpl)"
  printf '%s\n' "$ign" | grep -qxF .ntfy.yml && bad "$c: .ntfy.yml ignored" || ok "$c: .ntfy.yml kept"
  # The Claude sessions app's gh wrapper: only where the config holds the app's secrets.
  if [ "$c" = base ]; then
    printf '%s\n' "$ign" | grep -qxE '\.local/bin/(gh|claude-gh)' && bad "base: gh wrapper ignored" || ok "base: gh wrapper kept"
  else
    [ "$(printf '%s\n' "$ign" | grep -cxE '\.local/bin/(gh|claude-gh)')" -eq 2 ] && ok "$c: gh wrapper skipped" || bad "$c: gh wrapper kept"
  fi
done

# A config written before doppler_config existed (no `chezmoi init` since) still reads base.
config ""; : > "$DOPPLER_STUB_LOG"; out="$(render "$T/bin" private_dot_ntfy.yml.tmpl)"
printf '%s' "$out" | grep -qx '  user_key: "base-user"' && ok "no doppler_config yet: base" || bad "no doppler_config yet: $out"

config base; out="$(DOPPLER_STUB_SIGNED_OUT=1 render "$T/bin" private_dot_ntfy.yml.tmpl)"
printf '%s' "$out" | grep -q "Doppler isn't signed in or can't be reached" && ok "signed out: fails with what to run" || bad "signed out: $out"

config other; ign="$(render "$T/bin" .chezmoiignore.tmpl)"
printf '%s\n' "$ign" | grep -qxF .ntfy.yml && ok "config without the ntfy keys: skipped" || bad "config without the keys: kept"
config base; ign="$(render "$T/nodoppler" .chezmoiignore.tmpl)"
printf '%s\n' "$ign" | grep -qxF .ntfy.yml && ok "no doppler CLI: skipped" || bad "no doppler CLI: kept"
printf '%s\n' "$ign" | grep -qxF .local/bin/gh && ok "no doppler CLI: gh wrapper skipped" || bad "no doppler CLI: gh wrapper kept"
config base false; ign="$(render "$T/bin" .chezmoiignore.tmpl)"
printf '%s\n' "$ign" | grep -qxF .ntfy.yml && ok "lite setup: skipped" || bad "lite setup: kept"

# .chezmoi.toml.tmpl: doppler_config defaults to wsl on WSL, base elsewhere, and persists.
initdata() { # extra json fields
  printf '{"hostname":"h","is_server":false,"full_setup":true,"ntfy_title":"h","dev_openshift":false,"work_git_name":"","work_git_email":"","work_repo_dir":"~/src/work"%s}' "$1"
}
# An empty config, so this machine's own chezmoi data (maybe with doppler_config) stays out.
: > "$T/empty.toml"
init() { env -u DOTFILES_DOPPLER_CONFIG -u OP_SERVICE_ACCOUNT_TOKEN "$CHEZMOI" execute-template --init --config "$T/empty.toml" --source "$ROOT" --override-data "$1" < "$ROOT/.chezmoi.toml.tmpl" 2>&1; }
want_config() { # name json want
  local got; got="$(init "$2" | sed -n 's/^  doppler_config = "\(.*\)"$/\1/p')"
  [ "$got" = "$3" ] && ok "init: $1 gets config $3" || bad "init: $1 gets config '$got', want $3"
}
want_config "WSL kernel" "$(initdata ',"chezmoi":{"kernel":{"osrelease":"5.15.167.4-microsoft-standard-WSL2"}}')" wsl
want_config "other Linux" "$(initdata ',"chezmoi":{"kernel":{"osrelease":"6.17.1-300.fc43.x86_64"}}')" base
want_config "persisted value" "$(initdata ',"doppler_config":"wsl"')" wsl
init "$(initdata '')" | grep -qx '  doppler_config = "base"' && ok "init: doppler_config in [data]" || bad "init: doppler_config missing from [data]"

# End-of-apply summary: no CLI, or the CLI arrived during the apply (a new Linux machine) and
# ~/.ntfy.yml wasn't written; nothing once the file is there, or for a config without the keys.
summary() { # path-dir; prints the "Needs your attention" block
  local path="$1:/usr/bin:/bin"; [ "$1" = "$T/nodoppler" ] && path="$1"
  render "$T/bin" run_after_zz-todo-summary.sh.tmpl > "$T/summary.sh"
  ( cd / && env -u SSH_CONNECTION CODESPACES=1 HOME="$T/home" XDG_STATE_HOME="$T/state" PATH="$path" \
      "$BASH" "$T/summary.sh" 2>&1 )
}
for t in awk mkdir rm cat; do ln -sf "$(command -v "$t")" "$T/nodoppler/$t"; done
config base
rm -f "$T/home/.ntfy.yml"
# Captured first: grep -q on a pipe would cut it short, and pipefail would count that.
nocli="Doppler CLI isn't installed, so ~/.ntfy.yml was skipped"
late="ntfy: ~/.ntfy.yml wasn't written, since the Doppler CLI was installed during this apply"
out="$(summary "$T/nodoppler")"; grep -qF "$nocli" <<< "$out" && ok "summary: no CLI" || bad "summary: no CLI not flagged: $out"
out="$(summary "$T/bin")"; grep -qF "$late" <<< "$out" && ok "summary: CLI arrived during the apply" || bad "summary: missing ntfy not flagged: $out"
touch "$T/home/.ntfy.yml"
out="$(summary "$T/bin")"; grep -qF "ntfy" <<< "$out" && bad "summary: flags a written ntfy.yml: $out" || ok "summary: quiet once written"
rm -f "$T/home/.ntfy.yml"; config other
out="$(summary "$T/bin")"; grep -qF "ntfy" <<< "$out" && bad "summary: flags a config without the keys: $out" || ok "summary: quiet for a config without the keys"
[ -e "$T/op.log" ] && bad "1Password was called: $(cat "$T/op.log")" || ok "no 1Password calls"
exit "$FAIL"
