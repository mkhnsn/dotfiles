#!/usr/bin/env bash
set -euo pipefail

# Minimal diagnostics for this dotfiles/chezmoi setup.
# Safe to run anywhere; should never fail hard just because something is missing.

ok()   { printf "✅ %s\n" "$*"; }
warn() { printf "⚠️  %s\n" "$*"; }
info() { printf "ℹ️  %s\n" "$*"; }

have() { command -v "$1" >/dev/null 2>&1; }

hr() { printf "\n--- %s ---\n" "$*"; }

hr "Core binaries"
if have chezmoi; then ok "chezmoi: $(chezmoi --version)"; else warn "chezmoi: MISSING"; fi
if have zsh; then ok "zsh:    $(zsh --version)"; else warn "zsh:    MISSING"; fi
if have git; then ok "git:    $(git --version)"; else warn "git:    MISSING"; fi
if have gh; then ok "gh:     $(gh --version | head -n 1)"; else warn "gh:     MISSING"; fi
if have op; then ok "op:     $(op --version 2>/dev/null || true)"; else info "op:     not installed (optional: chezmoi apply reads Doppler, not 1Password)"; fi

hr "Deploy tooling"
if have doppler; then ok "doppler:   $(doppler --version 2>/dev/null)"; else warn "doppler:   MISSING (installed on full_setup machines)"; fi
if have doppler && [[ -z "$(cd "$HOME" && doppler configure get token --plain 2>/dev/null)" ]]; then warn "doppler:   no token for ~; run: doppler login (workstation) or set a read-only service token (headless)"; fi
# Templates read Doppler; a leftover onepasswordRead would make chezmoi apply wait on the
# 1Password app, which is locked away from the desk. The JFrog template is the known one
# (dev_openshift machines only, until #204 moves it out).
if have chezmoi && src="$(chezmoi source-path 2>/dev/null)" && [[ -d "$src" ]]; then
  op_pattern='\bonepassword(Read|Document|DetailsFields|ItemFields)?\b|\{\{[^}]*\b(secret|secretJSON)\b|output "op"'
  # Not calls: comments, the [onepassword] TOML table, mac-setup's check_/help_/act_ functions and
  # table row, and its WORKSTATION_ONLY list. .chezmoitemplates includes have no .tmpl suffix.
  # A comment or the WORKSTATION_ONLY list only counts as a non-call without a {{ (templates render comments).
  op_notcalls=':[0-9]+:(\[onepassword\]|onepassword[|]|.*_onepassword)'
  op_notcalls_nobrace='^[^:]+:[0-9]+:([[:space:]]*#|WORKSTATION_ONLY=)([^{]|\{([^{]|$))*$'
  op_templates="$({ grep -rnE "$op_pattern" "$src" --include='*.tmpl' 2>/dev/null; grep -rnE "$op_pattern" "$src/.chezmoitemplates" 2>/dev/null; } | grep -Ev "$op_notcalls" | grep -Ev "$op_notcalls_nobrace" | cut -d: -f1 | sort -u | sed "s|^$src/||" | grep -Ev '^(dot_config/private_jfrog-env|\.chezmoi\.toml)\.tmpl$' || true)"
  if [[ -z "$op_templates" ]]; then ok "chezmoi templates: no 1Password reads outside the JFrog one (dev_openshift)"; else warn "chezmoi templates read 1Password (apply would wait on the app): $(echo "$op_templates" | paste -sd ' ' -)"; fi
fi
if have terraform; then ok "terraform: $(CHECKPOINT_DISABLE=1 terraform version 2>/dev/null | head -n 1)"; else warn "terraform: MISSING (installed on full_setup machines)"; fi

hr "Node toolchain (mise)"
if have mise; then
  ok "mise:   $(mise --version 2>/dev/null)"
else
  warn "mise:   MISSING (Brewfile on macOS, run_linux-dev-tools on Linux)"
fi

# Every zsh gets the mise shims from ~/.zshenv, so `ssh host 'pnpm test'` sees the same
# node and pnpm as a prompt does.
mise_shims="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}/shims"
for tool in node pnpm; do
  if ! have "$tool"; then
    warn "$tool:   MISSING (run: cd ~ && mise install)"
    continue
  fi
  if tool_ver=$("$tool" --version 2>&1); then
    ok "$tool:   $tool_ver ($(command -v "$tool"))"
  else
    warn "$tool:   BROKEN — $(echo "$tool_ver" | head -1)"
  fi
  if have zsh; then
    noninteractive="$(zsh -c "command -v $tool" 2>/dev/null || true)"
    case "$noninteractive" in
      "$mise_shims/$tool") ok "$tool in non-interactive zsh: mise shim" ;;
      *) warn "$tool in non-interactive zsh: ${noninteractive:-<none>} (expected $mise_shims/$tool from ~/.zshenv)" ;;
    esac
  fi
done

if have fnm; then warn "fnm:    still installed at $(command -v fnm); mise replaced it (run_after_mise-2-cleanup removes it once mise works)"; fi
if [[ -n "${PNPM_HOME:-}" ]]; then warn "PNPM_HOME is set ($PNPM_HOME); the dotfiles no longer set it"; fi

hr "SSH connection sharing"
if [[ "$(uname -s)" == "Darwin" ]] && have ssh; then
  # Macs only: Linux hosts get their ssh config from Ansible.
  ssh_g="$(ssh -G example.invalid 2>/dev/null || true)"
  if grep -qx 'controlmaster auto' <<<"$ssh_g"; then
    ok "ssh:    ControlMaster auto (one connection per host)"
  else
    warn "ssh:    ControlMaster is off in ~/.ssh/config; run: chezmoi apply ~/.ssh/config"
  fi
fi

hr "Away from the desk"
if [[ -n "${CODESPACES:-}" ]]; then info "fallback key: not used in Codespaces (commits aren't signed there)"
elif [[ -f "$HOME/.ssh/id_ed25519_remote" ]]; then ok "fallback key: ~/.ssh/id_ed25519_remote (git signing and push use it without 1Password)"; else warn "fallback key ~/.ssh/id_ed25519_remote missing: git waits on 1Password in ssh, mosh and Claude Code sessions (run: chezmoi apply)"; fi

hr "Useful paths"
info "HOME:        ${HOME}"
info "XDG_CACHE:   ${XDG_CACHE_HOME:-$HOME/.cache}"
info "ZDOTDIR:     ${ZDOTDIR:-$HOME}"

# Where we expect zsh compdump
ZSH_COMPDUMP_DEFAULT="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump"
info "compdump:    ${ZSH_COMPDUMP_DEFAULT}"
[[ -r "$ZSH_COMPDUMP_DEFAULT" ]] && ok "compdump exists" || info "compdump missing (will be created on next compinit)"

hr "zsh plugins present"
PLUGDIR="$HOME/.config/zsh/plugins"
if [[ -d "$PLUGDIR" ]]; then
  ls -1 "$PLUGDIR" | sed 's/^/ - /'
else
  warn "No plugin dir at $PLUGDIR"
fi

hr "zsh completion wiring"
# Run a login interactive zsh so it loads your dotfiles, then inspect state.
# If zsh isn't installed, skip.
if have zsh; then
  zsh -lic '
    set -e
    echo "fpath (first 10):"
    print -l $fpath | head -n 10 | sed "s/^/ - /"

    echo ""
    echo "Completion mappings (_comps):"
    echo " - npm  -> ${_comps[npm]-<none>}"
    echo " - pnpm -> ${_comps[pnpm]-<none>}"
    echo " - gh   -> ${_comps[gh]-<none>}"
    echo " - git  -> ${_comps[git]-<none>}"

    echo ""
    echo "Autoload checks (whence -v):"
    whence -v _npm 2>/dev/null || echo "_npm not found"
    whence -v _pnpm 2>/dev/null || echo "_pnpm not found"
    whence -v _gh 2>/dev/null || echo "_gh not found"
    whence -v _git 2>/dev/null || echo "_git not found"

    echo ""
    echo "Managed completion files (if present):"
    for f in "$HOME/.config/zsh/completions/_npm" "$HOME/.config/zsh/completions/_pnpm" "$HOME/.config/zsh/completions/_gh"; do
      [[ -r "$f" ]] && echo " - $f" || true
    done
  ' 2>/dev/null || warn "zsh completion check failed (non-fatal)"
else
  warn "Skipping zsh completion wiring (zsh not installed)"
fi

hr "Homebrew linkage (macOS only)"
if have brew; then
  # Quick check: try a few key binaries for dylib load errors
  broken=()
  for bin in node ruby python3; do
    if have "$bin"; then
      if ! "$bin" --version >/dev/null 2>&1; then
        broken+=("$bin")
      fi
    fi
  done
  if (( ${#broken[@]} > 0 )); then
    warn "Broken binaries detected: ${broken[*]}"
    warn "Likely cause: brew upgraded a dependency without relinking dependents"
    warn "Fix: brew reinstall ${broken[*]}"
  else
    ok "Key binaries load OK"
  fi
else
  info "brew not installed — skipping linkage check"
fi

hr "Claude Code plugins"
# Studio plugins should be at the latest release: claude-plugins-update runs daily on the
# build hosts (echo-core's cron), and Claude Code updates them when an interactive session
# starts. The marketplace repo is public, so this reads each plugin.json without signing in.
installed="$HOME/.claude/plugins/installed_plugins.json"
catalog="$HOME/.claude/plugins/marketplaces/unstable-studios/.claude-plugin/marketplace.json"
if ! have jq || ! have curl; then
  info "jq or curl missing; skipping the plugin version check"
elif [[ ! -f "$installed" ]]; then
  info "no Claude Code plugins installed"
else
  while read -r name ver; do
    [[ -n "$name" ]] || continue
    src="$(jq -r --arg n "$name" '.plugins[] | select(.name == $n) | .source | strings' "$catalog" 2>/dev/null || true)"
    latest=""
    if [[ "$src" == ./* ]]; then
      latest="$(curl -fsSL --max-time 10 "https://raw.githubusercontent.com/unstable-studios/claude-plugins/main/${src#./}/.claude-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true)"
    fi
    if [[ -z "$latest" ]]; then
      info "$name: $ver installed (couldn't read the latest release)"
    elif [[ "$ver" == "$latest" ]]; then
      ok "$name: $ver (latest)"
    elif [[ "$(printf '%s\n%s\n' "$ver" "$latest" | sort -V | tail -n 1)" == "$latest" ]]; then
      warn "$name: $ver installed, $latest released; run: claude-plugins-update"
    else
      ok "$name: $ver (ahead of the $latest release)"
    fi
  done < <(jq -r '.plugins // {} | to_entries[] | select(.key | endswith("@unstable-studios")) | (.value | map(select(.scope == "user")) | first | .version // empty) as $v | select($v) | "\(.key | split("@")[0]) \($v)"' "$installed" 2>/dev/null || true)
fi

hr "Git config signing sanity"
if have git; then
  # Only show relevant config, and redact obvious key material.
  git config --list --show-origin \
    | grep -Ei 'signing|gpg|ssh|allowed|credential|gh' \
    | sed -E 's/(ssh-(ed25519|rsa) )[^ ]+/\1<redacted>/' \
    || true
fi

hr "GitHub auth quick check"
if have gh; then
  # This prints status without dumping tokens.
  gh auth status -h github.com 2>/dev/null || info "gh auth status unavailable (not logged in?)"
fi

hr "tmux config"
if have tmux; then
  # tmux loads ~/.tmux.conf instead of ~/.config/tmux/tmux.conf when both exist.
  if [[ -e "$HOME/.tmux.conf" ]]; then
    warn "~/.tmux.conf exists and overrides the dotfiles' ~/.config/tmux/tmux.conf. Fold anything worth keeping into the dotfiles, then delete it."
  else
    ok "tmux uses ~/.config/tmux/tmux.conf"
  fi
fi

hr "Done"
ok "doctor.sh completed"