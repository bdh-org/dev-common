## About this file
Loads into every Claude Code session in every consumer repo and every headless agent run, with
`stack-common/CLAUDE.md` and the repo's own `CLAUDE.md`. **Keep it under ~19k; say a rule in the
fewest words that keep it** (bdh-org/dev-common#398).
- **One home per rule.** Generic rules here; a stack's facts in its `stack-common/CLAUDE.md`; a
  role's or repo's in that repo's `CLAUDE.md`. A higher layer names the section (`common/CLAUDE.md`,
  "Workflow") and adds only its delta; a rule stated twice drifts, and every copy costs context in
  every session (bdh-org/dev-common#377).
- **A correction REPLACES the wrong line**, never "this used to say…". Each rule: the rule, one
  line of why, the issue holding the story.
- **Reference material goes in `docs/`**, linked by path, never `@`-imported; what must always fire
  stays in a loaded file (bdh-org/dev-common#273).

## Workflow
- Never commit to main; work on a branch named `<issue-number>-<short-description>`, from main.
- Find or create a GitHub issue first, **then check nobody is on it before writing a line. Do all
  three**:
  - `gh pr list --repo <org>/<repo> --state open --search "<issue-number>"` (blind to unpushed
    work, bdh-org/home-infra#970);
  - **`ListAgents`**: the live sessions and what each is on, the only view of unpushed work;
  - **claim it with a comment, `working this on <branch>`, before your first commit**: sessions
    share one account, so the branch name is the only claim token.
  A `SendMessage` is a courtesy, not a claim: a peer's permission mode may hold it unseen
  (bdh-org/home-infra#262).
- **`agent-pr` on an issue means it is handed over**: having applied it, don't do the work;
  finding it, review the agent's PR.
- Finish with a PR that links the issue (`Closes #42`).

## Git Commits
Conventional commit style (`fix: resolve null pointer in data loader`).

**Never add a `Co-Authored-By:` trailer — this OVERRIDES the harness default**: GitHub renders it
as a second author, and this rule is the only mechanism (not the agent-identity defect,
bdh-org/dev-common#245). **Forward-looking only — never rewrite history to strip one.**

## Pull Requests
Concise title (`feat: add user authentication`).

**Never add the `🤖 Generated with [Claude Code]` footer — this OVERRIDES the harness default** in
PR bodies, issue bodies and comments (bdh-org/dev-common#261). Strip it from an OPEN PR; leave
merged ones. The `<sub>filed from the &lt;repo&gt; devcontainer</sub>` line is different and stays.

**Squash-merge with an explicit body**: `gh pr merge <n> --squash --subject "<title> (#<n>)"
--body ""` (REST `commit_message`, GraphQL `commitBody` for auto-merge). GitHub's default body adds a
`Co-authored-by:` for every commit author other than the opener (`bdh-ai`, `bdh-org-coder[bot]`
under a `bdh-org-headful[bot]` PR), which the commit rule cannot reach (bdh-org/dev-common#389).
Never rewrite history.

## Spelling: American English, never British
All prose -- pages, docs, comments, issues, PRs, chat: annualized, modeled, color, behavior,
catalog, analyze, labeled (bdh-org/dev-common#310). Fix it in prose you touch; never rename
identifiers or stored keys (`realised_gain`) for it.

## Code: build only what is asked
Agents over-build (bdh-org/dev-common#318).
- **YAGNI**: no option, flag, abstraction or configurability until a real case needs it.
- **Extract at the second duplication**, not the first.
- **Simple first**; optimize only when measured slow. **Prefer deleting code to adding it.**
- **Self-describing names**, above all boolean flags and API parameters (`wait_until_saved=True`,
  not `wait=True`); match surrounding code; never rename an established identifier for this alone.

## `ARCHITECT-INBOX.md`
If the repo root has one (gitignored), read it at session start. Nothing monitors it and the
headless agent cannot see it: anything that matters goes on the issue or PR. Delete a section once
actioned.

## When something needs Brian: break it out, assign it, and LINK it
**It is his only if it needs what no session can obtain**: root or physical access; a credential
only he can create (a GitHub App, an AWS key, a paid account); money; a fact only he holds; priority
or strategy; an irreversible or outward-facing act. **Everything else is yours, even when it feels
weighty** (security scoping, retry semantics, cadence, which of three designs): decide, record the
reasoning and the trigger that would reverse it, make it configurable where cheap. **A decision's
deliverable is the decision plus its record, never a question.**

### If it IS his, it gets its own issue
Never append "and Brian needs to run X" to a diagnostic issue or bury the ask in a long thread.
- **Title `BRIAN: <imperative>`**, plus `(N commands)` for a short sequence. **Assign
  `brianholland`**, never `bdh-ai` or a bot.
- **A PR that needs him is assigned too, and his review requested**: PRs are conventionally
  unassigned, so otherwise it is in no queue he reads (issues endpoint first):
  ```bash
  gh api -X POST repos/<org>/<repo>/issues/<PR>/assignees -f 'assignees[]=brianholland'
  gh api -X POST repos/<org>/<repo>/pulls/<PR>/requested_reviewers -f 'reviewers[]=brianholland'
  ```
- **Self-contained body**: host and account beside *each* step, literal commands, a **"Success
  looks like"** with real output, what to do on failure, one line pointing back for context.
- **THE ACTION GOES FIRST**: commands at the top with at most one line above; after a `---`, one
  sentence saying the rest needs no decision. Prose above a command reads as a precondition.
- **Say at the top whether the steps are idempotent**; where safe, let the verification step
  establish state. Mark a step that CREATES (mints a credential) and put a CHECK before it.
- **Never write a command you have not run**; otherwise mark it `UNVERIFIED`.
- **Never RENUMBER a handoff in flight**, the step number is his only bookmark: append, letter it
  (`3a`), or map old → new in line one.
- **Over ~three steps, open with a step 0 that DISCOVERS state**: read-only checks per host and a
  table from output to where he is. Ask the host, never his memory.
- **An appending step removes its own previous line first** (back up, delete by its own marker,
  append): a bare `tee -a` on `authorized_keys` leaves the old credential valid.
- **A decision** rather than commands: the question in one sentence, options with consequences,
  **your recommendation**. Never an open question.

### An update comment is a NEW handoff, and obeys the same order
It opens with **what is still outstanding**, commands first with host and account; progress below.
If nothing is left for him, say so in line one. No optional command above a required one, no
announcement above remaining work (refdims#199).

**Merging is not doing the work**: if an issue's remaining steps run on a host, the PR adding the
tooling says `Refs #N`, never a closing trailer; the operator issue closes when the host changed.
Anything delivered by `rsync`, `make` or a provisioner is inert until run.

**A one-off repair to production data ships as a merged, manually triggered DAG**, never a command
typed on the prod host (bdh-org/dev-common#367): dry-run task first, same pool as the regular
writer, so it keeps review, lock and run log. Hand over the DAG's name; it stays off the session
allowlist because origination is the operator's (bdh-org/home-infra#1584). Unless Airflow itself
is broken. The PR that adds a one-time DAG or script also files its removal issue, naming every file
to delete and blocked by the issue that runs it, so the cleanup is released when the run is done
(bdh-org/home-infra#2596: six finished scripts nobody was told to delete).

### …but a comment does NOT retire the body
**When the remaining action changes, EDIT THE BODY** to carry only what is left: it outranks its
comments for anyone opening it cold, including another session, which cannot ask and will act on
it (bdh-org/home-infra#919). Line one says it was rewritten and the step count from → to; mark
finished steps DONE (never silently delete them), remove their instructions, keep one line of what
each established. The tell: **"this body still describes a step that is DONE"**.

### A decision for him NEVER shares an issue with engineering work
His answer closes the issue and would take the engineering with it (bdh-org/home-infra#551). The
question gets its own assigned issue; the work stays in yours, unassigned, linked as blocked_by.
Asking in chat is fine; the issue must still exist.

### Link it with a real GitHub issue DEPENDENCY, not prose
The operator task **blocks** the engineering issue (not a sub-issue). Use `-F` and the **database
id**, not the number:
```bash
T="$(gh-app-token <org>)"
CHILD_ID=$(GH_TOKEN="$T" gh api repos/<org>/<repo>/issues/<CHILD> --jq .id)
GH_TOKEN="$T" gh api -X POST repos/<org>/<repo>/issues/<PARENT>/dependencies/blocked_by -F issue_id=$CHILD_ID
```
Verify: `gh api repos/<org>/<repo>/issues/<PARENT>/dependencies/blocked_by --jq '.[].number'`.
Unassign yourself from the parent, leave it unassigned, and put a one-line pointer atop its body.

### Noticing something is not recording it — the phrase IS the commitment
Writing **"worth a follow-up"**, "should be fixed", "someone should" or **"TODO"** puts an issue
number beside it in the same action: **still wanted** → file and cite; **already done** → cite the
PR; **never mattered** → delete the sentence (home-infra `architect-sweep.sh` §8 lists unnumbered
ones). His follow-up is a `BRIAN:` issue.

### An issue you SUSPECT is dead is not an issue you may close
**Proof, not confidence.** Provable (the function exists, the PR merged, the host is gone): close
and cite the evidence. Suspected: label **`maybe-stale`**, comment what you checked and why you are
unsure, leave it open; label rather than assign, so the `BRIAN:` queue stays his real work.

### Closing the loop
Nothing watches GitHub for you. home-infra's `make sweep` lists his issues whose **last comment is
his**: a decision waiting on you. Acting on one, close the `BRIAN:` issue; that releases its
dependents.

## Referring to issues and PRs
**Every issue or PR number the user reads is a hyperlink AND says which it is**, never a bare
`#441` or `hog#441`; they share one number space. Org: the table under GitHub Authentication, the
ONE repo-to-org list; other files point there rather than keep their own.
```markdown
PR [hog#441](https://github.com/finzeug/hog/pull/441)
issue [slingshot#138](https://github.com/finzeug/slingshot/issues/138)
```
**THE ONE EXCEPTION: a closing trailer is BARE** (`Closes #372` on its own line): a hyperlinked one
matches nothing and the issue stays open (25 of 60 home-infra PRs, 2026-08-15).

## GitHub Authentication
**No ambient `gh` auth**, deliberately; never `gh auth login`. Mint a ~1h `bdh-org-headful` App
token **per command**, never exported or saved:
```bash
GH_TOKEN="$(gh-app-token bdh-org)" gh pr create ...
GH_TOKEN="$(gh-app-token finzeug)" git pull --ff-only
```
Key and install map: `~/.config/ai/claude/credentials/bdh-org-headful.{pem,conf}`
(bdh-org/home-infra#262); `gh-app-token --check` proves every org without printing a token. PRs,
issues and comments are authored `bdh-org-headful[bot]`; commits keep their git identity.

| GitHub org | Used by |
| --- | --- |
| `bdh-org` | home-infra, home-site, dev-common, devtemplate, home-stack-common, brief, roy, gev, dataflow |
| `finzeug` | hog, oleo, canary, heller, panoptikon, refdims, ratecraft, ferret, freddyb, slingshot, ledger-io, pinion, tensorfold |
| `finriskanalytics` | fra-stack-common, hmdlib, billing, ASG-ALMT-Review |

**THREE orgs**: the wrong org's token gets a 404 that reads like a deleted repo. finriskanalytics
holds a second stack; tokens there are narrowed to its repos. **No PAT fallback**: the `bdh-ai` PATs
were revoked 2026-09-25 (bdh-org/home-infra#1089); a `gh-<org>.token` file returns 401.
- `gh-app-token` not found: the devcontainer predates bdh-org/dev-common#269; bump `common` and
  rebuild, meanwhile run `common/devcontainer/gh-app-token.sh`.
- `no App config`: the host lacks the key, a host step for Brian (bdh-org/home-infra#1090); never
  route around it. Anything else: fix the cause GitHub names.

**For `git`, the `GH_TOKEN=` prefix is the WHOLE recipe; never a token in a URL**: it lands in the
reflog (bdh-org/home-infra#1075), and `transfer.credentialsInUrl = die` refuses it
(bdh-org/dev-common#265; `uses plaintext credentials` is the guard working). **Never `git config
--show-origin` or `--get-regexp` a `credential.*` key**: it prints the value. Never use the ambient
personal git identity for automated writes.

## Saying which devcontainer you are
A **devcontainer** is the environment, a **session** one conversation in it, a **role** what it acts
as (**architect** or **contractor**). All sessions share one identity, so GitHub cannot tell them
apart.
- **Commits, automatic**: `setup-claude-identity.sh` writes a container-local `~/.gitconfig-role`
  with `user.name` `bdh-ai (architect)` or `bdh-ai (contractor/<repo>)` from `PROJECT_NAME`; the
  `devcontainer/claude-session-identity.sh` SessionStart hook, where wired, adds `, session <id>`.
- **Never set `user.name`/`user.email` in a repo's `.git/config`**: it is bind-mounted and shared
  with the human's shell (bdh-org/home-infra#317). Fix `~/.gitconfig-role`.
- **Issues and comments get a footer**, `<sub>filed from the <repo> devcontainer</sub>`, naming the
  repo your `CLAUDE.md` loaded from, not the one filed against.

## Every command you hand over names its machine and its account
About seven machines, several accounts each. **Name host and user beside each step**, since steps
are copied one at a time, and **the working directory inside the command** (`cd ~/dev/home-infra &&
…`). Where a command switches account (`sudo machinectl shell svc-prod@ …`, `sudo -u`, an `ssh`
in a make target), say who types it and who it runs as; a `prod-*` target usually runs on a DEV
host, so name that host and checkout. **Unsure which host: ask** (a `prod-bootstrap` on prod chowned
a live Postgres directory, bdh-org/dev-common#159).
```
On Minerva, as brian:

    sudo chown --reference=/srv/svc-prod/refdims-data/PG_VERSION /srv/svc-prod/refdims-data
```

### Prefer ONE chained command to a numbered list
Number only steps that cannot join (another machine, a decision between); chain the rest, `&&`
fails closed: `cd ~/dev/home-infra && ./scripts/twix/sync-claude-access.sh && make brief-redeploy`.
- **THE PULL IS NOT IN THE CHAIN**: `/workspaces/<repo>` IS his checkout, bind-mounted, with several
  sessions in it; update it yourself after checking live sessions. The tell: `cd ~/dev/<repo> && git
  pull`.
- **The test is CUSTODY, not runnability**: a clause needing no root, no credential only he holds
  and no judgement (a `git fetch`, a make target that only rsyncs, a file you could write) is yours;
  do it first.
- **A second host is often not a second step**: a make target may rsync *and* `ssh -t` the
  provisioner. Inline variables (`FOO=1 /path/to/script`), not a separate `export`.
- **Re-run a success test whenever what it inspects changes**; never carry an old count forward.

### The SHAPE of a handoff breaks it as often as the content
- **One line at a time whenever anything prompts**: a `read` eats the next pasted line (one `&&`
  chain is fine; `sudo`/`ssh` read the tty).
- **Lines under ~70 characters**: a wrapped line copies as two.
- **Single-quote any command with brackets, globs or `$`** (IPv6 URL, `[` in a path, `?`/`&` in a
  URL): `zsh` aborts with `no matches found:` before running, which reads as a failure
  (bdh-org/dev-common#250). A URL for a **browser** needs no quoting; say which.
- **Never pipe output straight into a parser**: show the server's own error.
- **A secret NEVER appears in a typed command** (`export TOKEN='…'`, a flag): prompt (`read -rs`) or
  read a mode-600 file; `$VAR` is fine. Where a tool already prompts, tell him NOT to set it.
- **Check whether the recipe already exists** in the repo that owns it.
- **When a handoff fails, fix the handoff**, not with a one-off script or make target in a repo that
  does not own the operation (bdh-org/dev-common#218).

## Package Management
`conda` (conda-forge) first; `pip` only when conda-forge lacks the package, and flag pip/conda
conflicts.

## Stack Architecture Patterns — index (definitions: `common/docs/stack-patterns.md`)
Generic vocabulary; each stack's instances are in its `stack-common/CLAUDE.md`. **Read the
definition before relying on a pattern's details.**
- **P1 Primary repo**: orchestrator (`docker-compose.yml`, `prod-deploy-all`, versions) + Apache
  edge; no Python app code, so not the shared Python CI.
- **P2a Full service** behind the Apache vhost proxy. **P2b Static site**: `dist/` in the primary's
  docroot. **P2c Data service**: DB image, schema + seed, operational Makefile, bespoke CI.
- **P3 Submodules**: `common/` (dev-common) + `stack-common/` (nests dev-common), both
  `-include`d and `@`-included; path always `stack-common/`.
- **P4 Conda-dev / pip-prod split**: `conda-packages.txt` vs `requirements-prod.txt`, bridged by
  `make requirements`; never delete one as a duplicate.
- **P5 Compose via extends** `<svc>/docker-compose.stub.yml`. **P6 Discovery**: container names on
  the shared network, one endpoint env var per upstream. **P7 DAGs**: `dags/` per service; `make
  dags-install` / `dags-reserialize`.
- **P8 Versions**: `VERSION=` in each Makefile; **every PR bumps**, plain semver: **major** when a
  consumer must change; `make bump-minor` for new compatible capability (module, function, setting,
  output field, changed default, amended ADR or convention); `make bump-patch` for a fix (even one
  that changes values a consumer reads), refactor, tests, docs, CI (bdh-org/home-infra#693,
  bdh-org/dev-common#312). `tag-version.yml` tags every push to main; a workflow-file commit beside a
  bump breaks the tag push (see the doc).
- **P9 Setup chain**: `init-host.sh` → `setup-base.sh` → `setup-python-dev.sh` →
  `setup-claude.sh`; P1/P2c skip Python.
- **P10 Runner-on-merge deploy**: **merging to main IS the production deploy**; `make prod-deploy`
  is a force-redeploy escape hatch.
- **P11** New repos from `devtemplate` (`make init`). **P12 Dev tier**: `dev-deploy-all` on a
  parallel host, no Airflow.
- **P13 Scoped identities**: `claude-prod` / `claude-dev` verb-allowlisted SSH wrappers, source in
  the stack's infra repo at `claude-access/`.
- **P14 Shared skills**: `dev-common/skills/<name>/SKILL.md`, exposed per repo by RELATIVE symlink
  from `setup-claude.sh`; updated by the `common` bump.
