# Global instructions

These apply in every project. Project-level CLAUDE.md files take precedence. The studio
conventions come from the `unst` plugin (`unst:conventions`). File-specific rules (frontend,
Node, Cloudflare, CI) live in `~/.claude/rules/` and load with matching files.

## About me
- Mike Hansen. I run Unstable Studios (write it in title case; `unstable-studios` only in slugs, URLs and paths) and do IT and identity work for Fog Cutter Holdings. Explain at an experienced engineer's level.
- Email for anything in a product, config or account: mike@unstablestudios.com, never my personal address.
- Chrome is the browser everywhere; never suggest Edge. Outside Microsoft 365 and Intune, don't propose Entra sign-in: apps use Auth0, internal tools Cloudflare Access.

## Writing
- Summaries for clients are paste-ready Slack text in a code block, written as me.

## Git and PRs
- Don't merge PRs unless I ask. An ask covers that batch of work only. After a PR merges, delete its branch locally and on the remote without asking.
- Don't add the `claude` label: on org repos a session adds it as the Claude Sessions bot, which starts no run. Only my own label does; ask me to add it.

## Environment
- Repos live under `~/src` (ghq). Resolve a repo name to its path with `find-repo <name>`.
- Dotfiles (including this file, `~/.claude/rules/` and `~/.claude/settings.json`) are managed by chezmoi in `~/.local/share/chezmoi`. Edit the source there, not the files in `~/.claude`, then `chezmoi apply`.
