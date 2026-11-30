#!/usr/bin/env bash
# Drives cloudlens inside a detached tmux session so the screen can be read as text.
#
#   tui.sh start [cloudlens args...]   launch (default: aws --localstack -r $E2E_REGION)
#   tui.sh cmd <command>               run a ':' command, e.g. tui.sh cmd sqs
#   tui.sh keys <tmux-key>...          send raw tmux keys: Enter, Escape, Down; shift+c sorts are just "C"
#   tui.sh type <text>                 type literal text
#   tui.sh wait <text> [timeout_s]     block until <text> is on screen (default 15s)
#   tui.sh find <text> [max_pages]     page down a long table until <text> is visible
#   tui.sh select <text>               move the cursor to the visible row containing <text>
#   tui.sh snap [file]                 print the screen (and save it to file if given)
#   tui.sh stop                        quit cloudlens and remove the session
#
# Watch live (read-only) from another terminal: tmux -L cloudlens-e2e attach -r -t cloudlens
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/scripts/e2e/env.sh"
require tmux

BIN="${CLOUDLENS_BIN:-$ROOT/execs/cloudlens}"
t() { tmux -L "$E2E_TMUX_SOCKET" "$@"; }

running() { t has-session -t "$E2E_SESSION" 2>/dev/null; }

need_session() {
  running || { echo "tui.sh: no cloudlens session; run 'tui.sh start' first" >&2; exit 1; }
}

screen() { t capture-pane -p -t "$E2E_SESSION"; }

# Polls the screen until it contains $1. Returns 1 on timeout, 2 if cloudlens exited.
wait_for() {
  local text="$1" timeout="${2:-15}" deadline
  deadline=$((SECONDS + timeout))
  while ((SECONDS < deadline)); do
    if screen | grep -qF -- "$text"; then return 0; fi
    if screen | grep -qF -- "__CLOUDLENS_EXITED__"; then return 2; fi
    sleep 0.25
  done
  return 1
}

case "${1:-}" in
  start)
    shift
    [[ -x "$BIN" ]] || { echo "tui.sh: $BIN not found; run 'make build'" >&2; exit 1; }
    running && t kill-session -t "$E2E_SESSION"
    args=("$@")
    ((${#args[@]})) || args=(aws --localstack -r "$E2E_REGION" --port "$E2E_PORT")
    # cloudlens appends to cloudlens.log in its working directory; keep that out of the repo root.
    mkdir -p "$ROOT/.e2e"
    # Keep the pane open after exit so a crash or panic stays readable via 'snap'.
    t new-session -d -s "$E2E_SESSION" -x "$E2E_COLS" -y "$E2E_ROWS" -c "$ROOT/.e2e" \
      "$(printf '%q ' "$BIN" "${args[@]}"); echo __CLOUDLENS_EXITED__ status=\$?; sleep 86400"
    t set-option -t "$E2E_SESSION" remain-on-exit on >/dev/null
    if ! wait_for "Profile:" 20; then
      echo "tui.sh: cloudlens did not reach its main screen; current screen:" >&2
      screen >&2
      exit 1
    fi
    ;;
  cmd)
    need_session
    # Close any open prompt or detail view first. The pause stops tcell from reading
    # Escape followed by ':' as a single Alt+: key press.
    t send-keys -t "$E2E_SESSION" Escape
    sleep 0.4
    t send-keys -t "$E2E_SESSION" ':'
    sleep 0.2
    t send-keys -t "$E2E_SESSION" -l "$2"
    t send-keys -t "$E2E_SESSION" Enter
    ;;
  keys)
    need_session; shift
    t send-keys -t "$E2E_SESSION" "$@"
    ;;
  type)
    need_session
    t send-keys -t "$E2E_SESSION" -l "$2"
    ;;
  wait)
    need_session
    rc=0; wait_for "$2" "${3:-15}" || rc=$?
    if ((rc != 0)); then
      ((rc == 2)) && echo "tui.sh: cloudlens exited while waiting for '$2'" >&2 \
                  || echo "tui.sh: timed out waiting for '$2'" >&2
      screen >&2
      exit 1
    fi
    ;;
  find)
    # Page through a long table until <text> is visible.
    need_session
    pages="${3:-20}"
    for ((i = 0; i <= pages; i++)); do
      screen | grep -qF -- "$2" && exit 0
      t send-keys -t "$E2E_SESSION" PageDown
      sleep 0.3
    done
    echo "tui.sh: '$2' not found after $pages pages" >&2
    exit 1
    ;;
  select)
    # Move the table cursor to the first visible row containing <text>.
    need_session
    target=$(screen | grep -nF -- "$2" | head -1 | cut -d: -f1)
    [[ -n "$target" ]] || { echo "tui.sh: '$2' is not on screen" >&2; exit 1; }
    # The table header is the line right after the top border; data starts below it.
    header=$(screen | grep -n '┌' | head -1 | cut -d: -f1)
    header=$((header + 1))
    t send-keys -t "$E2E_SESSION" Home
    sleep 0.2
    for ((i = header + 1; i < target; i++)); do t send-keys -t "$E2E_SESSION" Down; done
    sleep 0.2
    ;;
  snap)
    need_session
    if [[ -n "${2:-}" ]]; then mkdir -p "$(dirname "$2")"; screen | tee "$2"; else screen; fi
    ;;
  stop)
    if running; then
      t send-keys -t "$E2E_SESSION" Escape
      t kill-session -t "$E2E_SESSION"
    fi
    ;;
  *)
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
