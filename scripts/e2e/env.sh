# Shared settings for the e2e scripts. Sourced, not executed.
# Isolates every AWS call from the developer's real profiles and credentials.

E2E_PORT="${E2E_PORT:-4566}"
E2E_REGION="${E2E_REGION:-us-east-1}"
E2E_ENDPOINT="http://localhost:${E2E_PORT}"

export AWS_CONFIG_FILE=/dev/null
export AWS_SHARED_CREDENTIALS_FILE=/dev/null
export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
export AWS_DEFAULT_REGION="$E2E_REGION"
export AWS_PAGER=""
unset AWS_PROFILE AWS_SESSION_TOKEN

# A dedicated tmux socket so the harness never touches the developer's own sessions.
E2E_TMUX_SOCKET="${E2E_TMUX_SOCKET:-cloudlens-e2e}"
E2E_SESSION="${E2E_SESSION:-cloudlens}"
E2E_COLS="${E2E_COLS:-200}"
E2E_ROWS="${E2E_ROWS:-50}"

# Recent AWS CLI versions send CRC checksums by default; keep requests compatible with LocalStack.
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required
export AWS_RESPONSE_CHECKSUM_VALIDATION=when_required

require() {
  local missing=() c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing+=("$c"); done
  if ((${#missing[@]})); then
    echo "e2e: missing required tools: ${missing[*]}" >&2
    exit 1
  fi
}
