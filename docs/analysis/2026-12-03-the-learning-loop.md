# The learning loop: what it is, where it falls short, and how to mend it

*2026-12-03. Written for self-learners, junior developers and agents by the supervisor of the harness-port drive, at
the operator's request ("document this honestly, and thoroughly"). Every claim about the code is checked on master
`d839b39aa`. Every claim about use was measured on that day. Section 9 lists what was not checked. The story of how
this was found is ANECDOTES 134.*

## In three sentences

jichi is named for self-government (自治, *jichi*), and its learning loop is the part that should make that true: it
turns the record of what its agents did into lessons the agent reads in every later session. The loop works, and it is
documented in depth in [LEARNING.md](../LEARNING.md). But it is off by default, needs a person to run three commands
and review a draft, is not used by the project's own drives, and the places a newcomer looks first (`/help`, `jichi
guide commands`) do not say what it is or that it is for the agent, not for the person.

## 1. Who learns

The word "learn" in jichi means **the agent learns**, not the person at the keyboard. The loop reads what jichi's
agents did in one project and writes notes that later agents in that project read. A person reviews; the person is
not taught.

This matters because a self-learner reads `/learn` as "help me learn". On 2026-12-03 the operator ran `/learn` in a
project and expected feedback on their own work. What came back was a draft of notes for the agent.

## 2. The parts

| Step | Command | Model? | What it does | Where in the source |
|---|---|---|---|---|
| 1. evidence | `jichi learn analyze` (or `/learn analyze` in the TUI) | no | reads the project's telemetry and recent sessions; lists recurring problems: failing tools, stalling models, files edited three or more times in one session, verify failures, budget rollbacks | `src/util/jc_insights.c` |
| 2. draft | `/learn` (or `jichi -p "/learn" < /dev/null`) | **yes** | a read-only "mentor" agent reads step 1's list, the glossary and `.jichi/memory.md`, investigates the code, and writes proposed lessons to `.jichi/lessons.draft.md` | `.jichi/commands/learn.md`, `.jichi/agents/mentor.md` (both written by `jichi init`) |
| 3. review | your editor | no | a person reads the draft, keeps what is right, deletes the rest | none |
| 4. apply | `jichi learn apply` (or `/learn apply`) | no | commits the draft: notes to `.jichi/memory.md`, skills to `.jichi/skills/`, checks to `.jichi/constraints.md`, corrections remove or replace notes | `src/util/jc_learn.c` |
| 4b. retract only | `jichi learn corrections` (or `/learn corrections`) | no | commits only the draft's `## Corrections` section | the same, with a section mask |
| auto | `learnOnStop` (config) or `--learn-on-stop` | yes | runs step 2 once after a **completed** `--auto` run; still only drafts | `src/main.c:2574` (`learn_on_stop`) |

Only step 2 uses a model. Steps 1 and 4 are deterministic, offline, and tested. That split is deliberate:
[LEARNING.md](../LEARNING.md#why-propose-only--manual) says "Lessons shape every future turn, so a bad one is costly".

## 3. One cycle, measured

On 2026-12-03 the operator ran `/learn` in one of their own projects. jichi did this:

1. **Step 1 ran inside the command** and found 13 recurring problems, all redo loops. One file had been edited 14
   times in one session, another 8, another 7. It also printed a warning about an old checkpoint store.
2. **The mentor read that list, the glossary and the 2,486-byte `.jichi/memory.md`,** looked at the code, and wrote
   lessons such as which option one of the project's scripts must be run with first, and why.
3. **The draft was saved** to `.jichi/lessons.draft.md`: 4,020 bytes, at 18:23:22.
4. **Nothing else happened.** No note reached `memory.md`, because nobody ran `learn apply`.

The same day, a fresh scratch project (`jichi init`, one source file, the project not trusted) showed what happens
with no evidence. The command's shell line that runs step 1 was refused ("the project is not trusted"), and the model
was called anyway. It spent 54 seconds concluding "run `jichi trust`". A missing `memory.md` was reported as "file
outside the workspace", which is wrong: the file was inside the workspace and did not exist
(`src/command/jc_command.c:349-389`). Card SV:1311 asks the drive to fix both messages.

## 4. Which model learns

Nothing configures it specifically.

- `/learn` runs the mentor agent. Its file `.jichi/agents/mentor.md` carries the line
  `# model: strong   # synthesis over logs rewards the stronger tier`, **commented out**.
- The command file `.jichi/commands/learn.md` may carry a `model:` line (honoured at `src/main.c:2610` for
  learn-on-stop and `:3769` headless). The scaffold does not write one.
- So the mentor uses **whatever model the session is using**. With the operator's default config that is the first
  model with the `chat` role.
- `doctor` does not say which model the mentor will use.

## 5. What can be configured

| Setting | Where | Default | Effect |
|---|---|---|---|
| `learnOnStop` | config | off (`src/config/jc_config.c:1567`, "opt-in (M71)") | draft after a completed `--auto` run |
| `--learn-on-stop`, `--no-learn-on-stop` | command line | none | the same for one run |
| `model:`, `agent:`, `output:`, `language:` | `.jichi/commands/learn.md` | agent `mentor`, output `.jichi/lessons.draft.md` | which agent and model draft, and where |
| `model:`, `tools:`, `readonly:` | `.jichi/agents/mentor.md` | read-only, five reading tools, model commented out | what the mentor may do |
| the memory budget | **none** | 8 KB, compiled in | section 6 |

There is no setting that applies lessons without a person.

## 6. Memory, and its 8 KB cap

**What memory is.** `.jichi/memory.md` is a markdown list of notes. jichi loads it at startup and puts it into the
system prompt of every session in that project, under "# Remembered notes" (`src/chat/jc_sysmsg.c:780-797`). The
agent adds to it with the `remember` tool; `learn apply` adds to it too.

**The cap.** `#define JC_MEMORY_MAX (8 * 1024)` (`include/jc_memory.h:26`). It cannot be configured. No comment, page
or record says where 8 KB came from. The project's own rule for a default limit is that it names its source or says
`unmeasured` (CLAUDE.md rule 14; `docs/LIMITS.md`); this one does neither.

**What happens above it.** jichi keeps the **last** 8 KB and drops the beginning (`src/chat/jc_memory.c:176-208`).
The file on disk is not changed. A file written in order of importance therefore loses its most important notes
first. The warning says so: "The KEPT part is the tail, so notes at the TOP fall out first".

**Who is told.** Five places, and they reach different readers:

| Where | Reader | What it says |
|---|---|---|
| the system prompt | the model | "This memory block is truncated … the OLDEST notes are not here (dropped: …)" (`jc_sysmsg.c:788`) |
| the `remember` tool's result | the model | "WARNING: memory.md now exceeds the 8 KB injection budget" (`src/tools/jc_tool_remember.c:65`) |
| standard error, once at load | a person who reads it | `[jichi warn] memory: .jichi/memory.md is 9 KB; only the most recent 8 KB is loaded …` (`jc_memory.c:193`) |
| `jichi doctor` | a person who runs it | ".jichi/memory.md exceeds the injection budget" (`src/main.c:16904-16915`) |
| `jichi learn analyze` | a person who runs it | "Memory: N of 8192 bytes injected (P%)" (`src/util/jc_learn.c:540`; LEARNING.md) |

Not checked: whether the TUI's screen leaves the standard-error line visible.

## 7. What the project's own drive does with it

Measured on 2026-12-03 in the harness-port drive (a jichi lead on a local model, building jichi):

- The drive's config does not set `learnOnStop`, and the lead's prompt never mentions `/learn`. The team's tree has
  no `lessons.draft.md`. **The loop has not run in this drive.**
- The team keeps a `.jichi/memory.md` of **10,211 bytes**, over the 8 KB cap. How it is written was not checked.
- The lead's run log (`runs/0175/stderr.log`) holds the warning once: "memory.md is 9 KB; only the most recent 8 KB is
  loaded … (dropped: - M1159 T-A (G-cells, red first): the gc fixture)". About 2 KB of the drive's oldest notes do not
  reach the lead's model.
- **No person was told.** The harness writes `stderr.log` (`src/harness/jc_harness_run.c`); no host script reads it.
  The supervisor's check-in, the gate and the pager do not mention it. Nobody runs `doctor` on the team's workspace.
  The model was told, by its system prompt, and could do nothing about it within its task.

## 8. Where it falls short

1. **The name points the wrong way for a newcomer.** `/learn` teaches the agent. Nothing near the command says so.
2. **The short descriptions are too short.** `/help` shows the scaffold's "Mine recent logs for recurring problems and
   draft lessons." `jichi guide commands` shows "The lesson loop: `analyze` mines the logs, `apply` commits the draft."
   Neither says who learns, that step 2 uses a model, that a person must review, or which command comes next.
   [LEARNING.md](../LEARNING.md) does say all of it, in depth (its "Surfaces at a glance" table lists every step on
   both surfaces), but a reader has to know to open it.
3. **It is off and manual.** The default is off, and even on, it only drafts. A loop that needs three commands and a
   review every time is used rarely. Measured: not at all in the project's own drive.
4. **The model is not chosen.** The mentor's model line is a comment; the mentor uses the session's model.
5. **The cap is unmeasured, fixed, and drops the wrong end** for a file ordered by importance.
6. **The warning reaches the model but not the people.** In a drive it lands in a log nobody reads.
7. **A small inconsistency in the page.** LEARNING.md says "the five headings" and "the five section headings" in two
   places, while its own format block, the mentor's prompt ("these six level-2 headings") and the parser use six.

## 9. How to mend it

Each item names the alternative it rejects. None is decided; the operator decides.

1. **Say it where readers look.** One line in `/help` and in the guide: *jichi's own lesson loop (it teaches the agent,
   not you): analyze, draft (uses a model), review, apply.* LEARNING.md opens with the table of section 2, including
   the model column. *Rejected:* leaving it to LEARNING.md, which is thorough and unread by a newcomer. Card SV:1311
   (A3) already asks for part of this.
2. **A model for learning.** A model role or setting for the mentor, reported by `doctor`. *Rejected:* the commented
   line, which only someone reading the agent file finds.
3. **A measured, configurable budget.** Size it from the model's context length, record it in `docs/LIMITS.md`, and
   allow keeping notes by marked importance rather than by recency. *Rejected:* keeping 8 KB fixed, which has no
   source and drops the top.
4. **Tell the people.** A notice in the TUI; a telemetry event with its reader; in drives, a line in the check-in and
   a note to the lead. *Rejected:* a log line only, as measured in section 7.
5. **A cycle an agent can run.** One command (for example `jichi learn cycle`) that does steps 1, 2 and 4 under a
   policy: `propose` (today), `apply-measured` (apply only notes marked `[warrant: measured]` whose evidence names a run
   or a test; leave the rest in the draft for a person), or `apply-all`. Every cycle is recorded, and `jichi learn
   undo` reverts one. It keeps memory under the budget by applying corrections first. Lessons drawn from text the
   agent read from outside the project are never applied automatically, because a lesson enters every later prompt
   (the prompt-injection analysis of 2026-10-27). *Rejected:* full automation without a record and an undo, and
   keeping the loop manual, which section 7 shows is not used.
6. **The drive uses it.** A cycle at the end of each run under `apply-measured`; the supervisor reviews what stays in
   the draft. And now, by hand: prune the drive's `memory.md` under the budget.
7. **Self-knowledge on request.** `jichi learn status`: what was learned, when, from which evidence, and what was
   dropped by the budget.

With 5 to 7, the name holds in a bounded form: jichi governs its own learning, and a person can see and undo every
step.

## 10. Not checked

- Whether the TUI shows the load-time warning.
- How the drive's `.jichi/memory.md` is written (the `remember` tool, or commits by hand).
- Whether the operator's project has its own model configuration; section 4 assumes the default.
- Any model's quality as a mentor. LEARNING.md cites one measurement (`analysis/2026-08-27-the-language-of-lessons.md`
  §8); none was made for this page.
