#!/usr/bin/env bash
# Visual smoke test: opens every AWS view in a real cloudlens TUI against seeded
# LocalStack and checks that the seeded fixtures are on screen.
# Screens are saved to .e2e/snapshots/<step>.txt for review.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/scripts/e2e/env.sh"
require tmux
TUI="$ROOT/scripts/e2e/tui.sh"
SNAPS="$ROOT/.e2e/snapshots"

pass=0
fail=0
failed=()

rm -rf "$SNAPS"
mkdir -p "$SNAPS"
trap '"$TUI" stop' EXIT

# check <step-name> <command> <text-that-must-appear>...
check() {
  local name="$1" cmd="$2" ok=1 text
  shift 2
  [[ -n "$cmd" ]] && "$TUI" cmd "$cmd"
  for text in "$@"; do
    if ! "$TUI" wait "$text" 15 >/dev/null 2>&1; then
      echo "  FAIL  $name: '$text' not on screen"
      ok=0
      break
    fi
  done
  "$TUI" snap "$SNAPS/$name.txt" >/dev/null
  record "$name" "$ok"
}

record() {
  if [[ "$2" == 1 ]]; then
    echo "  ok    $1"
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    failed+=("$1")
  fi
}

# Names in the SQS table's Name column, top to bottom.
sqs_names() {
  grep -E '^│ http' "$1" | awk '{print $3}' | grep '^cl-e2e-' | paste -sd' ' -
}

echo "Starting cloudlens (aws --localstack -r $E2E_REGION)"
if ! "$TUI" start; then
  echo "  FAIL  startup"
  exit 1
fi

check ec2      ""        "EC2" "cl-e2e-web-1" "cl-e2e-worker-1" "t3.micro"
check s3       s3        "Bucket-Name" "cl-e2e-assets" "cl-e2e-logs"
"$TUI" select cl-e2e-assets && "$TUI" keys Enter
check s3-objects ""      "config.json" "Folder"
check sg       sg        "Group-Name" "cl-e2e-web-sg"
check ebs      ebs       "Volume-Id" "available"
check vpc      vpc       "VPC-Id" "10.42.0.0/16"
"$TUI" select 10.42.0.0/16 && "$TUI" keys s
check subnet   ""        "Subnet-Id" "10.42.1.0/24"
check iam-user iam:u     "User-Name" "cl-e2e-alice" "cl-e2e-bob"
check iam-group iam:g    "Group-Name" "cl-e2e-devs"
check iam-role iam:r     "Role-Name" "cl-e2e-lambda-role"
check lambda   lambda    "Function-Name" "cl-e2e-hello" "cl-e2e-lambda-role"
check sqs      sqs       "Messages-Available" "cl-e2e-orders" "cl-e2e-billing" "cl-e2e-zeta-events" "cl-e2e-jobs.fifo"

# Long tables that also hold LocalStack's built-in entries: page until ours shows.
"$TUI" cmd ec2:S; "$TUI" wait Snapshot-Id >/dev/null 2>&1
"$TUI" find 000000000000 >/dev/null 2>&1; ok=$?
"$TUI" snap "$SNAPS/ec2-snapshot.txt" >/dev/null
[[ $ok == 0 ]] || echo "  FAIL  ec2-snapshot: seeded snapshot not found"
record ec2-snapshot $((ok == 0))

"$TUI" cmd ec2:i; "$TUI" wait Image-Id >/dev/null 2>&1
"$TUI" find cl-e2e-image >/dev/null 2>&1; ok=$?
"$TUI" snap "$SNAPS/ec2-image.txt" >/dev/null
[[ $ok == 0 ]] || echo "  FAIL  ec2-image: cl-e2e-image not found"
record ec2-image $((ok == 0))

# Interaction: sorting SQS by name reorders the rows.
"$TUI" cmd sqs; "$TUI" wait cl-e2e-orders >/dev/null 2>&1
"$TUI" keys N
sleep 1
"$TUI" snap "$SNAPS/sqs-sort-name.txt" >/dev/null
got=$(sqs_names "$SNAPS/sqs-sort-name.txt")
want_asc="cl-e2e-billing cl-e2e-jobs.fifo cl-e2e-orders cl-e2e-zeta-events"
want_desc="cl-e2e-zeta-events cl-e2e-orders cl-e2e-jobs.fifo cl-e2e-billing"
if [[ "$got" == "$want_asc" || "$got" == "$want_desc" ]]; then ok=1; else
  echo "  FAIL  sqs-sort-name: got '$got'"
  ok=0
fi
record sqs-sort-name $ok

echo
echo "$pass passed, $fail failed. Screens: ${SNAPS#$ROOT/}/"
if ((fail)); then
  echo "Failed: ${failed[*]}"
  exit 1
fi
