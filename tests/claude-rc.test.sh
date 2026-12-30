#!/usr/bin/env bash
# claude-rc.test.sh — devcontainer/claude-rc.sh starts its restart loop, takes its
# defaults from the repo it is vendored in, and never replaces a tmux session it did
# not create (home-infra#1375, dev-common#431).
#
#   RUNS: anywhere with bash. No network, no real docker, tmux or claude, ~1s.
#         In CI on every PR and via `make test`.
#
# WHY THE "NOT OURS" CASE MATTERS
#   The script replaced a `claude remote-control` started by hand in a tmux session of
#   the same name, `claude-rc`. Killing that session ends every Remote Control session
#   running under it, including the one doing the work. So `start` must refuse it and
#   point at `restart`, and `status` must say that nothing restarts it.
#
# HOW
#   Local mode (--local) runs each step in `bash -lc`, a login shell that resets PATH from
#   /etc/profile. The stubs therefore go on PATH through $HOME/.bash_profile, with HOME a
#   scratch directory. The tmux stub keeps one file per session holding its start command.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

pass=0; fail=0
ok()  { echo "  ok   $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL $1"; [ $# -gt 1 ] && printf '       %s\n' "$2"; fail=$((fail + 1)); }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home" STATE="$T/tmux"
mkdir -p "$HOME" "$STATE" "$T/bin" "$T/work/common/devcontainer"
# Vendored in a repo called `work`, as a consumer has it.
RC="$T/work/common/devcontainer/claude-rc.sh"
cp "$ROOT/devcontainer/claude-rc.sh" "$RC"
printf 'PATH="%s:$PATH"\n' "$T/bin" > "$HOME/.bash_profile"

cat > "$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
op="$1"; shift; s=""; cmd=""
while [ $# -gt 0 ]; do
  case "$1" in -t|-s) s="$2"; shift 2 ;; -c|-F|-S) shift 2 ;; -d|-p) shift ;; *) cmd="$1"; shift ;; esac
done
case "$op" in
  has-session)  [ -f "$STATE/$s" ] ;;
  new-session)  printf '%s\n' "$cmd" > "$STATE/$s" ;;
  list-panes)   cat "$STATE/$s" ;;
  kill-session) rm -f "$STATE/$s" ;;
  capture-pane) echo "(pane)" ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/claude"
chmod +x "$T/bin/tmux" "$T/bin/claude"

touch "$T/dockerenv"
run() { (cd "$T" &&CLAUDE_RC_DOCKERENV="$T/dockerenv" START_WAIT=0 bash "$RC" --local "$@" 2>&1); }

echo "claude-rc.sh"

out="$(run help)"
[[ "$out" == *"Commands:"* && "$out" != *"set -euo"* ]] && ok "help prints the header, not the code" \
  || bad "help prints the header, not the code" "$out"

# A session started by hand: same name, no loop behind it.
printf '\n' > "$STATE/claude-rc"
out="$(run start)"; rc=$?
[[ $rc -ne 0 && "$out" == *"not the restart loop"* && -f "$STATE/claude-rc" ]] \
  && ok "start refuses a hand-started session and leaves it running" \
  || bad "start refuses a hand-started session and leaves it running" "rc=$rc: $out"
out="$(run status)"
[[ "$out" == *"NOT the restart loop"* ]] && ok "status says a hand-started session has no loop" \
  || bad "status says a hand-started session has no loop" "$out"

out="$(run restart)"; rc=$?
[[ $rc -eq 0 && "$(cat "$STATE/claude-rc")" == *claude-rc/loop.sh* ]] \
  && ok "restart replaces it with the loop" || bad "restart replaces it with the loop" "rc=$rc: $out"
[[ "$out" == *"--local attach"* ]] && ok "hints re-run in the same mode" \
  || bad "hints re-run in the same mode" "$out"

loop="$HOME/.claude-rc/loop.sh"
if bash -n "$loop" 2>/dev/null; then ok "generated loop.sh parses"; else bad "generated loop.sh parses"; fi
grep -qF "claude remote-control --name work --permission-mode bypassPermissions" "$loop" \
  && ok "loop runs claude with the defaults, named for the repo" \
  || bad "loop runs claude with the defaults, named for the repo" "$(cat "$loop")"
grep -qxF "cd $T/work || exit 1" "$loop" && ok "local mode defaults WORKDIR to the repo root" \
  || bad "local mode defaults WORKDIR to the repo root" "$(head -3 "$loop")"

out="$(run start)"; rc=$?
[[ $rc -eq 0 && "$out" == *"already running"* ]] && ok "start is idempotent on its own loop" \
  || bad "start is idempotent on its own loop" "rc=$rc: $out"
out="$(run status)"
[[ "$out" == *"(restart loop)"* ]] && ok "status recognises its own loop" || bad "status recognises its own loop" "$out"

out="$(SPAWN=worktree CAPACITY=4 run restart)"
grep -qF -- "--spawn worktree --capacity 4" "$loop" && ok "SPAWN and CAPACITY reach the loop" \
  || bad "SPAWN and CAPACITY reach the loop" "$(grep remote-control "$loop")"

out="$(run stop)"
[[ "$out" == "stopped." && ! -f "$STATE/claude-rc" ]] && ok "stop kills the session" || bad "stop kills the session" "$out"
out="$(run status)"; rc=$?
[[ $rc -ne 0 && "$out" == "not running." ]] && ok "status exits non-zero when stopped" \
  || bad "status exits non-zero when stopped" "rc=$rc: $out"

out="$(WORKDIR=relative run start)"; rc=$?
[[ $rc -ne 0 && "$out" == *"must be an absolute path"* ]] && ok "a relative WORKDIR is refused" \
  || bad "a relative WORKDIR is refused" "rc=$rc: $out"

# Brian: no skipped permissions on the host. --local on the host would run claude there.
out="$(cd "$T/work" && CLAUDE_RC_DOCKERENV="$T/absent" START_WAIT=0 bash "$RC" --local start 2>&1)"; rc=$?
[[ $rc -ne 0 && "$out" == *"not a container"* && ! -f "$STATE/claude-rc" ]] \
  && ok "local mode refuses to run outside a container" \
  || bad "local mode refuses to run outside a container" "rc=$rc: $out"

# Host mode goes through docker, into the container named for the repo.
cat > "$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$DOCKER_LOG"
case "$1 $*" in
  inspect*) echo true ;;
  *has-session*) exit 1 ;;
esac
EOF
chmod +x "$T/bin/docker"
export DOCKER_LOG="$T/docker.log"
(cd "$T" && PATH="$T/bin:$PATH" CLAUDE_RC_DOCKERENV="$T/absent" START_WAIT=0 bash "$RC" start >/dev/null 2>&1)
grep -qF -- "-w /workspaces/work dc-work" "$DOCKER_LOG" && ok "host mode targets the repo's own container" \
  || bad "host mode targets the repo's own container" "$(head -3 "$DOCKER_LOG")"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
