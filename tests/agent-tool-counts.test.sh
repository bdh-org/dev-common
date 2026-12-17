#!/usr/bin/env bash
# agent-tool-counts.test.sh -- the tool-count step prints names and counts, never a
# command's arguments (bdh-org/home-infra#2283). Runs the step's real script.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

python3 - "$ROOT/.github/workflows/agent-issue-to-pr.yml" "$TMP/step.sh" <<'PY'
import sys, textwrap
lines = open(sys.argv[1]).read().splitlines()
i = next(i for i, l in enumerate(lines) if "name: Count the agent's tool calls" in l)
j = next(k for k in range(i, len(lines)) if lines[k].strip() == "run: |")
body = []
for l in lines[j + 1:]:
    if l.strip() and not l.startswith(" " * 10):
        break
    body.append(l)
open(sys.argv[2], "w").write(textwrap.dedent("\n".join(body)) + "\n")
PY

use() { printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"%s","input":{"command":"%s"}}]}}' "$1" "$2"; }
printf '[%s,%s,%s,%s,{"type":"result"}]' \
  "$(use Bash 'gh pr checks 5')" "$(use Bash 'TOKEN=hunter2 make test')" \
  "$(use Bash 'sleep 600')" "$(use Read '')" > "$TMP/exec.json"

out="$(EXECUTION_FILE="$TMP/exec.json" bash "$TMP/step.sh")"
for want in 'tool calls: 4' 'sleeping: 2' $'3\tBash' $'1\tRead' $'1\tmake' $'1\tsleep'; do
  grep -qF -- "$want" <<<"$out" || { echo "NOT OK - missing '$want' in:"; echo "$out"; exit 1; }
done
if grep -qF hunter2 <<<"$out"; then echo "NOT OK - a command argument was printed"; exit 1; fi
echo "ok     - tool counts"
