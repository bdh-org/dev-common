#!/usr/bin/env bash
# ci-env-lock.test.sh -- the "Set up conda env (cached on disk)" step of
# .github/workflows/self-hosted-ci.yml: the env is NAMED by its package key
# (bdh-org/dev-common#413), the build is exclusive and the marker dies first
# (bdh-org/dev-common#386), and the prune that keeps the accumulation bounded
# never reaches an env a run could be using.
#
# WHAT WENT WRONG
#
# One conda env per repo was shared by every run of that repo, and forge runs
# several runner units at once. Twice over:
#
#   #386 -- hog-ci was rebuilt by two runs TOGETHER, on different keys. main's
#   run (K-new) finished and wrote .envhash; a PR run still on the old
#   conda-packages.txt was cancelled by a force-push mid-install, leaving
#   fastapi 0.164's files beside starlette 0.52.1. Nothing touched .envhash, so
#   it still said K-new and every later run CACHE-HIT the wreckage: 21 modules
#   failed to collect on `cannot import name 'body_limit' from
#   'starlette.middleware'`, identically on re-run (finzeug/hog#1338, #1340).
#
#   #413 -- the residual window #386 left open, which its own comment named: a
#   rebuild starting while another run is TESTING against the env.
#   finzeug/hog#1912 added python-calamine; its CI rebuilt hog-ci at 12:55 UTC,
#   reinstalling postgresql-16.16, under finzeug/hog#1911, which had cache-hit
#   the old env at 12:53 and was mid-test. #1911 failed 20+ unrelated tests on
#   `psycopg.errors.UndefinedFile: could not access file "plpgsql"`.
#
# So there are three independent defects, and a test for any one alone passes
# while an incident still reproduces:
#
#   1. a run must not write the env another run is using -- the NAME carries the
#      key, so a differing package list names a different env;
#   2. the build must be exclusive, for two runs that want the same key's env
#      before it exists;
#   3. a marker written by a SUCCESSFUL build must not outlive the env it
#      describes. The two runs involved in that half never overlap, so no lock
#      can see it.
#
# Keying by the package list means a repo accumulates envs, so the step prunes;
# a prune that deleted an env in use would be defect 1 again, from the other
# end, which is why half the cases below are about what it must NOT delete.
#
# WHY THIS RUNS THE REAL STEP BODY
#
# Same reason template-initialised.test.sh and tag-version-collision.test.sh do:
# a re-implementation passes while the workflow ships something else. The body is
# extracted from the YAML and run for real against a throwaway CONDA_ROOT whose
# `conda` is a shell stub -- which also lets a run be killed in the middle of an
# install, the one thing the incident turns on and the one thing a real conda
# build cannot be asked to do on cue.
#
# Usage:  bash tests/ci-env-lock.test.sh      (or: make test)

set -uo pipefail   # deliberately NOT -e: every case runs, then we report

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WF="$HERE/../.github/workflows/self-hosted-ci.yml"
STEP_NAME="Set up conda env (cached on disk)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
CASE="(none)"
ok()    { echo "ok     - $CASE: $1"; pass=$((pass+1)); }
notok() { echo "NOT OK - $CASE: $1"; fail=$((fail+1)); }

# The named step's `run: |` body, dedented out of the workflow. Verbatim from
# template-initialised.test.sh; a renamed step makes this empty and the first
# case red rather than quietly dropping the step out of coverage.
extract() { # workflow-file step-name
  awk -v name="      - name: $2" '
    $0 == name          { instep = 1; next }
    instep && /^        run: \|$/ { inbody = 1; instep = 0; next }
    inbody {
      if ($0 == "") { print ""; next }
      if ($0 !~ /^          /) { exit }
      print substr($0, 11)
    }
  ' "$1"
}

# --- the step under test ---------------------------------------------------

SCRIPT="$TMP/step.sh"
CASE="the step is extractable"
extract "$WF" "$STEP_NAME" > "$SCRIPT"
if [ -s "$SCRIPT" ]; then
  ok "self-hosted-ci.yml carries a '$STEP_NAME' step with a body"
else
  notok "no '$STEP_NAME' step in self-hosted-ci.yml -- renamed or removed"
  echo "1..$((pass+fail))"; exit 1
fi

# `${{ ... }}` is GitHub templating, not shell -- substitute it the way Actions
# would, as tag-version-collision.test.sh does. Without this the body dies on
# "bad substitution" and every case below fails for a reason that has nothing to
# do with what is being tested, which looks like detection and is not.
sed -i 's/\${{ inputs\.full-env }}/\$FULL_ENV/g; s/\${{ inputs\.ci-env-file }}/\$CI_ENV_FILE/g' "$SCRIPT"

CASE="no untranslated templating is left in the body"
if leftover="$(grep -n '{{' "$SCRIPT")"; then
  notok "an expression this suite does not substitute reaches the shell: $leftover"
else
  ok "every \${{ }} in the step is one this suite knows how to stand in for"
fi

# --- the fake conda root ---------------------------------------------------

# A CONDA_ROOT whose conda.sh defines `conda` as a stub. It logs every call as
# "<caller tag> <subcommand> <env>" (so interleaving AND which env was written
# are both visible), creates/removes that env's directory the way the real one
# does, and on its FIRST call records whether a marker was still present and
# then sleeps $BUILD_SLEEP -- which is how a run is caught mid-install.
#
# The env comes from the call's own `-n`, not from a variable: the prune removes
# OTHER envs by name, and a stub that always resolved to this run's env would
# report every prune as a delete of the wrong thing.
fresh_root() { # -> path
  local root; root="$(mktemp -d "$TMP/condaroot-XXXXXX")"
  mkdir -p "$root/etc/profile.d" "$root/envs"
  cat > "$root/etc/profile.d/conda.sh" <<'SH'
_conda_calls=0
conda() {
  local a prev="" envname=""
  for a in "$@"; do
    if [ "$prev" = "-n" ]; then envname="$a"; fi
    prev="$a"
  done
  [ -n "$envname" ] || envname="${CI_ENV_KEYED:-$CI_ENV}"
  local envdir="$CONDA_ROOT/envs/$envname"
  _conda_calls=$((_conda_calls + 1))
  printf '%s %s %s\n' "${BUILD_TAG:-run}" "$1" "$envname" >> "$BUILD_LOG"
  if [ "$_conda_calls" = 1 ]; then
    if [ -e "$envdir/.envhash" ]; then
      echo present > "$MARKER_AT_BUILD_START"
    else
      echo absent > "$MARKER_AT_BUILD_START"
    fi
    sleep "${BUILD_SLEEP:-0}"
  fi
  case "$1" in
    create) mkdir -p "$envdir" ;;
    env)
      case "${2:-}" in
        update) mkdir -p "$envdir" ;;
        remove) rm -rf "$envdir" ;;
      esac
      ;;
  esac
  return 0
}
SH
  printf '%s\n' "$root"
}

# A repo whose conda-packages.txt decides the cache key.
make_repo() { # packages-content -> path
  local d; d="$(mktemp -d "$TMP/repo-XXXXXX")"
  printf '%s\n' "$1" > "$d/conda-packages.txt"
  printf '%s\n' "$d"
}

# Actions runs a `run:` block as `bash -e`, so the suite must too: the step
# relies on it to abort before the marker is written when a build fails.
run_step() { # repodir -> step output, step exit status
  ( cd "$1" && FULL_ENV=true CI_ENV_FILE=unused bash -e "$SCRIPT" 2>&1 )
}

# The env name the step RESOLVED, read back the way every later step gets it:
# out of $GITHUB_ENV. Nothing else in the suite may hardcode the name -- that is
# the whole of what #413 changed, so a case that computed it itself would pass
# against a step that still shares one env per repo.
keyed_name() { sed -n 's/^CI_ENV_KEYED=//p' "${1:-$GITHUB_ENV}" | tail -1; }
envdir_of()  { printf '%s\n' "$CONDA_ROOT/envs/$(keyed_name "${1:-$GITHUB_ENV}")"; }

# Backgrounded in its OWN SESSION, so the whole build -- the stub's `sleep`
# included, which inherits the lock fd exactly as conda would -- can be killed
# the way a cancelled job is. `exec setsid` keeps the pid: without job control a
# backgrounded subshell is not a process group leader, so setsid() does not have
# to fork, and $! is therefore the pgid to signal (verified before relying on it).
#
# The pid comes back in a GLOBAL rather than on stdout. Started inside a command
# substitution the job is a child of that subshell, not of this one, so `wait`
# refuses it and returns at once -- which read the call log while the first build
# was still sleeping and made the interleaving case pass against the unfixed
# workflow. The test that cannot fail is the whole thing this suite is for.
STEP_PID=""
start_step() { # repodir -- sets STEP_PID
  ( cd "$1" && exec setsid bash -e "$SCRIPT" >>"$OUTLOG" 2>&1 ) &
  STEP_PID=$!
}
kill_session() { # pid
  kill -9 -- "-$1" 2>/dev/null || kill -9 "$1" 2>/dev/null
  wait "$1" 2>/dev/null
  return 0
}

wait_for_tag() { # tag [tries of 0.1s]
  local i=0
  while [ "$i" -lt "${2:-100}" ]; do
    grep -q "^$1 " "$BUILD_LOG" 2>/dev/null && return 0
    sleep 0.1; i=$((i+1))
  done
  return 1
}

calls()  { wc -l < "$BUILD_LOG" | tr -d ' '; }
# Consecutive duplicates collapsed: "A B" means every A call preceded every B
# call, "A B A" means the two builds interleaved.
tag_order() { awk '{print $1}' "$BUILD_LOG" | uniq | tr '\n' ' ' | sed 's/ *$//'; }
# Every env name the logged calls touched, deduplicated.
envs_touched() { awk '{print $3}' "$BUILD_LOG" | sort -u | tr '\n' ' ' | sed 's/ *$//'; }
# What is on disk under envs/, as a sorted space-separated list.
envs_present() { (cd "$CONDA_ROOT/envs" && ls -1 2>/dev/null) | sort | tr '\n' ' ' | sed 's/ *$//'; }

# An env this repo (or another) left on disk earlier, last used $2 seconds ago.
# With a third argument it gets NO .lastused, the way an env built before #413
# landed has none: its age then has to come from the directory's own mtime, so
# this is what covers the step's fallback.
plant_env() { # name age-seconds [no-lastused]
  local d="$CONDA_ROOT/envs/$1" when
  when="@$(( $(date +%s) - $2 ))"
  mkdir -p "$d/bin"
  echo planted > "$d/.envhash"
  if [ -z "${3:-}" ]; then touch -d "$when" "$d/.lastused"; fi
  touch -d "$when" "$d"     # last: writing inside it would bump this back to now
}

export CI_ENV=test-ci
export FULL_ENV=true CI_ENV_FILE=unused
export ENV_LOCK_WAIT_SECONDS=30
export GITHUB_ENV="$TMP/github-env"

# --- the name carries the key (dev-common#413) ------------------------------

CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
export BUILD_LOG="$TMP/build.log"; : > "$BUILD_LOG"
export MARKER_AT_BUILD_START="$TMP/marker-state"; : > "$MARKER_AT_BUILD_START"
export BUILD_SLEEP=0
repo="$(make_repo "pandas numpy")"

CASE="a fresh env"
: > "$GITHUB_ENV"
out="$(run_step "$repo")"; rc=$?
name_a="$(keyed_name)"
if [ "$rc" -eq 0 ] && [ "$(calls)" -gt 0 ]; then
  ok "is built ($(calls) conda calls)"
else
  notok "was not built: rc=$rc, $(calls) conda calls -- $out"
fi
if [[ "$name_a" =~ ^test-ci-[0-9a-f]{12}$ ]]; then
  ok "is named for its package key, not for the repo alone ($name_a)"
else
  notok "THE BUG: the env is not keyed by its package list -- CI_ENV_KEYED='$name_a'"
fi
if [ -s "$CONDA_ROOT/envs/$name_a/.envhash" ]; then
  ok "and the marker is written under that name once it is complete"
else
  notok "no .envhash after a successful build, so nothing will ever cache-hit"
fi

CASE="an unchanged key"
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
out="$(run_step "$repo")"; rc=$?
if [ "$rc" -eq 0 ] && [ "$(calls)" -eq 0 ]; then
  ok "is a cache hit -- no conda call at all"
else
  notok "rebuilt on an unchanged key ($(calls) conda calls, rc=$rc): $out"
fi
if [ "$(keyed_name)" = "$name_a" ]; then
  ok "and resolves to the same env name as before ($name_a)"
else
  notok "the same package list named two different envs: $name_a then $(keyed_name)"
fi

CASE="a changed package list"
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
printf 'pandas numpy python-calamine\n' > "$repo/conda-packages.txt"
out="$(run_step "$repo")"; rc=$?
name_b="$(keyed_name)"
if [ "$rc" -ne 0 ]; then
  notok "the run failed: $out"
elif [ "$name_b" = "$name_a" ]; then
  notok "THE BUG (#413): a different package list resolved to the SAME env ($name_a) -- a rebuild in place under whatever run is testing against it"
else
  ok "builds a NEW env ($name_b), leaving the one in use alone"
fi
if [ "$(envs_touched)" = "$name_b" ]; then
  ok "and every conda call of that build names the new env only"
else
  notok "the build touched more than its own env: $(envs_touched)"
fi
# The point of the whole change: hog#1911's env had to still be there, complete,
# while hog#1912's run built its own.
if [ -s "$CONDA_ROOT/envs/$name_a/.envhash" ] && [ -d "$CONDA_ROOT/envs/$name_a" ]; then
  ok "and the previous env is still on disk with its marker intact"
else
  notok "THE BUG (#413): building for a new list destroyed the env the old list named"
fi

CASE="going back to the earlier list"
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
printf 'pandas numpy\n' > "$repo/conda-packages.txt"
out="$(run_step "$repo")"; rc=$?
if [ "$rc" -eq 0 ] && [ "$(keyed_name)" = "$name_a" ] && [ "$(calls)" -eq 0 ]; then
  ok "cache-hits the env that list already has -- two open PRs stop flipping one env back and forth"
else
  notok "rc=$rc, name=$(keyed_name) (wanted $name_a), $(calls) conda calls: $out"
fi

# --- defect 3: the marker must not outlive the env it describes -------------

CASE="an env whose marker does not match its key"
: > "$BUILD_LOG"; : > "$MARKER_AT_BUILD_START"; : > "$GITHUB_ENV"
# Only a cancelled build gets here now (the case below), since the name moves
# with the key -- so the state is planted rather than reached.
echo "a-key-from-somewhere-else" > "$CONDA_ROOT/envs/$name_a/.envhash"
out="$(run_step "$repo")"; rc=$?
state="$(cat "$MARKER_AT_BUILD_START" 2>/dev/null)"
if [ "$state" = absent ]; then
  ok "clears .envhash BEFORE the first install, so a build in flight cannot be cache-hit"
else
  notok "THE BUG: the marker was still '$state' while the env was being rebuilt"
fi
if [ "$rc" -eq 0 ] && [ -s "$CONDA_ROOT/envs/$name_a/.envhash" ]; then
  ok "and writes it again when the build returns"
else
  notok "no marker after the rebuild: rc=$rc -- $out"
fi

CASE="a rebuild killed mid-install (the cancelled run)"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$MARKER_AT_BUILD_START"; : > "$GITHUB_ENV"
OUTLOG="$TMP/killed.out"; : > "$OUTLOG"
repo="$(make_repo "K-old")"
export BUILD_SLEEP=0 BUILD_TAG=first
run_step "$repo" >/dev/null
name_old="$(keyed_name)"
# Now the other run: a DIFFERENT package list, cancelled partway through its
# install, exactly as a force-push cancels one.
printf 'K-new\n' > "$repo/conda-packages.txt"
: > "$BUILD_LOG"
export GITHUB_ENV="$TMP/github-env-killed"; : > "$GITHUB_ENV"
export BUILD_SLEEP=30 BUILD_TAG=killed
start_step "$repo"; pid="$STEP_PID"
if wait_for_tag killed; then
  kill_session "$pid"
  name_new="$(keyed_name)"
  if [ -e "$CONDA_ROOT/envs/$name_new/.envhash" ]; then
    notok "THE BUG: .envhash survived a cancelled rebuild, reading $(cat "$CONDA_ROOT/envs/$name_new/.envhash")"
  else
    ok "leaves no marker on the env it was building"
  fi
  # #413's half: the run it was racing is still testing against K-old's env, and
  # that env must be exactly as its own run left it.
  export GITHUB_ENV="$TMP/github-env"; : > "$GITHUB_ENV"
  export BUILD_SLEEP=0 BUILD_TAG=next
  printf 'K-old\n' > "$repo/conda-packages.txt"
  : > "$BUILD_LOG"
  export ENV_LOCK_WAIT_SECONDS=15
  out="$(run_step "$repo")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$(keyed_name)" = "$name_old" ] && [ "$(calls)" -eq 0 ]; then
    ok "and the env the OTHER list named is untouched -- still a cache hit"
  else
    notok "THE BUG (#413): the cancelled rebuild reached the env in use (rc=$rc, name=$(keyed_name), $(calls) conda calls): $out"
  fi
  # And the dead build's own env must not be trusted by the next run carrying
  # that key -- #386's half, now scoped to one key.
  printf 'K-new\n' > "$repo/conda-packages.txt"
  : > "$BUILD_LOG"
  out="$(run_step "$repo")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$(calls)" -gt 0 ]; then
    ok "while the next run on the CANCELLED key rebuilds rather than cache-hitting the wreckage"
  else
    notok "THE BUG: a run cache-hit an env a cancelled build had half-written (rc=$rc, $(calls) calls): $out"
  fi
else
  notok "the killed run never reached an install -- the stub or the extraction is wrong"
  kill_session "$pid"
fi

# --- defect 2: two builds of one key must not interleave --------------------

CASE="two runs that both need the same key's env"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$MARKER_AT_BUILD_START"
OUTLOG="$TMP/concurrent.out"; : > "$OUTLOG"
repo="$(make_repo "same-list")"
# A sleeps through its first install; B starts inside that sleep and would run to
# completion within it if nothing held it back. So an interleave here is
# deterministic rather than a race the suite hopes to catch.
export GITHUB_ENV="$TMP/ge-A"; : > "$GITHUB_ENV"
export BUILD_TAG=A BUILD_SLEEP=3
start_step "$repo"; pid_a="$STEP_PID"
if wait_for_tag A; then
  export GITHUB_ENV="$TMP/ge-B"; : > "$GITHUB_ENV"
  export BUILD_TAG=B BUILD_SLEEP=0 ENV_LOCK_WAIT_SECONDS=30
  run_step "$repo" >>"$OUTLOG" 2>&1
  rc=$?
  # A's REMAINING calls must land before the order is judged: read the log while
  # A is still sleeping and an interleave looks like clean serialization.
  wait "$pid_a" 2>/dev/null
  if [ "$(tag_order)" = "A" ]; then
    # B ran no conda call at all, which it can only do by having WAITED for A and
    # then found A's finished marker. Without the lock it would have seen no
    # marker (A clears it first) and rebuilt into the same env alongside A.
    ok "are serialized -- the second waits and then cache-hits what the first built"
  else
    notok "THE BUG: the two builds interleaved into one env (call order: $(tag_order))"
  fi
  if [ "$rc" -eq 0 ] && [ "$(keyed_name "$TMP/ge-A")" = "$(keyed_name "$TMP/ge-B")" ]; then
    ok "and both resolve to the one env, since the list is the one thing they share"
  else
    notok "rc=$rc, A=$(keyed_name "$TMP/ge-A") B=$(keyed_name "$TMP/ge-B"): $(cat "$OUTLOG")"
  fi
else
  notok "the first run never reached an install -- the stub or the extraction is wrong"
  kill_session "$pid_a"
fi

CASE="two runs of one repo on DIFFERENT lists"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$MARKER_AT_BUILD_START"
OUTLOG="$TMP/perkey.out"; : > "$OUTLOG"
repo_a="$(make_repo "list-A")"
repo_b="$(make_repo "list-B")"
export GITHUB_ENV="$TMP/ge-A"; : > "$GITHUB_ENV"
export BUILD_TAG=A BUILD_SLEEP=5
start_step "$repo_a"; pid_a="$STEP_PID"
if wait_for_tag A; then
  # A wait far shorter than the holder's remaining build: this can only pass if
  # the lock is per KEY. Before #413 both runs wanted one env and B would sit
  # here for A's whole solve before rebuilding it underneath A.
  export GITHUB_ENV="$TMP/ge-B"; : > "$GITHUB_ENV"
  export BUILD_TAG=B BUILD_SLEEP=0 ENV_LOCK_WAIT_SECONDS=1
  run_step "$repo_b" >>"$OUTLOG" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "do not wait on each other -- the lock is per key, so a list change costs no queueing"
  else
    notok "a run with its own list waited on another list's build: $(cat "$OUTLOG")"
  fi
  if [ "$(keyed_name "$TMP/ge-A")" != "$(keyed_name "$TMP/ge-B")" ]; then
    ok "and they build two different envs"
  else
    notok "two different lists resolved to one env: $(keyed_name "$TMP/ge-B")"
  fi
  kill_session "$pid_a"
else
  notok "the first run never reached an install -- the stub or the extraction is wrong"
  kill_session "$pid_a"
fi

CASE="another repo's env"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$MARKER_AT_BUILD_START"
OUTLOG="$TMP/perenv.out"; : > "$OUTLOG"
repo="$(make_repo "whatever")"
export GITHUB_ENV="$TMP/ge-A"; : > "$GITHUB_ENV"
export CI_ENV=env-one BUILD_TAG=one BUILD_SLEEP=5
start_step "$repo"; pid="$STEP_PID"
if wait_for_tag one; then
  export GITHUB_ENV="$TMP/ge-B"; : > "$GITHUB_ENV"
  export CI_ENV=env-two BUILD_TAG=two BUILD_SLEEP=0 ENV_LOCK_WAIT_SECONDS=1
  run_step "$repo" >>"$OUTLOG" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "is not queued behind this one -- no lock is shared across repos"
  else
    notok "a second repo waited on the first repo's lock: $(cat "$OUTLOG")"
  fi
  kill_session "$pid"
else
  notok "the holder never reached an install -- the stub or the extraction is wrong"
  kill_session "$pid"
fi
export CI_ENV=test-ci

CASE="giving up on the lock"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$MARKER_AT_BUILD_START"
OUTLOG="$TMP/timeout.out"; : > "$OUTLOG"
repo="$(make_repo "whatever")"
export GITHUB_ENV="$TMP/ge-A"; : > "$GITHUB_ENV"
export BUILD_TAG=holder BUILD_SLEEP=20
start_step "$repo"; pid="$STEP_PID"
if wait_for_tag holder; then
  export GITHUB_ENV="$TMP/ge-B"; : > "$GITHUB_ENV"
  export BUILD_TAG=waiter BUILD_SLEEP=0 ENV_LOCK_WAIT_SECONDS=1
  out="$(run_step "$repo")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    ok "fails the job rather than mutating an env another run is building"
  else
    notok "THE BUG: a run that could not take the lock built anyway: $out"
  fi
  case "$out" in
    *"::error::"*"conda env lock"*) ok "and says which env it waited for, as an annotation" ;;
    *) notok "the message does not name the lock: $out" ;;
  esac
  if ! grep -q '^waiter ' "$BUILD_LOG"; then
    ok "and touched nothing on its way out"
  else
    notok "the waiter ran conda calls despite not holding the lock"
  fi
  kill_session "$pid"
else
  notok "the holder never reached an install -- the stub or the extraction is wrong"
  kill_session "$pid"
fi

# --- the prune (dev-common#413) ---------------------------------------------
#
# Keying the name means a repo accumulates one env per list it has tested, so the
# step deletes its own old ones. Every case here is about what it must NOT reach:
# a prune that took an env in use would be the incident again, from the far end.

export GITHUB_ENV="$TMP/github-env"
export BUILD_TAG=prune BUILD_SLEEP=0 ENV_LOCK_WAIT_SECONDS=30

CASE="old envs of this repo"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
repo="$(make_repo "pruning")"
# Distinct ages throughout: `sort -rn` ties are not broken deterministically, so
# two envs of the same age would make the rank assertions below a coin toss.
plant_env "test-ci-aaaaaaaaaaaa" 86400      # yesterday
plant_env "test-ci" 100000 no-lastused      # the un-keyed env the old scheme left
plant_env "test-ci-bbbbbbbbbbbb" 172800     # the day before
plant_env "test-ci-cccccccccccc" 259200     # older still
plant_env "test-ci-kept-by-hand" 259200     # 12 characters, but not 12 HEX ones
plant_env "other-ci-dddddddddddd" 259200    # another repo's
# keep 2 by last use, with nothing protected by the grace window.
out="$(CI_ENV_KEEP=2 CI_ENV_GRACE_SECONDS=0 run_step "$repo")"; rc=$?
mine="$(keyed_name)"
present="$(envs_present)"
if [ "$rc" -ne 0 ]; then
  notok "the run failed: $out"
elif [ -d "$CONDA_ROOT/envs/$mine" ]; then
  ok "never include this run's own env ($mine survived)"
else
  notok "THE BUG: the prune deleted the env this very run had just built"
fi
if [ -d "$CONDA_ROOT/envs/test-ci-aaaaaaaaaaaa" ]; then
  ok "stop at the newest kept by the count (yesterday's is rank 2 of 2)"
else
  notok "the prune went past CI_ENV_KEEP: $present"
fi
if [ ! -d "$CONDA_ROOT/envs/test-ci-bbbbbbbbbbbb" ] && [ ! -d "$CONDA_ROOT/envs/test-ci-cccccccccccc" ]; then
  ok "and go, beyond that count"
else
  notok "nothing was pruned -- disk grows one env per package list for ever: $present"
fi
if [ ! -d "$CONDA_ROOT/envs/test-ci" ]; then
  ok "as does the un-keyed env the old scheme left behind"
else
  notok "the legacy per-repo env is never reclaimed: $present"
fi
if [ -d "$CONDA_ROOT/envs/other-ci-dddddddddddd" ] && [ -d "$CONDA_ROOT/envs/test-ci-kept-by-hand" ]; then
  ok "and nothing outside <base> or <base>-<12 HEX> is ever a candidate"
else
  notok "THE BUG: the prune reached an env that is not this repo's keyed one: $present"
fi

CASE="an env used in the last few hours"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
repo="$(make_repo "grace")"
plant_env "test-ci-eeeeeeeeeeee" 60         # a minute ago: a run may be testing on it
plant_env "test-ci-ffffffffffff" 86400
# keep 1 and a 12h grace, the shipped default: the count alone would evict both.
out="$(CI_ENV_KEEP=1 run_step "$repo")"; rc=$?
if [ "$rc" -eq 0 ] && [ -d "$CONDA_ROOT/envs/test-ci-eeeeeeeeeeee" ]; then
  ok "is kept whatever the count says -- a run that cache-hit it may still be mid-test"
else
  notok "THE BUG: an env used a minute ago was pruned (rc=$rc): $(envs_present)"
fi
# The other half of the same rule: yesterday's env is past the grace window, so
# the count reaches it. Without this the case would pass against a step that
# simply never prunes.
if [ ! -d "$CONDA_ROOT/envs/test-ci-ffffffffffff" ]; then
  ok "while yesterday's, past that window, is the one the count takes"
else
  notok "nothing was pruned at all, so the case above proves nothing: $(envs_present)"
fi

CASE="an env whose build lock is held"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
repo="$(make_repo "locked")"
victim="test-ci-999999999999"
plant_env "$victim" 259200
lockdir="$CONDA_ROOT/.ci-env-locks"; mkdir -p "$lockdir"
( flock 7; sleep 20 ) 7>"$lockdir/$victim.lock" &
holder=$!
held=1
for _ in $(seq 1 50); do
  if ! flock -n "$lockdir/$victim.lock" -c true 2>/dev/null; then held=0; break; fi
  sleep 0.1
done
if [ "$held" -eq 0 ]; then
  out="$(CI_ENV_KEEP=1 CI_ENV_GRACE_SECONDS=0 run_step "$repo")"; rc=$?
  if [ "$rc" -eq 0 ] && [ -d "$CONDA_ROOT/envs/$victim" ]; then
    ok "is left alone -- another run is building it right now"
  else
    notok "THE BUG: the prune deleted an env under the run building it (rc=$rc): $(envs_present)"
  fi
  case "$out" in
    *"build lock"*) ok "and the log says why it was kept" ;;
    *) notok "the run says nothing about skipping it: $out" ;;
  esac
else
  notok "the suite could not take the lock it needed -- flock is missing or behaves differently"
fi
kill_session "$holder"

CASE="an env nothing has used for a week"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
repo="$(make_repo "ttl")"
plant_env "test-ci-777777777777" 1209600    # a fortnight
# A count high enough that it alone would keep everything: the ttl is what
# reclaims a repo that went quiet holding fewer envs than the count.
out="$(CI_ENV_KEEP=99 CI_ENV_GRACE_SECONDS=0 CI_ENV_TTL_SECONDS=604800 run_step "$repo")"; rc=$?
if [ "$rc" -eq 0 ] && [ ! -d "$CONDA_ROOT/envs/test-ci-777777777777" ]; then
  ok "goes even when the count would have kept it"
else
  notok "a repo that has gone quiet keeps its envs for ever (rc=$rc): $(envs_present)"
fi

CASE="the prune itself"
CONDA_ROOT="$(fresh_root)"; export CONDA_ROOT
: > "$BUILD_LOG"; : > "$GITHUB_ENV"
repo="$(make_repo "unwritable")"
plant_env "test-ci-888888888888" 259200
chmod 500 "$CONDA_ROOT/envs/test-ci-888888888888"
out="$(CI_ENV_KEEP=1 CI_ENV_GRACE_SECONDS=0 run_step "$repo")"; rc=$?
chmod 700 "$CONDA_ROOT/envs/test-ci-888888888888" 2>/dev/null
if [ "$rc" -eq 0 ]; then
  ok "never fails the job -- a prune that cannot run is a disk problem, not a red test run"
else
  notok "a failed delete reddened a run whose env was fine: $out"
fi

echo
echo "1..$((pass+fail))   # $pass passed, $fail failed"
[ "$fail" -eq 0 ]
