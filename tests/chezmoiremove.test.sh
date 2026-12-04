#!/bin/bash
# .chezmoiremove: chezmoi apply removes exactly the targets that moved to the unst plugin or
# out of the dotfiles (#204), and nothing the dotfiles still deploy.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
got="$(chezmoi execute-template --source "$ROOT" < "$ROOT/.chezmoiremove" | grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$')"
want=".claude/skills/doctor
.claude/skills/apple-app
.claude/skills/coding-rules
.claude/skills/deck-copy
.claude/skills/new-repo
.claude/skills/next
.claude/skills/pr
.claude/skills/reviews
.claude/skills/sweep
.claude/skills/ui-copy
.claude/agents/architect.md
.claude/agents/debugger.md
.claude/agents/docs.md
.claude/agents/refactorer.md
.claude/agents/reviewer.md
.claude/agents/security.md
.claude/agents/tester.md
.claude/agents/ux-reviewer.md
.claude/scripts/guard-main-branch.sh
.claude/scripts/nudge-speckit.sh
.claude/scripts/nudge-echo-libs.sh
.claude/scripts/post-edit-lint.sh
.claude/scripts/guard-destructive.sh
.local/bin/cf-mcp-headers
.config/jfrog-env
.config/shell/openshift.zsh
.config/git/work.gitconfig
.local/bin/crc-hosts"
if [ "$got" = "$want" ]; then echo "ok   exact list"; else echo "FAIL list differs:"; diff <(echo "$want") <(echo "$got"); FAIL=1; fi
# Exact paths only: a glob could reach a kept file.
if printf '%s\n' "$got" | grep -q '[][*?{}]'; then echo "FAIL glob characters in the list"; FAIL=1; else echo "ok   no globs"; fi
# Nothing the dotfiles still deploy, and none of their source files.
for keep in .claude/skills/dotfiles-doctor .claude/skills/dotfiles-doctor/SKILL.md .claude/rules \
  .claude/rules/cloudflare.md .claude/rules/frontend.md .claude/rules/github-actions.md .claude/rules/node.md \
  .claude/scripts/ha-session.sh .claude/scripts/statusline.sh .claude/CLAUDE.md .claude/settings.json \
  .local/bin/claude-memory .local/bin/claude-sync .claude .claude/skills .claude/agents .claude/scripts .local/bin \
  .config .config/shell .config/shell/env.zsh .config/shell/aliases.zsh .config/git .config/git/ssh-sign \
  .local/bin/helm .local/bin/podman .local/bin/oc .gitconfig .gitconfig.local; do
  if printf '%s\n' "$got" | grep -qxF "$keep"; then echo "FAIL removes kept $keep"; FAIL=1; fi
done
[ "$FAIL" -eq 0 ] && echo "ok   kept paths not listed"
# None of them is still deployed. source-path renders .chezmoiignore.tmpl, so it needs the
# data that template reads; only "not managed" / "not in source state" counts as a pass.
dest="$(mktemp -d)"; trap 'rm -rf "$dest"' EXIT
while read -r t; do
  if out="$(chezmoi source-path --source "$ROOT" --destination "$dest" \
    --override-data '{"full_setup":true,"op_mode":"account"}' "$dest/$t" 2>&1)"; then
    echo "FAIL $t is still in the source state ($out)"; FAIL=1
  elif ! printf '%s' "$out" | grep -qE 'not managed|not in source state'; then
    echo "FAIL source-path for $t: $out"; FAIL=1
  fi
done <<< "$got"
[ "$FAIL" -eq 0 ] && echo "ok   none still in the source state"
exit "$FAIL"
