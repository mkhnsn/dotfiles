# Sourced by git-ssh and ssh-sign. away_from_desk succeeds when the 1Password agent can't
# be asked for approval, so the caller uses the on-disk per-machine key instead of waiting
# on an unlock prompt nobody can answer. Best effort: a launchd job that lost its
# environment, or one started from a tmux server that began in a terminal, looks like the desk.
away_from_desk() {
  # Claude Code, including Remote Control sessions
  [[ -n "${CLAUDECODE:-}" ]] && return 0
  # ssh and mosh logins (mosh-server keeps the ssh environment)
  [[ -n "${SSH_CONNECTION:-}" || -n "${SSH_CLIENT:-}" ]] && return 0
  # Inside tmux the pane's environment dates from when the pane opened, so a pane opened
  # at the desk has no SSH_CONNECTION after a later mosh attach. tmux copies it into the
  # session on each attach (update-environment), so ask tmux too. Only attach and
  # new-session update it, so a mosh client that reconnects or roams after a later local
  # attach still reads "desk". With grouped sessions or two clients the answer can also
  # belong to another client: a wrong "away" costs nothing, a wrong "desk" waits on an
  # unseen prompt.
  # The socket test skips a stale TMUX whose server is gone.
  if [[ -n "${TMUX:-}" && -S "${TMUX%%,*}" ]] && command -v tmux >/dev/null 2>&1; then
    case "$(tmux show-environment SSH_CONNECTION 2>/dev/null)" in
      SSH_CONNECTION=?*) return 0 ;;
    esac
  fi
  # A launchd job (LaunchAgent, brew service): launchd sets XPC_SERVICE_NAME to the job's
  # label, while terminals and apps have 0 or application.*
  case "${XPC_SERVICE_NAME:-}" in ''|0|application.*) ;; *) return 0 ;; esac
  return 1
}

# True when no 1Password agent socket exists (macOS / Linux paths).
no_1password_agent() {
  [[ -S "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ]] && return 1
  [[ -S "$HOME/.1password/agent.sock" ]] && return 1
  return 0
}
