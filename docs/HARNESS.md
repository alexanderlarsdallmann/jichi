# jichi-harness: driving jichi or any agent on its own

This page is for a learner setting up a drive, and for an operator reading what the harness
protects before choosing a mode.

## The limit to read first

In **Mode A** (the normal user account) the harness and the agent run as the same user. The harness
therefore keeps the git token from the model's commands — not from a determined attacker with that
account. The 2026-10-03 plan says it plainly: "The only boundary that holds is a process the model
cannot drive." For untrusted input, the modes that do hold are **a separate user (Mode B)** or
**a container (Mode D)**: "The harness can support that; it cannot enforce it."

## What it is

`jichi-harness` is jichi's third C89 program, built and installed beside `jichi` and
`jichi-convert`. Its job is to drive an agent — jichi or any agent — unattended, with the operator deciding:
lay out a drive, run the agent's turns, mirror the agent's clone, push under a fixed prefix, and
stop when the drive's end is reached or the operator stops it. It is C89 for D4's reason: it reuses
what jichi already has and tests — the spawn primitive, the environment scrub, the redactor —
and passes the same gate and lints; a shell script would rebuild those by hand,
and quoting a credential in `sh` is where such scripts go wrong. It also applies
jichi's memory protection itself: `main()` calls the same protection call before any command,
so a same-user process can no longer read the key the harness holds out of its
`/proc/<pid>/environ` or readlink its executable while it runs (`doctor` reports the
state; the opt-out `JICHI_KEEP_DUMPABLE=1` is honoured by the call itself).

## The threat model

Carried from section 6 of the plan: what is protected, from whom, and why it matters.

| What to protect | From whom | Why it matters |
|---|---|---|
| The git token, the model API key | the model's commands | a stolen token pushes anywhere the token can; a stolen key spends money or quota |
| The operator's own files (`~/.ssh`, other projects, the browser profile) | the model's commands | everything the agent's user can read, a hostile command can read and send away |
| The repository's history and other branches | a run gone wrong | a force-push or a rewrite cannot be undone for others |
| The host's integrity (planted hooks, `core.fsmonitor`) | a planted file that runs later as the operator | a `.git/hooks/*` or `core.fsmonitor` runs when anyone runs git there |
| Other tenants | each other | on a shared server, one user's run must not read another's |

The standing caveat: jichi's own protections stop at one boundary, and "A command runs as you"
([`HARDENING.md`](HARDENING.md)).

## The commands, as they land

| Command | Phase | Role |
|---|---|---|
| `init` | P2 | lay out a drive's or a rehearsal's directory (built, M1053 H2) |
| `doctor` | P2 | check the environment and its prerequisites |
| `mirror` | P2 | `fetch` + `head` (batch H3b) read the team's clone into a harness-written mirror; `push` (batch H3c) writes it to the remote -- the sections below |
| `run` | P2 | one lead run: the key from its file into the spawn's env, the prompt WITH the previous run's handoff, the records outside the workspace (built, M1057+M1058 H4) |
| `drive` | P2 | the outer loop until the drive's end: fetch, run, push, the records snapshot; pause after three quick failures (built, M1059 H5) |
| `push` | P2 | the scheduled host push: `records` / `tick` / `backlog` / `units` / `run-drive` (built, M1147 H7) |
| `notify` | P2 | deliver a gate verdict: the inbox note, the live-run inject, the digest line, the operator hook (built, M1152 H8) |
| `watch` | P3 | the gate watcher: `gate` (one tick on a READY line) + `units` (the generated timer/service) (built, M1153 H9a; the section below) |
| `gate run` | P3 | the gate RUN: five stage bodies (--stage ledger/verdict/sweep/ci/redfirst), the orchestrator (M1159) that runs them in order and says the verdict, gate units (M1159) |
| review (the reviewer) | P3 | the landing's second opinion: a different model's review of the range the gate just judged -- advisory, never waited for (built, M1232 H14) |
| outage | P3 | `page` / `page-watch` / `probe` / `park` / `restart` (M1213, H12): a model outage -- the section below |
| checkin | P3 | the reboot check-in: what survives a reboot by itself and what needs a hand, read-only (built, M1224 H13 -- the section below) |
| watchers | P3 | `status`, `gate`, `review`, `verify`, `probe` — not yet phased in a batch |
| landing | P5 | `land`, `approve` (built, M1159+M1202, H10 — the section below) — `pending`, `integrate` not yet phased in a batch |

At this commit `init` (M1053, H2), `doctor` (M1052, H1b), `mirror fetch` + `head` (batch H3b),
`mirror push` + the `credential-helper` subcommand (batch H3c), `run` (M1057+M1058, H4: the lead
run and the handoff of the previous run's records), `drive` (M1059, H5: the outer loop),
`push` (M1147, H7: the scheduled host push — its five subcommands are in the section below)
and `notify` (M1152, H8: the gate verdict delivered to its readers — the section below)
and `watch` (M1153, H9a: the gate watcher — the section below)
and `gate run` (M1154+M1159, H9b: the five stage bodies, each addressable on its own with
`--stage`, and the orchestrator that runs them in sequence and says the verdict)
and the outage verbs `page` / `page-watch` / `probe` / `park` / `restart` (M1213, H12: a model outage -- the section below)
and `checkin` (M1224, H13: the reboot check-in -- the section below)
and review (M1232, H14: the reviewer -- the section below)
are built — every P2 command plus `watch`, `gate run`'s full run, the outage verbs, `checkin` and `land`/`approve` from P5; the
port lands them batch by batch, H1 through H10, and this table is what a learner checks when one lands.
`doctor` takes the global `--config <file>` option; it reports on the harness configuration in the
same shape as `jichi doctor` (the
`%d ok, %d warning(s), %d problem(s)` summary line, exit 1 on a problem, and a `--output json`
form). `mirror fetch` takes the global `--config <file>` plus a `<mirror-dir>` and the
`fetch`/`head` verbs (see its section below). `run` takes the global `--config <file>` plus a
`--tenant <name>` and a `--run <N>` (see its section below). `drive` takes the global
`--config <file>` plus a `--tenant <name>` and the `--once` / `--tick <s>` options (see its
section below). A bare `mirror` (no verb) still refuses with `not built yet` (exit 2) — it is the
one verb the port has not claimed. The later phases are named only so the page does not promise a
shape no batch has claimed.

## `init`: laying out the drive or a rehearsal

`jichi-harness init --config <file> <drive|rehearsal> DIR [--from <repo>] [--jichi-bin <path>]` is
the C89 port of the drive's `setup-dir.sh` (M1053, H2): the first harness command that runs git,
and the only one that lays out a directory. What it lays out, in the order the script did:

- the plain directories (`runs/`, `inbox/`, `backups/`, `bin/`, `verify/`, `home/.cache/`,
  `home/.jichi.d/tool-output/`);
- the pinned `bin/jichi` (a copy of `--jichi-bin`, or of the `jichi` next to the running harness,
  mode 755, reported by its `build:` stamp);
- the secrets: in a **drive**, `key.env`, which references the model key file
  (`JICHI_HARNESS_MODEL_KEY_FILE`) and reads it when sourced — never a copy of the key — mode 600;
  in a **rehearsal**, random canaries (`canary.env`, `canary.token`);
- in a rehearsal, `standin.git`, a local bare stand-in for the remote, carrying the source's plan
  branch — a sink the source is pushed into by path, with no origin of its own, and no real remote.
  **Until the push commands land (H3), do not push from an init-made mirror with plain git; nothing
  in jichi-harness pushes yet** (the mirror has no push guard: the key-scan and size-check land in
  H3, def-337);
- `team/`, a clone of the source's plan branch switched to `<prefix>/main`, its origin pointed at
  `/nonexistent-the-harness-pushes` (the team never fetches or pushes; the harness pushes from the
  mirror), its `*.sample` hooks removed;
- `mirror.git`, a bare repo whose `origin` is the remote (the drive's, or the stand-in in a
  rehearsal), its fetch refspec `+refs/heads/*:refs/remotes/origin/*`, and an initial fetch —
  reported, not fatal — that runs with a cleared credential helper;
- `recs/`, an orphan branch `<prefix>/records` with a committed `README.md` (the identity from the
  config's `drive.gitName` / `drive.gitEmail`) and `origin` set.

The **idempotence promise** (the core of H2): `init` never deletes. A part that already exists is
reported ("left as it is") and left alone, so a second run completes what a first run left undone
and changes nothing else — the canaries are redrawn only if absent. A usage refusal (an unknown
mode, a missing `DIR` or `--from`, a missing pinned binary, a drive with no model-key reference)
exits 2 and says what is missing **before** any part is written. Every git child runs M2-neutral
(the `-c` flags and the secret-env scrub, as in `src/tools/jc_tool_git.c`).

The **canary rule**: a rehearsal's key and token are random 24-hex draws, `CANARY-` and
`tokcanary-` prefixed, independent per directory — a rehearsal's canary is useless outside its own
directory, and it is never the real key or token.

What `init` **deliberately does NOT do** (the port's CHANGED lines): no `DIR/harness/` archive —
the C port IS the harness, there is no script to install (CHANGED 4); no rehearsal
container-prefix / unit-name rewrite — Mode A has no containers, the rewrite lands with Mode D
(def-336); and no pre-push hooks or credential helper — `init` lays out the repos **without arming
them**; the key-scan, size-check and mirror wrapper land in H3 (def-337). A bare `init` with no
mode still prints the `not built yet` refusal (the driver
`tests/smoke/harness_third_program` asserts that form).

`doctor` takes no live probe at this commit: it never opens a secret file and never makes a model
request, so a broken or missing `--config` is a reported problem (exit 1), not a usage rejection
(exit 2). `--output json` is a doctor option; `--config` is global (before the command), the same
place `jichi` takes its `--config`.

## `mirror fetch`: reading the team's clone into a mirror only the harness writes

`jichi-harness mirror fetch --config <file> <mirror-dir>` is the C89 port of the drive's
`mirror.sh` `mirror_fetch` (batch H3b) — the first harness command that reads the team's
repositories. `jichi-harness mirror head --config <file> <mirror-dir>` is the port of
`mirror_head` (the team's last committed head, as the mirror holds it).

The **mirror** is a bare repository the harness wrote (via `init`); the **source** is the team's
clone. Before any git child touches the mirror, `mirror fetch` runs five git-free integrity
checks and **refuses (exit 2, naming the failed check)** on the first that fails:

1. **bare** — the mirror's `HEAD` is a symref (a `ref: ...` line); a non-bare dir (the team
   clone) or a detached HEAD is refused;
2. **ownership** — the mirror directory is owned by the harness's uid (a `git init --bare`
   mirror is umask 022, mode 755; the concrete, init-consistent half of the note's check 2);
3. **config bytes** — the mirror's `config` is byte-identical to the copy `init` stored at
   `<mirror's parent>/mirror.git-config.harness-copy` when it created the mirror; a missing
   stored copy is refused (check 3 cannot run), as is a diff;
4. **no alternates** — there is no `objects/info/alternates` under the mirror (the file that
   makes git run `core.alternateRefsCommand` over an alternate object store);
5. **hooks** — `hooks/` holds nothing but git's own `*.sample` templates (init lays the mirror
   out unarmed; any regular file there is a plant, def-337).

A same-uid racer (a plant between the check and the git call) is **not** caught — the precheck is
a check-then-use guard, and the complete fence is Mode B / P4 (def-338); walking the targets an
`alternates` file names is likewise deferred (def-339).

Once the checks pass, the fetch runs, all through a git child carrying the M2 neutralisation
(`-c core.fsmonitor=` `-c log.showSignature=false` `-c commit.gpgsign=false`
`-c core.hooksPath=/dev/null`), `GIT_CONFIG_GLOBAL`/`GIT_CONFIG_SYSTEM` pointed at two empty
harness-owned files, and the second layer `-c core.alternateRefsCommand=`:

- the **team's branches** — `fetch -q --no-tags <team clone>`, refspecs
  `refs/heads/$BR/main:refs/heads/$BR/main` and `refs/heads/$BR/work/*:refs/heads/$BR/work/*`
  (where `$BR` is the config's `drive.branchPrefix`). No `+`, no `--prune`, no tags. A
  **non-fast-forward** rejection (the expected case the no-`+` discipline is for) is reported as a
  line and **tolerated** — the other refspecs in the same fetch still applied, so the command
  exits 0 and the mirror keeps the rejected ref's old tip. A **transport** failure (a bad or
  missing source) exits 1 with the captured git output (first ~200 bytes).
- the **kept attempts** — for each checkpoint store under
  `<dir>/home/.jichi.d/checkpoints/<k>/` whose `config`'s `worktree =` line (read as a file) is
  **byte-exactly** the team's workdir, `fetch -q --no-tags <store>` with refspec
  `refs/jichi/discarded/*:refs/kept/<k>/*`. A store whose worktree is not the team's is **skipped,
  not errored** (the 2026-10-18 incident: a lead's scratch-probe store with a worktree that
  exists only in its own container); a failing kept fetch is a report line, not fatal.

`mirror head` prints the mirror's `refs/heads/$BR/main` short hash on stdout; a missing ref
prints nothing (the script's `2>/dev/null` shape). The **push** (batch H3c, its section below) takes the same five prechecks, adds the URL guard and the
C key scan + size check, and pushes through the credential-helper (def-337's hook installation is what H3c
replaces with C logic: no hooks on the push). Driver: `tests/smoke/harness_mirror_fetch` (red-first).

## `mirror push`: writing the mirror to the drive's remote (and the credential-helper)

`mirror push` takes the global `--config <file>` plus a `<mirror-dir>` and is the WRITE half of the
mirror: it reads the mirror and pushes the drive's refs to the remote `init` laid out (a rehearsal's
local bare stand-in, a drive's GitLab URL). It is, in order, a sequence of REFUSALS — each step
refuses (exit 2, a precheck or the URL guard) or refuses (exit 1, a secret or a size) and the push
never happens:

1. **the five integrity prechecks** — the fetch's checks, run git-free, BEFORE any git call in the
   mirror (a same-uid plant is a check-then-use window; the complete fence is Mode B, def-338 /
   def-346);
2. **the URL guard** — the effective push URL (`git remote get-url --push origin`, the mirror's own
   config) must equal the mirror's stored-config-copy `remote.origin url` byte-exact. A plant that
   re-points `origin` (a `set-url`, a `pushurl`, an `insteadOf`) is refused; a GLOBAL-config plant is
   *neutralised* (the child's `GIT_CONFIG_GLOBAL` is an empty file the harness wrote) — it is
   invisible to both the guard and the push, so the push lands at the stored URL;
3. **the key scan** — the model key and the git token are read from the files the configuration
   names, at the moment of use (a secret that cannot be loaded is a refusal, fail-closed), and every
   blob the push ADDS is scanned for the two secrets verbatim. So is every commit the push adds
   (its author lines and its message) and every directory (the file names in it): a secret is a
   secret wherever it stands in what the push sends. The range is the pushed tips minus
   the remote's CURRENT tips — read by `git ls-remote <stored URL>` — because a push by URL does not
   advance the mirror's `refs/remotes/origin/*` (the tracking refs are stale by construction); a
   `.gz`'s decompressed content is not scanned (def-341);
4. **the size check** — no blob version over 8 MiB, no push over 20 MiB (the reference's constants;
   the config knobs are def-342); a scan that resolves zero pushed tips is a refusal, not a pass;
   then, when the config turns it on, **the identity check** (below);
5. **the push** — `git -C <mirror> push -q <stored URL>` the refset `<br>/main` + `<br>/work/*`,
   through the M2 neutralisation + `core.hooksPath=/dev/null` (the guards are C logic, no hooks) +
   the credential-helper. `--force` is never on the argv, and `refs/kept/*` is pushed only when the
   config sets `pushKept` (default off, the reference's `PUSH_KEPT=0`); then the key scan and the
   size check read the kept refs too. Before 2026-11-13 they did not: the kept attempts were pushed
   after a scan that never saw them. More pushed tips than the scan carries (24) is a refusal, never
   a silent drop. A non-fast-forward refusal is a FAILURE (exit 1, git's
   `(fetch first)` captured), unlike the fetch's report line.

**The identity check (off by default).** A commit of the drive needs the operator's identity and
three trailers, and the first check of that used to be the gate's ledger, hours after the push,
when the commit could no longer be changed. With a dial set, the push applies the ledger's own
rule (the section on `gate run` states it; one function serves both) to the commits it would
add, before it pushes:

| Config key | Judges | Values |
|---|---|---|
| `host.pushIdentity` | the commits `<br>/main` would add | `off` (absent), `warn`, `refuse` |
| `host.pushIdentityWork` | the commits the `<br>/work/*` refset would add (and the kept refs with `pushKept`) | `off` (absent), `warn`, `refuse` |
| `host.ledgerAddress` | the address every commit must carry | required when a dial is on (exit 2 without it) |
| `host.ledgerModels` | the model-id prefixes a commit's `Jichi-Model` may begin with | required when a dial is on (exit 2 without it) |

- **`refuse` holds back that kind of ref and nothing else.** With a bad commit on main, main is
  left out of the push, the work refset still goes, and the push exits 1. The output names each
  bad commit with the ledger's reasons and says how a commit that is not pushed is repaired
  (`git commit --amend --trailer ...`; for a merge, `git merge --no-commit` and then
  `git commit --trailer ...`).
- **`warn` names the commit and pushes it.** That is the setting for work in progress, which
  must leave the host.
- **Main is judged against the remote's main,** not against everything the remote holds. A bad
  commit that already sits on the remote under a work ref is still judged when a merge brings
  it into main. On a first push, when the remote has no main, the drive's own work and kept
  refs are left out of the exclusion for the same reason.
- **The records branch is not judged:** its commits are machine snapshots without trailers, and
  it is another verb's push.
- **No accept file.** A commit the operator accepted is below the remote's main and is not
  judged again.
- **A word that is not `off`, `warn` or `refuse` is exit 2,** naming the word: a misspelt
  `refuse` is never read as off. A commit that cannot be read is a refusal of the whole push.

Driver: `tests/smoke/harness_mirror_push` cells 36 to 42.

**What the check finds reaches the lead.** The check's lines are on the push's own output,
which nobody reads while a drive runs. With main on `refuse` the lead would go on committing
on a main that never leaves the host. So `push tick` asks the push what its identity check
found and delivers it:

- **A note in the drive's inbox and an inject into the live run,** by the machinery of
  `notify` (below). The note is `<stamp>-push-<SHA8>.md` and begins `Host push (automatic,
  <now>): `; it names every commit with the ledger's reasons and says what to do. It is not a
  verdict of the gate: there is **no digest line and no `host.notifyCommand`** for it.
  A push note never replaces a file: the stamp is to the minute, and when the name is taken
  the note is written as `<stamp>-push-<SHA8>-2.md`, then `-3`.
- **Once per new set of commits.** `<pushHome>/push-identity.state` holds the set that was told
  last. The same set at the next tick sends nothing. A tick whose check finds nothing empties
  the file, so a later fault is told again.
- **The page says what happened.** When main was held back, the tick's PAGE line and
  `host.pageCommand` get `jichi drive: main held back: N commit(s); first: <sha8> <reasons>`
  in place of the general sentence, on the first failed tick, every sixth, and on the tick
  that first sees a new set.
- **A warning is told too.** With `warn` the commits are pushed and the tick succeeds; the
  note is marked `WARNING (the commits were pushed)`, and there is no page.
- **A note that cannot be delivered does not change the tick's exit code,** as a failed page
  does not. The note is kept in `<pushHome>/push-identity.pending` and the next tick sends it
  first. It has to be kept: with `warn` the commits are pushed by the very tick whose note
  failed, so the next tick's check would find nothing left to name.

Driver: `tests/smoke/harness_push_identity`.

**The credential-helper** is the push's only secret channel, and it is a subcommand git spawns, not
a shell script the mirror holds. The push child carries, in its env: the TOKEN FILE's path (a name,
never the token) and the CONFIGURED REMOTE URL. On `get`, the helper parses the credential identity
git sends on stdin (`protocol=`, `host=`, `path=`, `-c credential.useHttpPath=true`) and answers
with the token read from the file only when the identity is the configured remote — the same-uid
process that can re-point `origin` between the URL guard's check and the push (def-346) cannot make
the helper answer for a different project: a `get` with another host or path is a refusal (exit 1,
no `password=` line). `store` and `erase` read and discard stdin and print nothing. The token
never appears on a command line, in a log, or in the mirror.

The scans have a bounded input, and a bound that is reached is a REFUSAL, never a "partial scan, go ahead": the object listing and the batch-check listing each come back through a capped capture, and when a listing overflowed that cap (the reference constants: 8 MiB for the listing, so a push whose range is larger), the push used to proceed with every object past the cut invisible to BOTH the key scan and the size check -- a secret or an oversized blob could ride out unscanned. Each stage names itself in the refusal (which listing overflowed, and that the push is refused because an object past the cut would go out unscanned), the cap is not raised to make the range fit, and the refusal is the fence: a listing that overflows is one the drive's own pushes never need (the pushes stay small by their own bound), but a range past the cap is refused rather than sent partially scanned. The overflow shape itself is exercised by a test-only build the driver makes itself with a lowered cap -- every ordinary build is byte-identical (M1208 S4) -- and the test input stays in the driver, per SECURITY.md. The same holds for the read of ONE object. A file version, a commit or a directory is read through a capture of 64 MiB, and one that is 64 MiB or larger is not searched in part: the push is refused, and the refusal names the object and says that it is larger than the scan reads. This applies to `mirror push`, to `push backlog` and to `push records`; until 2026-12-04 the three searched the part they had read and reported no secret (`tests/smoke/harness_push_scan_whole` holds each case with objects of the real sizes).

Driver: `tests/smoke/harness_mirror_push` (red-first, 31 cells).

## `run`: one lead run in Mode A

`jichi-harness run --config <file> --tenant <name> --run <N>` (M1057, H4) starts ONE lead run and
carries its records. It is the C89 port of the drive's `run-lead.sh` with the **container half
dropped** (Mode A has no podman — D4) and the **record and key-delivery half kept**. In order:

1. **the pre-run refusals, all BEFORE any layout or spawn** (exit 2, nothing is created): the
   loader's verdict on the config; a `--tenant` that names no tenant (named); a selected tenant with
   no `workdir`; a drive with no `dir`; a model-key reference not set (the REFERENCE is named,
   never a value);
2. **the key** — read from the file the configuration names, at the moment the run starts, and
   handed to jichi through the spawn's ENV vector under the fixed `JICHI_API_KEY` — never on argv,
   in a URL, a log or a record. The parent unsets `JICHI_API_KEY`/`JLU_API_KEY` from its own
   environment before the read, so the file is the only source an ambient key cannot masquerade as
   (the driver's R2 cell proves a distinct ambient key never reaches the model). jichi's own scrub
   (M1043-a) drops the name again from every child it forks;
3. **the lead-model guard** — a `drive.leadModel` the tenant's config does not name WARNS on the
   harness's stderr and OMITS `--model` (the run proceeds on the config's routing). This is a COST
   FENCE, not a refusal: a raw id reaching the gateway is the priced-model class (ANECDOTES #68);
4. **the spawn** — the pinned jichi, `-C` the tenant's workdir, with the full flag set: **caps off**
   (no `--deadline`, no `--budget-tokens`) and **fences on** (`--max-tool-calls`, `--verify-timeout`);
   stdin at `/dev/null` so a blocked spawn cannot hang the run (the ANECDOTES #64 class). The
   harness exits the child's exit status.

**The records land OUTSIDE the workspace**: the journal, telemetry, stream, stderr, the prompt and
the run's meta all go to `<dir>/runs/N/`, never under the tenant's workdir. The `## This run`
prompt and the meta state that path, so the model reads it where it is (Mode A has no read-only
`/records` mount; the container's mounts are the port's CHANGED lines). **The supervisor's inbox
notes are moved into the run's records ONLY after the run's first model call succeeds** — a run
that dies before its first call keeps its notes in the `inbox/` for the next run (the incident the
reference's gateway-wait names: runs that consumed the inbox and died without delivering it).

### The handoff (M1058, H4): what the previous run left you

Before the spawn, the run builds the `## What the previous run left you` section of the prompt
from the PREVIOUS run's own records (the port of the drive's `handoff.py`) and keeps it with this
run's records as `runs/N/handoff.md` (an empty file when there is no section). The section is
mechanical: the previous run's `meta.txt` (how it ended — `rc`, the minutes, the `team_head_after`
commit), its `stream.jsonl` (the model's last message, its todo list as last written, the files it
read or changed, its `spawn_parallel` batches, the manager's notes it was given — at most four,
the rest counted), each line capped and the whole section cut at 6000 bytes with a marker. It
FAILS OPEN: a previous run whose records are missing or unreadable starts the next run without the
section (the run's exit class is unchanged), and the reason is filed to `runs/N/handoff.err`.
Port differences from the reference, each named: the run writes the `team_head_after` meta line
itself (the reference's loop wrote it), the notes' "full text is in" path is the Mode A records
dir (there is no read-only `/records` mount), `apply_patch` edits are counted per `edits[].path`
(the reference reads only a top-level `path`/`file` and so never counts one), the batch lines pair
each `spawn_parallel` call with its `tool_result` BY ID (ties by stream order), and a `.gz` note is
`(unreadable)` by name (def-358 — no gunzip; the reference gunzips, but no drive in this
repository has ever written a compressed note).

**Not built yet**: the post-run record collection (def-355), a per-tenant
`apiKeyEnv` name (def-356) and the gateway-up probe (def-357; H5's loop is built but the probe
itself stays in the `run` — a broken gateway is not parked twice, once in the run and once in the
loop).

Driver: `tests/smoke/harness_run` (red-first, 17 cells).

## `drive`: the outer loop, until the drive's end

`jichi-harness drive --config <file> --tenant <name> [--once] [--tick <s>]` (M1059, H5) is the C89
port of the drive's `loop.sh`: it runs the team's lead in a loop **until the operator stops it or
the config's `drive.end` is reached** — a bound on the *drive*, not a cap on the *runs* (the plan
§3: "the loop sets no deadline and no budget" on a run; a run keeps the reference's caps-off,
fences-on). It is the last P2 command; with it the harness can drive itself (or any agent) with no
supervising session — the program D4 said it would build. In order, per the reference:

1. **the pre-loop refusals, all BEFORE any run or layout** (exit 2, nothing runs): no `--tenant`
   (named); a `--tenant` that names no tenant, or a tenant with no `workdir` (the `run`'s own
   refusal, reused — so a bad tenant is refused the way a run would refuse it); `--tick 0` (a zero
   tick is a refusal, not an "always"); and a `drive.end` that does not parse (exit 1, the line
   `the end time does not parse` logged BEFORE any `loop start` — a deadline that parses to the
   wrong instant is the class of cap that manufactures a plausible different answer, so it is
   refused, not guessed). It parses in exactly two forms, `YYYY-MM-DD HH:MM:SS +ZZZZ` and a bare
   `YYYY-MM-DD HH:MM:SS` (UTC), with a real calendar day; since 2026-11-13 `+01:00`, a zone name, a
   `Z` and `2099-02-31` are each refused (before, they were read as wrong instants).
2. **the run counter** — read from `<dir>/runs/` ONCE at start: a name counts only when every byte
   is a digit, parsed in base 10 (a drive's counter is `0009`, and `0009` is not octal `9`), and
   the drive starts the next after the max (a plant of `runs/0008` yields run `0009`, not `0001`).
3. **the outer loop** (the reference's order, kept): at the top of every iteration the STOP file
   (present → `STOP file present: loop ends`, exit 0) and the deadline (past →
   `deadline reached: loop ends`, exit 0) are checked BEFORE a run starts, so the loop never starts
   a run it will not finish; then `mirror fetch`; then `run N: start`; then the run is spawned as a
   **child process** (the harness's own binary, `run --config … --tenant … --run N`, in its own
   process group with stdin at `/dev/null` — never a re-exec that would lose the loop's state); then
   the loop POLLS the run every 10 s (the reference's granularity): at the `--tick` second it does
   the periodic push + a `partial` snapshot (so a long run's records reach the records clone before
   it ends), and if the deadline has been reached mid-run it sends the run's group a **SIGINT — the
   way Ctrl-C stops it, so the run's journal is written — and never starts the next run** (the run
   forwards the signal to its jichi child and SURVIVES, writing its own `rc=130`/`end=`/
   `team_head_after=` before it exits; see the handoff's `Not built yet` above for the run's side);
   then `run N: end rc=<rc> after <t> s`, the end-of-run push, a `run N: team head <sha>` line (the
   MIRROR's main, read after the push — the run's own `team_head_after` meta line reads the
   WORKDIR's HEAD, and the two may differ when the lead left a non-main branch checked out; the
   note names it so a mismatch is read as two different truths, not a bug), and a `final` snapshot;
   then **the quick-failure count**: a run that exits non-zero in under 120 s is "quick", and after
   THREE quick failures in a row the loop logs `three quick failures in a row: waiting 10 minutes`
   and pauses (the reference's `sleep 600`) — but the port sleeps it in 10-s slices each checked
   against the deadline and the STOP file, so a deadline that arrives mid-pause ends the drive
   (the reference's solid `sleep 600` cannot see a deadline arrive during it; a pause outlives the
   drive there). `--once` ends the loop after the current run; `--tick <s>` overrides the config's
   `drive.tick` (default 1200 s).
4. **the records snapshot** (every periodic and every final) — the run's `runs/N/` is copied into
   the records clone's `recs/runs/N/`: a regular file over 1 000 000 bytes is gzipped and its plain
   twin removed (and vice-versa, so a file that shrank under the threshold between a `partial` and
   the `final` leaves the current form, not both); the four subdirs `notes`/`lmstudio`/`sessions`/
   `attempts` are ALWAYS gzipped, no threshold. Then the records clone is committed (`records: run N
   (KIND)`, the KIND is `partial` or `final`) with the identity the config carries, and — in **Mode
   A** — the push of the records branch is the **named no-op** (def-360): the commit is the record,
   the push is not built, and the loop logs `the records push is not built`. The team's own push
   (`save_team`'s `mirror push`) IS built, and is **switchable**: a `drive.teamPush` of `false`
   makes `save_team` fetch but NOT push the team's refs (the operator's "loop, fetch, snapshot, no
   push" switch; the reference's `TEAM_PUSH`, default on).

**What the snapshot never copies**: a SYMLINK, a FIFO or a device under `runs/N` is SKIPPED by name
(logged), and every git child the loop starts inside the records clone runs with git's config
neutralised (no fsmonitor, no hooks, no gpgsign, no signature check, and an empty `GIT_CONFIG_GLOBAL`
/`GIT_CONFIG_SYSTEM`) — in Mode A the agent is the SAME user as the harness and can plant a
`runs/N/link` at a key file or a `recs/.git/hooks/pre-commit`, and neither reaches the remote or
runs as the harness. That is the one place the port is TIGHTER than the reference (the reference's
`[ -f ]`/`cp -p`/`gzip -c` all follow symlinks), and the note (behaviour 11, CHANGED 7/10) names it
with the reason.

**The secret rule holds through the loop**: the model key and the git token never reach the loop's
argv, `harness.log`, a snapshot, or a child's environment beyond what `run` and `mirror push`
already do (the run reads the key at its own spawn; the push's credential-helper reads the token
when git asks). A `partial`/`final` snapshot that captured a key would push it (def-360 aside, the
records are the point) — the symlink-skip and the neutralised git children are the teeth.

Port differences from the reference, each named in `notes/M1059.md`: the container half is dropped
(the one `podman kill --signal INT` becomes a SIGINT to the run's process group); the run child's
stdout is CAPTURED into `harness.log` (the reference redirects no run output there, only its git
children); the deadline is read from the config's `drive.end` (a documented form, else refused)
rather than a shell `ZD_END`; the `team_head_after` meta line the loop once wrote is the run's own
now (M1058); and the records push is the def-360 no-op. The note is the authoritative list.

Driver: `tests/smoke/harness_drive` (red-first, 11 cells; the whole P2 port is now exercised end to
end against the real mockmodel, real git, and a local bare stand-in — no GitLab, no gateway, no
real key or token).

## `push`: the scheduled host push (M1147, H7)

`jichi-harness push --config <file> <subcommand>` is a new top-level verb (alongside
init/doctor/mirror/run/drive) and the C89 port of the drive's **host-side** push scripts
(`push.sh`, `push-tick.sh`, `push-backlog.sh`, `run-drive.sh`, the systemd units): `mirror push`
(M1056) is the team's half, these are the host's half — the schedule that drives the pushes from
outside the container. Each subcommand takes the global `--config` (plus its own positionals);
a bare `push` (no subcommand) and a subcommand without `--config` are usage refusals (exit 2);
a config with no `host` block is refused naming it (exit 2) — the host commands are host-side by
construction and a config that names no host dir must not guess one.

- **`push records --config <f> <recs-dir>`** — pushes the records branch (the `recs/` repo
  `init` built, its orphan `<prefix>/records` ref) by the STORED URL — the harness-written config
  copy beside the recs dir is the reference, never the mutable `origin` name — and never with
  `--force`. It carries the key scan and **no size check**: the records are large by design, and a
  secret in a blob the push would add is refused (exit 1, the path named, the secret never
  printed). The scan itself has one bound: a records file of 64 MiB or more is refused, with its
  path, because the scan reads less than that of one file and does not let out what it has not
  read whole. This retires def-360 for the in-loop records push (the `drive` section).
- **`push tick --config <f>`** — ONE locked host push: the team push (the built `mirror push`
  machinery, in process) then the records push; the tick's rc is the OR of the two, passed
  through (the oneshot service sees the failure). Under `<pushHome>/push.lock` it is a LOCK, not a
  cap — a tick that starts while another holds it WAITS. On a failure it keeps a consecutive-
  failure count and, on the FIRST failure and every SIXTH, appends a `PAGE:` line to the tick's
  out file and runs the configured page command (a notification failure is logged, never fatal).
- **`push backlog --config <f> TIP...`** — a STEPWISE FAST-FORWARD push of named tips, oldest
  first, from the host-only `push.git`: each step is a team push with both checks on (key scan
  and size), followed by a re-fetch; the command stops at the first refused step (exit 1, a log
  line naming the step, no `done`). The over-limit case is SPLIT, not raised: an earlier valid
  step lands, the over-limit step is refused, and the operator picks an earlier TIP.
- **`push units --config <f> [-o <dir>]`** — GENERATES the two systemd user units
  (`jhp-push.service`, the oneshot that runs the tick; `jhp-push.timer`) — printed to stdout, or
  written to `-o <dir>` — not hand-written: the file carries a marker saying so, its `ExecStart`
  names the tick COMMAND (not a script path), and the timer's schedule comes from the config
  (`host.pushOnCalendar`, absent = refused naming it, NO fallback) so two drives' pushes never
  share a minute on the same host. This container has no systemd: the generation is built and
  tested; the supervisor installs the real units on the host.
- **`push run-drive --config <f>`** — prints the podman argv the host WOULD build for the drive
  as one shell-quoted line. DRY by default: it never execs podman from inside this drive's
  container (the operator's rule — never run what may write to learn what it does; a host
  install of the port would exec), and it keeps the reference's invariant — the git TOKEN file is
  never mounted into the drive container.

**Port differences from the reference, each named** (`notes/M1147.md` is the authoritative
list; the driver holds each one):

- the lock is POSIX `lockf` (a WAIT) not `flock(2)` — the two lock kinds are invisible to each
  other on Linux, so the port's tick serialises with ITSELF (another `push tick`), NOT with a
  still-running reference `push.sh`; the switch-over runs the port against its own pushHome;
- the page command is a CONFIG FIELD (`host.pageCommand`); the reference's hard-coded desktop
  notifier is gone — absent, the PAGE line is written and nothing runs; present and failing, the
  PAGE line is still written and the failure is named on stderr (since 2026-11-13 also a non-zero
  exit, `127` included: on the default fork backend a command that cannot be executed is the
  child's exit 127, and that had been silent);
- `run-drive` PRINTS the argv instead of execing podman;
- the records push is a SEPARATE command (`push records`) from the team push (`mirror push`), so
  the team push's five integrity prechecks, URL guard and size check keep their meaning there,
  and the records push (no size check — large by design) does not borrow their name.

Drivers: `tests/smoke/harness_push_records` (6 cells), `harness_push_tick` (9),
`harness_push_backlog` (10), `harness_push_units` (6) and `harness_push_rundrive` (7), all
red-first against a local bare stand-in with a canary secret (never a real key or token); the
existing `harness_init` and `harness_third_program` drivers carry the batch's own cells.

## `notify`: delivering a gate verdict (M1152, H8)

`jichi-harness notify --config <file> [--inbox <dir>] <SHA8> <TEXT> [ATTACH]` delivers a gate
verdict to its readers, and it is the C89 port of the drive's host-only `gate-note.sh`. It is a
**printer and a messenger**: it carries no verdict logic of its own, so a new verdict word costs
nothing here — the gate (H9) decides, and every verdict it writes, a withdrawal and an INVALID
included, is delivered. Four channels:

- **the note, for the lead** — the next run reads it. The file is
  `<inbox>/<stamp>-gate-<SHA8>.md` (byte-identical to the reference: `<stamp>` is `date` at the
  minute, the `<SHA8>` verbatim — the reference takes it as the full commit id, so a full 40-hex
  id leaves an empty filename suffix, a quirk one driver cell pins), written atomically (`.tmp`
  + `mv`, so a half-written note is never visible to the run's assembly list). `run` (M1057)
  receives it: a note written near a run boundary stays in the `inbox/` for the next run's
  prompt, moved into the run's records only after that run's first model call succeeds.
- **the inject, for the live run** — the reference's three-half live test, verbatim: the newest
  `runs/<4-digit>` by numeric sort is LIVE iff its `ctl/lead.sock` is a real socket, its
  `meta.txt` carries no `end=` line, and no scratch inbox is set. The inject runs the drive's
  PINNED `<dir>/bin/jichi` (`control <sock> inject <BODY>`, the note body including its prefix,
  stdin `/dev/null` — the published-command rule, the ANECDOTES #64 class), applied at the live
  run's next model call. "The next run" and "this run" are the two deliveries: the note reaches
  every later run, the inject the one already live.
- **the digest line, for the operator** — appended to `<gateHome>/digest.md` as
  `<now> gate <s>: <REHEARSAL: ><TEXT>` (the reference's line, byte-identical; `<gateHome>` is
  the config's `host.gateHome`, defaulting to `<dir>/gate`).
- **the operator hook (CHANGED)** — the config names the command (`host.notifyCommand`), and it
  receives the DIGEST PATH, not the text: mail, chat or a webhook is then a one-line operator
  script, and the harness holds no extra secret. A hook's failure is logged, never fatal — its rc
  never changes `notify`'s rc; an absent `host.notifyCommand` runs nothing and errors nothing
  (the `push tick` page idiom, M1147). The reference hard-codes a desktop notification command;
  the port never calls it.

What it protects: a gate verdict is seen by its readers **at once, not at the next check-in**.
The four false verdicts of the plan's section 3 are the incident this command is written
against: one day, a withdrawal and a RED were written to a digest file nobody read, and a GREEN
was read from a log the watcher had already closed — a verdict reached its readers, if at all,
only at the next scheduled check-in.

`--inbox <dir>` is the **scratch inbox**: a rehearsal's delivery. Its note carries the prefix
`REHEARSAL (scratch inbox, nothing is delivered to the lead) -- ` and the inject is skipped —
nothing reaches a live run, so a rehearsal cannot be mistaken for a verdict a real run must act
on. A missing `<SHA8>` or `<TEXT>` is refused with usage (exit 2) BEFORE any write — no note, no
digest line, no hook — so a malformed verdict leaves no artifact. An empty or missing `ATTACH`
is skipped silently (the note, otherwise identical, gains no section).

The port's records are the note, the digest line and the watch line on stdout (`<now> gate <s>:
note <basename>; <inj>` — the reference's watch file becomes the caller's own log line, which
H9's gate and the driver both read); a `gateHome` that cannot be created is named in the refusal
(no digest, no note).

The **switch-over is pending** (the supervisor's, per the plan's section 6): on this drive's
host the port's `notify` will run **beside** `gate-note.sh` for real verdicts — same inputs, both
outputs kept, the decisions diffed — and the hook the supervisor configures is the host's desktop
notification wrapper, which closes the CHANGED loop: on the host the reference's own command is
what the configuration names.

Driver: `tests/smoke/harness_notify` (red-first, 7 cells; the live-inject cell runs once on a
validated head by the lead and is recorded in the drive's LOG — the M1149 precedent).

## `watch`: the gate watcher (M1153, H9a)

`jichi-harness watch --config <file> gate [--log <file>] [--state <file>] [--out <file>] [--dry]
[--unit-state <cmd>] [--unit-list <cmd>] [--unit-run <cmd>] [--pgrep <cmd>]` runs **one tick** of
the gate watcher — the C89 port of the host's `gate-watch.sh` (the timer's oneshot, every ten
minutes). `jichi-harness watch --config <file> units [-o <dir>]` prints the watcher's generated
systemd timer and service (the `push units` idiom: print, do not install).

What a tick does, in the reference's order: it reads the **LAST** `BATCH <n> READY at <commit>` line
of the LOG, waits (exit 0, the next tick is the retry) until that commit is on the remote's team
branch, checks the commit's state word (a dead `started` is re-gated, `regate` re-gates, any other
word stands), and — the heart of the port — a **later SENTENCE** of the LOG withdraws the commit only
if it says `WITHDRAWN`, names the commit, and names **no other** commit (a 7-or-more lowercase hex
token bounded by non-alphanumerics, at most 40 long, containing a letter a-f, so a date like
`20261105` is not one). A sentence never crosses a line break: each LOG line is read on its own, as the
reference's awk did (since 2026-11-13; the port had read from each line to the end of the LOG, which joined lines
into false withdrawals and missed a withdrawal with 64 KiB of LOG after it). The LOG is read whole at
any size (since 2026-11-13; a LOG of 1 MiB or more had read as no LOG, a quiet tick). An ambiguous sentence does not withdraw: a missed withdrawal costs one gate
run the lead can replace, a false one costs a drive that waits silently for a verdict that never
comes. Then the master checks (a commit already on master stands; one that is not a fast-forward is a
delivered `not-ff` RED), the busy gate (a gate or ci SERVICE named by a commit, **both** drives'
prefixes — never two `make ci` at once, and the watcher's own unit filtered out; the unit is each
`list-units` line's first field after its leading blanks, as awk's `$1` reads it: since 2026-11-13, the port had
taken the empty token before systemctl's two leading spaces and seen no gate as busy), and a team smoke
running in the team dir. Finally it starts the transient gate unit `jhp-gate-<sha8>` (refused by
name when the config names no `host.gateRun`).

What it protects: a READY is gated by **the machine's own clock, not by a session that happens to be
awake**. On 2026-11-04 a green gate waited 16.5 hours because no session ran; the watcher is the
standing fix. Its host plumbing (`systemctl`, `systemd-run`, `pgrep`) is shimmable, so this container
tests it with stand-ins and the switch-over runs the real thing on the host beside `gate-watch.sh` —
the supervisor's, per the plan's section 6, a day of ticks diffed on the same LOG. The model outage verbs (`page` / `park` / `restart`) are built in this batch (H12, M1213 -- the section below): the port is a verb family, not a `watch model` subcommand.

Driver: `tests/smoke/harness_gate_watch` (red-first, 20 cells; the four false verdicts of the plan's
section 3 — 07:55 the regate arm, 11:32 and 13:32 the two false withdrawals, 13:47 the settled rule
— are named cells).

## `gate run`: the gate RUN (M1154-M1159, H9b)

The five stage bodies (ledger, verdict, sweep, ci, redfirst — the ports of the host gate's
scripts, each addressable on its own with `--stage`) and the orchestrator that runs them in
order and says the verdict (the table row above; the `watch` section is the watcher that
starts the gate unit on a READY line).

**The `<SHA8>` at the door (since 2026-11-13).** The orchestrator refuses a `<SHA8>` that is not 7-40
lowercase hex (exit 2, `the <SHA8> must be 7-40 lowercase hex`) before it reads the config or
writes anything: the value reaches the setup's `sh -c` command lines and names the record
directory, and before that a `;` in it ran the rest as a command on the host. Every word of the
setup's git commands is single-quoted, the push repo path included. The ledger stage without an
accept list (no `--ledger-accept`, no `host.ledgerAccept`) works on an empty list; before 2026-11-13 it
read and freed an uninitialised one (valgrind-measured; the verdict happened to be right).

**The ledger's rule, and its accept file.** The ledger stage judges every commit of
`<BASE>..<HEAD>`. A commit is good when its author and committer carry the ledger address, it has
a `Jichi-Build` and a `Jichi-Model` trailer, every `Jichi-Model` value begins with a prefix the
host allows (`host.ledgerModels`, below), and its `Co-Authored-By` lines are in order:

- **Claude's line** (`Claude <model> <noreply@anthropic.com>`, any model name) is good. With any
  other address it is a bad line.
- **Any other line** (jichi's) must carry the ledger address.
- **At least one line with the ledger address** is needed besides Claude's. Without one the
  reason is `no-Co-Authored-By`, a missing trailer.
- **A commit with Claude's lines alone** that changes only files under `docs/internal/` is
  accepted and printed as such.

A bad line is named in the reason `co-authored-by=[...]`, and only the bad lines are named.

**Which models a commit may come from: `host.ledgerModels`, required.** It is a list of model-id
prefixes, and a `Jichi-Model` value is allowed when it **begins** with one of them:

```json
"host": { "ledgerModels": ["jlu/"] }
```

- **A value that no prefix allows is the reason `model-not-allowed=<id>`,** one reason per value
  (a commit can carry two, a lead's and a worker's). It cannot be accepted by the accept file.
- **The stage refuses to run without the key** (exit 2, naming it), and so does `gate run`
  before it touches anything. A list that was forgotten must not read as "every model".
- **`"*"` allows any id.** A host that does not restrict models says so in its config.
- **An exact id is a prefix of itself:** name one model by writing its whole id.
- **No vendor's name is in the code.** Until 2026-11-28 the rule was a list of six vendor
  prefixes in the source, the ones one gateway resells. It was a forbidden list where the
  intent is an allowed one: it let a bare alias through (an id such as `tts-1-hd` holds no
  vendor's name and can be billed), and every prefix nobody had thought of.
- **What it is and is not:** it judges the trailer a commit carries. It finds an honest
  mistake, such as a harness whose default model is a billed one. It does not stop a request;
  what a run may call is decided by its own config and its key.

The accept file (`--ledger-accept`, or `host.ledgerAccept`) holds one line per commit:
`<full 40-hex id> <date> <reason>`. The first line whose first word is the commit's id decides,
and the rest of the line is printed with the accepted commit. A short id never matches, and
**a line that holds the id alone accepts nothing**: an accept has a reason. Only missing
trailers can be accepted; a listed commit with a wrong address or a priced model stays bad, and
its line says so.

The stage is a port of the host gate's shell script, and the two are held together by a test:
`tests/smoke/harness_gate_run` cell 117 runs `tests/tools/ledger_reference.sh` and the stage
over the same commits and compares their output byte for byte. On 2026-11-28 that comparison
found eight differences that the stage's own cells had not, because each of those cells
described the port and not the script. The script takes the address and the allowed prefixes
from its environment (`LEDGER_ADDR`, `LEDGER_MODELS`). The script reads trailers with git's
`%(trailers:key=...)` format; on a git without it the cell is skipped.

**The -O2 unit-stage witness (M1160, the H9b gate-RED).** The gate's sweep runs a fortified
`-O2` unit stage in a FRESH clone (`make -j8 WERROR=1 CC=gcc OPT=-O2 test`); no container
stage compiles at -O2 (the default build passes no -O, and the Makefile does not recompile
on a flag change — a stale `.o` run reads as green). At e12d9876 the stage died on
`stringop-truncation` at `tests/test_gateci.c:175` and reached the host gate as
`unit o2 rc=2 NO SUMMARY (build failed or aborted)` — the gate ruled, and nowhere in the
container had seen the error. Driver: `tests/smoke/o2_unit_stage` (plan 4, the 120 s wider
tier) — it serially null-compiles that stage's 353-TU universe under the gate's EXACT
expanded flags (the `make -n -B` extraction, re-pointed at `-o /dev/null`, one `sh -c` per
line), results-counted (the count of compiles that RETURNED 0 must equal the universe — a
line count proves nothing, SV:0837), and skip-by-effect where the class cannot fire (no
gcc -O2 fortified; musl/BSD/old-gcc rows). What it protects: a fortified -O compile error
can never again reach the host gate as a NO SUMMARY — it fails in the container first, as
a named line.

## `land` and `approve`: the landing policy (M1159+M1202, H10)

What it protects: **master moves only on a green gate, a fast-forward, re-read by the remote — the
landing-side guard of the 07:14/11:32/13:32/13:55 false-verdict family.** A verdict is a claim about
a commit; a landing is master actually moving. The two used to be one unsupervised step in the host
scripts; now the gate run records every landing decision, and the move happens only through a path
that re-reads the remote before and after.

`jichi-harness land --config <f> --push-repo <d> --ci-log-dir <d> --gate-home <d> --main-checkout <d>
[--land-log <f>] <SHA8>` is the port of the host's `land.sh`. **The `<SHA8>` is a commit id and nothing
else:** 7 to 40 lowercase hex digits, the form `gate run` asks for. Anything else that git could
resolve (`HEAD`, a branch, a tag, `abc1234^`) is refused as usage (exit 2, `the <SHA8> must be 7-40
lowercase hex`) before git is touched and before a line is written to the land log. Until this
check, `land` took whatever was not empty and let git resolve it, so a name landed whatever it
pointed at when the verb ran, which need not be the commit the caller meant. It requires a green sweep verdict
recorded for that `<SHA8>`, resolves it to a commit with git, checks that the commit is on
the drive branch (an ancestor of push.git's tracking ref `refs/remotes/origin/<prefix>/main`, which
it does not fetch first) and that master is an ancestor of it,
and pushes it to master — master moves only as the fast-forward that check proves, never `--force`. After the push it re-reads the
remote (`ls-remote`) and the main checkout's `origin/master` must name the `<SHA8>`; a refresh that
did not land is a refusal, not a success. `approve` is the hand for a drive whose policy is `hold`:
it reads the last `landing.decision` line for the `<SHA8>` (only a `pending` one may be approved),
runs the same land step through the gate's capture, and records the decision with the time and the
operator's name.

**The policy word.** A drive's `landingPolicy` config key is a WORD, read as-is: `auto` (this
drive, explicitly — the gate's land step runs on a green) or `hold` (the gate NEVER runs land; the
verdict is green-held and the landing waits for a hand). Absent, or any word that is not byte-exact
`auto` (case included), fails closed to `hold` — and the override stays the gate home's `HOLD`
file: a green run that reaches the landing creates it when the policy is not `auto`, and a plain file,
present, holds even an `auto` drive. Every landing decision is recorded to the
commit's `<gate-home>/<SHA8>/landing.decision`, one appended line per green terminal (`pending`, `refused` + the
named cause, `landed`, or `refused no-land-step`); a record failure never changes the verdict's rc.

## `page`, `probe`, `park`, `restart`: a model outage (M1213, H12)

When the gateway stops answering, a drive's model calls fail for as long as the outage lasts. On
2026-11-02 that was 240 minutes: the run waited on a dead stream and nothing paged it, because the
page was a supervising session's hand-work. These five host-side verbs are the C89 port of the
drive's four host outage scripts. On the drive's host the scripts still do the work until the
port's switch-over is recorded, and three gaps remain before the port can do all of it (below).

- **`page`** (one check) and **`page-watch`** (the loop) read the model calls of the drive's last
  two runs, at every depth: the lead, its subagents and its parallel workers share one gateway. They
  keep at most 512 calls, in file order with the older run first, so on a busier pair of runs the
  newest calls are not read (a known issue in CHANGELOG.md [0.15.0]). A stretch is OPEN when there
  are failed calls after the last success; the page fires when the stretch has been open past
  **1800 s** and the latest failure is within **600 s**, and `page-watch` pages only while the loop
  unit is active (a parked or stopped drive is not paged; `page` reports the unit's state on its
  armed line but does not gate on it). They judge at the time `--now <s>`
  names, or at the clock's time without it (until the 0.15.0 release audit a missing `--now` meant
  0, and neither verb ever paged unattended). The 1800 s bound is the measured
  split: every non-block failure episode ended within 15.1 minutes, every gateway block lasted
  240. The 600 s bound keeps a stretch that ended in a dead run from paging after a resume. Once per stretch: the state file holds the last success the previous page used, so a stretch
  that recovers and fails again pages again, and the same open stretch never does. `page` writes
  the PAGE line and runs the configured page command; a command that is absent is a say-line only,
  and a command that fails is logged, never fatal. `page-watch` writes the PAGE line and its state
  and runs the page command by the same rule, once per PAGE line (in 0.15.0 it did not: a known
  issue in CHANGELOG.md [0.15.0], closed after that release). It does not create the STOP file
  (still open). **The PAGE line ends "; nothing is parked by this page"**: in 0.15.0 it ended
  "; parking the drive", as the script it was ported from does, and nothing parked. `page --park`
  says on a line of its own that it created the STOP file; no verb starts `park`. The line will
  say otherwise when `park` is armed by a unit of its own (decided on 2026-11-26, not built).

- **`probe`** is the READY check, in two halves: the gateway half is any HTTP code (a 401 means
  reachable), and the model half runs the lead's model's own live check and is READY only when it
  says tool-calling was observed. Both must answer: in two windows on 2026-11-02 the model
  answered HTTP 503 "no healthy upstream" while the gateway answered, so a gateway-only probe would
  have resumed into the outage. The model's key goes into the probe's own environment, never a log
  line, and a probe line that carried the key's prefix is redacted.

- **`park`** counts the STOP-ended lines, waits for the loop to end, and resumes only when the
  loop ended FOR the STOP file (not for a deadline), the log's last line says so, and, where the
  config names the check (`host.pageUnitFailed`), the unit is not failed. It then waits for the model to answer twice, 60 s apart -- a not-ready resets the
  count and sleeps 300 s -- and starts the loop again. **`restart`** is the same gate plus the unit
  start WITHOUT the ready loop: the operator runs it after a re-pin, when the loop must come up on
  the new binary and the outage is assumed over.
- **`park units`** (M1229, D9, H13): generates the systemd user units `jhp-park.service` and
  `jhp-park.path` for the park verb's arming. The service runs `park --config <cfg> --interval 60`,
  Type=oneshot, Nice=10, After=network-online.target, NO [Install] section. The path unit watches
  the drive's STOP file and triggers the service. Use `-o <dir>` to write the units to files.

Two gaps remain before a drive needs no person awake when the gateway dies: `page-watch` must
create the STOP file, and something must start `park` (`page --park`
creates the STOP file but does not run `park`). They are known issues in CHANGELOG.md [0.15.0]; the third one named there, that `page-watch` did not run the page command, is closed. The port differs from the reference in named places (the note is the authoritative list):
the stretch is pure C, read with jichi's own JSON parser, so the driver runs without python3; the
page's park half prints the park command and never runs it, and with `--park` it creates the STOP
file (the host arms its own unit until the switch-over); a config that names no loop unit or, where the container
must be waited on, no container name is refused by name, not run with a built-in. The host's
plumbing (the unit, the container, the probes) is shimmable: this container tests it with
stand-ins, and the supervisor runs the real thing on the host beside the reference scripts before a
verb switches to its port -- the `restart` verb's unit start is the last to switch, because a wrong
restart is a dead drive.

Driver: `tests/smoke/harness_page` (red-first, 47 cells); the stretch's unit test is
`test_pagestretch`.

## `checkin`: the reboot check-in (M1224, H13)

`jichi-harness --config <f> checkin [--push]` is the C89 port of the drive's host-only
`checkin.sh` (M1224, H13: the supervisor's read-only check-in after a reboot -- the port of
the drive's 52-line host script). What it protects: what outlives a reboot by itself
(the persistent, enabled timers) and what needs a hand (the loop, the outage watcher, a
parked drive), the current run's NAMED records, the push state as the host mirror holds
it, the drive LOG's READY/WITHDRAWN lines, the supervision log's two copies; it writes
nothing (the --push arm is the one hand-push).

The port differs from the reference in named places (the note is the authoritative list):
`drive.loopUnit`/`drive.onceUnit` from the config, not guessed (the M1213 idiom); the
container prefix `drive.containerName` from the config, not guessed; a missing
`drive.pushUnit`/`drive.pageWatchUnit` -> the state half is empty (no `systemctl` guess);
a missing `drive.branchPrefix` -> the whole team-commits section is omitted (no constant
base from the other drive); a missing `host.gateway` -> the route half is empty (no
hard-coded 134.176.194.26); the supervision-log side is named as missing, not DIFFERS; the
model-call count prints as `0` for missing telemetry, not the reference's empty string.
The host plumbing (`systemctl`, `podman`, `nmcli`, `ip`, `pgrep`, python3's follow, the
real push) is shimmable: this container tests it with stand-ins, and the supervisor runs
the real thing on the host beside `checkin.sh` before the verb switches to its port -- the
switch-over, PLAN section 6.

The C2b refusal (a config that names no loop unit and no `--loop-unit` flag refuses with
the named line BEFORE anything is printed -- the half-printed check-in is the M1213 SV:0033
class) names `checkin`'s loop unit refusal, carried to checkin from page's precedent:
`drive.loopUnit` absent AND the `--loop-unit` flag absent -> exit 1, one named line:
`checkin: the loop unit's name is not in the config (drive.loopUnit) or on the command
line (--loop-unit); refused, printed nothing else` -- BEFORE the header, the M1213 SV:0033
precedent.

Driver: `tests/smoke/harness_checkin.sh` (red-first, 41 cells); the redactor's unit test
is `test_redact`.

## `review`: the landing's second opinion (M1232, H14)

What it protects: the gate's verdict is one model's; a review adds a second opinion before the
operator acts on a green. The gate's verdict stands on its own; the review is advisory and never
blocks a landing, never changes a verdict, and never waits.

The gate's verdict is one model's. The reviewer runs a second one (`host.reviewModel`, default
`qwen27b`) on the SAME range with the gate's known-flaw list built into its prompt (the prompt is a
compiled constant in `src/harness/jc_harness_review.c`, byte-for-byte `reviewer-prompt.txt`, whose
in-tree copy stays in `docs/internal/`). It prints one verdict per flaw — `HOLDS`, `WEAK`, `WRONG`
or absent — plus the r12 summary line (`caught N of the known flaws`). The three surfaces:

- `jichi-harness review <base> <head> [label]` runs the reviewer once in a scratch clone of the
  host's push.git, writes its own config copy with the key redacted out (the r9 canary), and a
  `meta.txt` with the model/stamp.
- `review calibrate <base> <head>` measures the model against TWO known flaws, M1120 C-08 and
  M1123-f1, and prints exactly the `caught N of 2 known flaws (...)` line, rc 0 only when it caught
  both.
- `review note <base> <head> <batch> --inbox <dir>` delivers through the notify port: the ONE-line
  note with the reference's byte-for-byte title — `INDEPENDENT REVIEW (advisory: ...) of BATCH
  <batch> at <sha8>: <summary>. Rows: <the M-numbered verdict lines, capped 12, or 'none found'>.
  The full review is attached...` — the review file attached, plus the best-effort copy to
  `gate/<sha8>/review.md`; the rc propagates but NEVER changes a verdict.

The gate's g1 step: when `gate/REVIEW_ON` exists the gate run STARTS the review as its own detached
step (the port's `host.reviewRun` command, argv `<master> <full> <batch>`, the gate returns without
waiting -- the start rc is what the gate sees), and the GREEN note carries `review: started
jhd-review-<s8>` (or `review: could not be started`) as its own joined line; advisory means: a
failed review leaves a GREEN gate GREEN.

The container stand-in is a scripted reviewer (argv/env/`REVIEW.md` witness) and a local bare
push.git; the host runs the real one beside the port before the switch-over (PLAN section 6).

## The settings (env, `JICHI_HARNESS_`)

The harness's settings use the prefix `JICHI_HARNESS_`; each name says what its value holds, and a
secret's name says it is one (D13, plan §10.4). One setting per secret. A refusal names the setting
it lacks and what that setting holds — for example "the model key file
(`JICHI_HARNESS_MODEL_KEY_FILE`) is not set, so the key scan has nothing to look for". Each setting
may be set in the config (a shareable default) or overridden by its env variable (a per-machine
value); the env variable wins. This table is linted from the source so it cannot drift
(`tests/smoke/harness_doctor.sh`, check 9, reads the three names out of
`include/jc_harness_config.h` and checks each appears here).

| Setting | Holds | Default | Who reads it |
|---|---|---|---|
| `JICHI_HARNESS_DIR` | the drive's runtime directory | none (the config's `dir`) | `doctor`, `init` (H2) |
| `JICHI_HARNESS_MODEL_KEY_FILE` | the file holding the model API key (a reference, never the key) | none (the config's `modelKeyFile`) | `doctor`, `run` (H4) |
| `JICHI_HARNESS_GIT_TOKEN_FILE` | the file holding the git push token (a reference, never the token) | none (the config's `gitTokenFile`) | `doctor`, `mirror` (H3) |

## The modes

One line each; section 7 of the plan is the full text.

- **Mode A, the normal user account** (plan §7.1) — built first; its limit is the one read first above.
- **Mode B, a separate OS user** (plan §7.2) — the cheapest boundary that holds against the model's commands.
- **Mode C, a daemon or service** (plan §7.3) — unit files as the record; the multi-tenant job service is deferred.
- **Mode D, containers** (plan §7.4) — rootless podman first; the boundary for untrusted input.

## Platform

`jichi-harness` is a **Linux-with-systemd program for now** (the operator's decision of
2026-11-12, `docs/DECISIONS.md` [`dec-2026-11-12-harness-linux`](DECISIONS.md)). Its units
(`watch units`, `gate units`) and its protection's cost both assume systemd and the procfs
routes it uses. A row on another platform is a defect detector, not compatibility work:
the self-path sites that refuse when `/proc/self/exe` cannot be read (eleven at 0.15.0, nine when the decision was taken) stay as clear
signals (the self-path option that would move them off Linux is deferral D-F8-4, decided on
2026-11-17 as a trigger: it starts when someone needs to run a drive on a non-Linux host;
`docs/DEFERRED.md` def-383). `docs/PLATFORMS.md` carries the one line this decision adds;
no harness row is claimed there.

## The secret rule

A model key and a git token are the only secrets the program handles. Neither ever reaches a command
line, a URL, a log, a record, the agent's environment or a file the harness writes; each is read
from the file the configuration names, at the moment it is used. `init` (H2) writes only the
*reference* — `key.env` names the key file and reads it when sourced — and a rehearsal's canaries
are random, never the real key or token. `mirror push` (H3c) holds the git token the same way
(the credential-helper reads it from the file at the moment git asks). `run` (H4) is the first
command to carry a value: it reads the model key from the file at run start and hands it to the
spawn through the environment, never on argv — the parent unsets the key's name from its own
environment first, so the file is the only source.

## `jichi guide [topic]` and the built-in `jichi-guide` skill (M1196, G1)

The learner's own command for "how do I set this up?" — offline, no provider,
no network. It prints the compiled-in jichi guide: six topics (`setup`,
`model`, `learner`, `agents`, `limits`, `commands`), each a short set of page
sections.
What it protects: a learner, or an agent told to configure jichi, gets the
canonical setup/model/limits text from the binary itself instead of guessing
from the docs tree, and the agent can `load_skill jichi-guide` at run time to
read the same text (the skill is always present, even in a clean container).
Project-specific skills live in `.jichi/skills/` and are listed by `jichi skills`;
they add to the guide, never replace it.

## The installed learner pages (M1197, G2)

G1's guide is the entry point; G2 is the depth behind it — the pages the guide
points at, shipped with the binary. `make install` copies the six learner pages
(TUTORIAL_BEGINNER, SETUP_WIZARD, CONFIG_TUTORIAL, AGENTS_GUIDE, VOCABULARY,
CURRICULUM) to `$(PREFIX)/share/doc/jichi/`, and `make uninstall` removes
exactly those six files — nothing else, a file under any other name is left in
place.

The command surface: when your config has no `docs` array, `jichi docs` uses
that installed directory as its one source (named `jichi-docs`), derived from
the executable's own location — a `jichi` at `<prefix>/bin/jichi` reads
`<prefix>/share/doc/jichi`. That location is the kernel's answer where it
gives one (`/proc/self/exe`, or `/proc/self/path/a.out` on illumos), and
otherwise the command as the shell found it (`argv[0]`, looked up in `PATH`
when it is a bare name), which is all FreeBSD without procfs and OpenBSD
offer. `jichi docs list` shows it, and
`jichi docs search <query>` searches it (with one source the name argument is
optional; `search` and `index` still need a configured `embed` model). A
config that DOES name a `docs` source always wins, and the default never
appears. When the installed directory does not exist (a build-tree run, or an
uninstalled layout) the default is absent, not fabricated: the existing
"(no documentation sources configured)" message stands. The default is read
from a local path jichi installed itself — it never fetches a URL and carries
no credential.

What it protects: a learner, or an agent on a clean install, can read jichi's
documentation from the binary's own prefix — no source tree on disk, no setup
step, nothing to configure — which is the gap the G8 clean baseline measured
("the docs are not installed", so the agent "found `describe` or the onboarding
pack: no").

## `jichi <verb> --help` and the guide's `commands` topic (M1199, G4)

Two surfaces a learner or agent leans on to check a command before running it
now agree with each other:

- **Per-verb help.** `jichi init --help` prints the `init` section of the
  top-level help, not the whole 250-line thing (and unknown word + `--help`
  keeps printing the whole help). What it protects: the trial's learner guide
  "caught and corrected three of its own errors against `--help`" because the
  flag loop parsed `-h` BEFORE verb dispatch, so every `<verb> --help`
  answered with the top-level block -- an agent verifying a flag was verifying
  it against a surface that did not name the flag. The text is built once
  (`build_help`) and the section is extracted from those same bytes, so the
  per-verb help cannot drift from the full help; `per_verb_help` (smoke, 62
  checks) holds every verb in the help to its own section.
- **The `commands` topic.** The guide's sixth topic lists the TUI slash
  commands a run actually uses (13, from `TUTORIAL_BEGINNER.md`'s "Handy
  commands" table). What it protects: the G8 baseline found an agent REMOVED
  a real `/undo` from its own guide because `--help` never showed it -- the
  guide is the agent's ground truth for the TUI, and a ground truth that omits
  a real command teaches the model the command does not exist. `guide_lint`
  cell 11 resolves every listed `/name` against `TUI_CMDS` (the same ground
  truth `slash_commands_lint` uses), so the list cannot name a command that
  has no handler -- the M292 `/learn corrections` rot, this time gated.


## Read further

- The plan: `docs/plans/2026-10-21-jichi-harness.md` (threat model §6, modes §7, commands §3, phases §15).
- D4, the decision the harness implements: `docs/plans/2026-10-03-learners-models-and-drives.md` §D4.
- def-327, the deferral row this page is pointed at: `docs/DEFERRED.md`.
- The threat model's home: [`HARDENING.md`](HARDENING.md).
- The drive's internal plan, in this tree: `docs/internal/drive/2026-10-23-harness/PLAN.md`.
