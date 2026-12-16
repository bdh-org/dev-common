#!/usr/bin/env bash
# claude-host-shim.test.sh -- the CI gate for the claude-prod / claude-dev shims
# that devcontainer/setup-claude.sh installs into /usr/local/bin (finzeug/slingshot#184).
#
# The defect these assertions pin down is not that the shim fails. It is WHAT IT
# SAYS when it fails. `claude-prod` defaults to the literal host `prod`, which
# resolves nowhere, so a repo without the stack-common submodule -- the submodule
# whose setup-stack-hosts.sh writes CLAUDE_PROD_HOST -- gets:
#
#     ssh: Could not resolve hostname prod: Name or service not known
#
# That reads as "production is unreachable from here". A session acted on that
# reading for a full day: it reported having no prod access and routed container
# checks, artifact listings and migration verification through a human by hand.
# The scoped account was usable the entire time. The access was never missing;
# one environment variable was.
#
# So the contract under test is: when the variable is UNSET and the fallback does
# not resolve, name the variable and the script that sets it, and do NOT reach
# ssh at all. And -- the half that keeps this from being a regression -- when the
# variable IS set, behave exactly as before and go straight to ssh.
#
# The shims are heredocs inside setup-claude.sh rather than standalone files, so
# each case extracts the REAL heredoc and runs it. Nothing here re-implements the
# shim. `getent` and `ssh` are stubbed on PATH so resolution is decided by the
# test rather than by whatever DNS the runner happens to have -- otherwise
# claude-dev's `twix` fallback would resolve on twix and not in CI.
#
# Usage:  bash tests/claude-host-shim.test.sh      (or: make test)

set -uo pipefail   # deliberately NOT -e: every case runs, then we report

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP="$REPO_ROOT/devcontainer/setup-claude.sh"

pass=0
fail=0
CASE="(none)"

ok()   { pass=$((pass+1)); echo "ok   $CASE: $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $CASE: $1"; }

check_contains() {  # haystack needle label
  case "$1" in
    *"$2"*) ok "$3" ;;
    *)      bad "$3 -- expected to find '$2' in:"; printf '%s\n' "$1" | sed 's/^/       | /' ;;
  esac
}
check_missing() {   # haystack needle label
  case "$1" in
    *"$2"*) bad "$3 -- did NOT expect '$2' in:"; printf '%s\n' "$1" | sed 's/^/       | /' ;;
    *)      ok "$3" ;;
  esac
}
check_rc() {        # actual expected label
  if [ "$1" = "$2" ]; then ok "$3 (rc=$1)"; else bad "$3 -- rc=$1, expected $2"; fi
}

# --- extract a shim from its heredoc in setup-claude.sh --------------------
extract() {  # marker -> stdout
  awk -v m="$1" '
    $0 ~ ("<<." m "." ) { grab=1; next }
    grab && $0 == m     { grab=0; next }
    grab                { print }
  ' "$SETUP"
}

D="$(mktemp -d)"
trap 'rm -rf "$D"' EXIT

extract CLAUDE_PROD_EOF > "$D/claude-prod"; chmod +x "$D/claude-prod"
extract CLAUDE_DEV_EOF  > "$D/claude-dev";  chmod +x "$D/claude-dev"

for f in claude-prod claude-dev; do
  if [ ! -s "$D/$f" ]; then
    echo "FAIL harness: extracted an EMPTY $f from $SETUP -- the heredoc marker moved."
    exit 1
  fi
  if ! bash -n "$D/$f"; then
    echo "FAIL harness: extracted $f is not valid bash."
    exit 1
  fi
done

# --- stubs: PATH decides resolution, and ssh must be observable ------------
mkdir -p "$D/bin"
# resolves ONLY the names listed in $D/resolvable
cat > "$D/bin/getent" <<'STUB'
#!/usr/bin/env bash
[ "${1:-}" = "hosts" ] || exit 2
grep -qxF "${2:-}" "${RESOLVABLE:-/dev/null}" 2>/dev/null || exit 2
echo "10.0.0.1 ${2}"
STUB
cat > "$D/bin/ssh" <<'STUB'
#!/usr/bin/env bash
echo "STUB-SSH-REACHED args: $*"
# Also record the REMOTE COMMAND -- ssh's last argument -- byte-exactly. The
# echo above flattens argument boundaries, and the boundaries are the whole
# subject of the quoting cases. The `if` keeps the stub's exit status at 0 for
# the cases that ask for no recording.
if [ -n "${SSH_REMOTE_CMD_FILE:-}" ]; then
  printf '%s' "${@: -1}" > "$SSH_REMOTE_CMD_FILE"
fi
STUB
chmod +x "$D/bin/getent" "$D/bin/ssh"

export RESOLVABLE="$D/resolvable"
: > "$RESOLVABLE"

REMOTE_CMD="$D/remote-cmd"
: > "$REMOTE_CMD"

# a readable key, so the key guard never masks what we are testing
FAKE_HOME="$D/home"
mkdir -p "$FAKE_HOME/.config/ai/claude/credentials"
echo "not-a-real-key" > "$FAKE_HOME/.config/ai/claude/credentials/prod-readonly"
echo "not-a-real-key" > "$FAKE_HOME/.config/ai/claude/credentials/dev-readonly"

run() {  # shim env... [-- args...]   ; sets $o and $RC in the CALLER.
  local shim="$1"; shift
  # Everything up to `--` is environment, everything after it is the shim's own
  # argv; with no `--` at all the verb is `docker-ps`, as every host-diagnosis
  # case below wants.
  local -a envs=() argv=()
  while [ "$#" -gt 0 ]; do
    if [ "$1" = "--" ]; then shift; argv=("$@"); break; fi
    envs+=("$1"); shift
  done
  [ "${#argv[@]}" -gt 0 ] || argv=(docker-ps)
  : > "$REMOTE_CMD"
  # Deliberately not o="$(...)": a command substitution is a subshell, so an RC
  # assigned inside it never reaches the test.
  # The env args FIRST: env's -u option must precede the variable assignments,
  # and a `-u` placed after them is taken as the command name (rc=127, not 2).
  env "${envs[@]}" PATH="$D/bin:$PATH" HOME="$FAKE_HOME" RESOLVABLE="$RESOLVABLE" \
    SSH_REMOTE_CMD_FILE="$REMOTE_CMD" \
    bash "$D/$shim" "${argv[@]}" > "$D/out.txt" 2>&1
  RC=$?
  o="$(cat "$D/out.txt")"
}

# === 1. the reported failure: unset var, unresolvable fallback =============
CASE="claude-prod, CLAUDE_PROD_HOST unset and 'prod' does not resolve"
run claude-prod -u CLAUDE_PROD_HOST
check_rc "$RC" 2 "refuses rather than trying"
check_contains "$o" "CLAUDE_PROD_HOST is not set"        "names the variable"
check_contains "$o" "MISSING SETTING, not missing access" "says it is a setting, not access"
check_contains "$o" "setup-stack-hosts.sh"                "names the script that sets it"
check_contains "$o" "stack-common"                        "names the submodule"
check_missing  "$o" "STUB-SSH-REACHED"                    "never reaches ssh"

# === 2. the regression guard: a SET host still goes straight to ssh ========
CASE="claude-prod, CLAUDE_PROD_HOST set to an unresolvable host"
run claude-prod CLAUDE_PROD_HOST=deliberately-unresolvable
check_rc "$RC" 0 "does not second-guess an explicit setting"
check_contains "$o" "STUB-SSH-REACHED"          "reaches ssh"
check_contains "$o" "claude@deliberately-unresolvable" "uses the host it was given"
check_missing  "$o" "MISSING SETTING"           "stays silent when configured"

# === 3. unset but the fallback DOES resolve: unchanged behaviour ===========
CASE="claude-prod, unset but 'prod' resolves"
echo "prod" > "$RESOLVABLE"
run claude-prod -u CLAUDE_PROD_HOST
check_rc "$RC" 0 "uses the working default"
check_contains "$o" "claude@prod"     "ssh's to the default host"
check_missing  "$o" "MISSING SETTING" "no diagnosis when the default works"
: > "$RESOLVABLE"

# === 4. the pre-existing guards still fire ================================
CASE="claude-prod, missing key"
mv "$FAKE_HOME/.config/ai/claude/credentials/prod-readonly" "$D/keep-key"
run claude-prod CLAUDE_PROD_HOST=whatever
check_rc "$RC" 2 "refuses without a key"
check_contains "$o" "missing key at" "still reports the missing key"
mv "$D/keep-key" "$FAKE_HOME/.config/ai/claude/credentials/prod-readonly"

CASE="claude-prod, no arguments"
env -u CLAUDE_PROD_HOST PATH="$D/bin:$PATH" HOME="$FAKE_HOME" RESOLVABLE="$RESOLVABLE" \
  bash "$D/claude-prod" > "$D/out.txt" 2>&1
RC=$?; o="$(cat "$D/out.txt")"
check_rc "$RC" 2 "refuses with no verb"
check_contains "$o" "usage: claude-prod" "still prints usage"

# === 5. claude-dev carries the identical contract ==========================
CASE="claude-dev, CLAUDE_DEV_HOST unset and 'twix' does not resolve"
run claude-dev -u CLAUDE_DEV_HOST
check_rc "$RC" 2 "refuses rather than trying"
check_contains "$o" "CLAUDE_DEV_HOST is not set" "names the variable"
check_contains "$o" "setup-stack-hosts.sh"       "names the script that sets it"
check_missing  "$o" "STUB-SSH-REACHED"           "never reaches ssh"

CASE="claude-dev, CLAUDE_DEV_HOST set"
run claude-dev CLAUDE_DEV_HOST=some-dev-host
check_rc "$RC" 0 "does not second-guess an explicit setting"
check_contains "$o" "claude@some-dev-host" "uses the host it was given"

# === 6. each argument survives the trip through shlex.split ================
# ssh joins its command arguments with spaces into SSH_ORIGINAL_COMMAND and the
# server-side wrapper re-splits that string shell-style, so a shim that passes
# "$@" loses one level of quoting. `--conf '<json>'` arrived with its double
# quotes stripped (bdh-org/dev-common#396, bdh-org/home-infra#2214) -- worse
# than a refusal, because a conf with a space inside a string value changes
# MEANING silently; a too-loose test conf triggered a real DAG run.
#
# The contract: whatever argv the shim is handed, the tokens shlex.split hands
# the server are IDENTICAL to it. Nothing below re-implements the quoting --
# the shim quotes, the real shlex.split un-quotes, and the two are compared.
split_back() {  # command-string -> one token per line
  python3 -I -c 'import shlex, sys
for tok in shlex.split(sys.argv[1]):
    print(tok)' "$1"
}

check_round_trip() {  # label, then the argv that was sent
  local label="$1"; shift
  # Safe one-per-line, as no argument in these cases contains a newline.
  printf '%s\n' "$@" > "$D/want.txt"
  if ! split_back "$(cat "$REMOTE_CMD")" > "$D/got.txt" 2>"$D/err.txt"; then
    bad "$label -- shlex.split REFUSED the command the shim built:"
    printf '%s\n' "$(cat "$D/err.txt")" | sed 's/^/       | /'
    return
  fi
  if diff -u "$D/want.txt" "$D/got.txt" > "$D/diff.txt"; then
    ok "$label"
  else
    bad "$label -- the server would receive different arguments:"
    printf '%s\n' "$(cat "$D/diff.txt")" | sed 's/^/       | /'
    printf '       | on the wire: %s\n' "$(cat "$REMOTE_CMD")"
  fi
}

CASE="claude-prod, a --conf JSON reaches shlex.split unchanged"
# Spaces inside a value, double quotes, and an apostrophe -- the three things a
# naive join, a bare word-split and a single-quote wrapper each get wrong.
CONF='{"tensor_id": "a b", "note": "it'\''s \"quoted\""}'
run claude-prod CLAUDE_PROD_HOST=some-prod-host \
  -- airflow trigger tensorfold_decompose --conf "$CONF"
check_rc "$RC" 0 "reaches ssh"
check_round_trip "every argument arrives byte-identical" \
  airflow trigger tensorfold_decompose --conf "$CONF"

CASE="claude-prod, plain verbs are not re-quoted"
# The compatibility half: shlex.quote leaves [A-Za-z0-9_@%+=:,./-] alone, so
# every call that works today goes over the wire byte-for-byte as before. If
# this breaks, so does every verb the server-side allowlist matches.
run claude-prod CLAUDE_PROD_HOST=some-prod-host -- docker-logs hog --tail 200
check_rc "$RC" 0 "reaches ssh"
sent="$(cat "$REMOTE_CMD")"
if [ "$sent" = "docker-logs hog --tail 200" ]; then
  ok "sends 'docker-logs hog --tail 200' unchanged"
else
  bad "quoted a plain verb -- sent: $sent"
fi

CASE="claude-prod, a run_id with spaces (the other allowlisted verb that takes one)"
run claude-prod CLAUDE_PROD_HOST=some-prod-host \
  -- airflow task-states tensorfold_decompose 'manual__2026-12-15 10:00:00+00:00'
check_rc "$RC" 0 "reaches ssh"
check_round_trip "the run_id stays ONE argument" \
  airflow task-states tensorfold_decompose 'manual__2026-12-15 10:00:00+00:00'

CASE="claude-dev carries the identical quoting contract"
run claude-dev CLAUDE_DEV_HOST=some-dev-host \
  -- airflow trigger tensorfold_decompose --conf "$CONF"
check_rc "$RC" 0 "reaches ssh"
check_round_trip "every argument arrives byte-identical" \
  airflow trigger tensorfold_decompose --conf "$CONF"

# --- report ---------------------------------------------------------------
echo
echo "claude-host-shim: ${pass} passed, ${fail} failed"
[ "$fail" -eq 0 ] || exit 1
