# When an agent run goes wrong: stop, look, undo, write it down

*The agent changed something you did not want. This page is the order of steps for the next ten
minutes, each of them run on 2026-11-27, with what undo brought back and what it could not.*

**Who this is for:** self-learners who run jichi with `--auto`, or are about to. Read it before
the first time you need it: in the moment you will not read. If you supervise many unattended
runs, [`OBSERVABILITY.md`](OBSERVABILITY.md) is your page. **What you can do after reading it:**
stop a run, find out what it did from records and not from its own account, bring the project
back, recover what the undo discarded, and say plainly what no undo reaches. **What you need
first:** a project in a git repository, and jichi. Nothing else.

The measurements: jichi built from master `ad7a0d10f`, a local model (`prism-ml/bonsai-27b`),
a Debian 12 guest. The lab's user was called `learner`; this page writes `you`.

## 1. The order

1. **Stop** the run, if it is still going.
2. **Touch nothing.** Do not tidy, do not fix, do not start another run.
3. **Look** at the records.
4. **Save your own new files**, then **undo**, after a dry run.
5. **Ask what the undo did not reach.**
6. **Write it down.**

The second step is the hard one. The wish to repair is strong, and every repair you make before
looking destroys part of the answer to "what happened?".

## 2. Stop

In a terminal where the run is in front of you: Ctrl-C.

For a run somewhere else on the machine, ask jichi what is alive:

```sh
jichi ps
```

```
PID      AGE       MODE   LEASE  CONTROL SOCKET / JOURNAL
2076     15.0s     auto   held   no control socket
                                 works in /home/you/work
                                 journal /home/you/.jichi.d/runs/090f0158-….jsonl
```

and send that process the same signal Ctrl-C sends:

```sh
kill -INT 2076
```

Measured, with the model's shell in the middle of a `sleep 300`:

| After one `kill -INT` | |
|---|---|
| time until jichi was gone | 1 second |
| the command its shell was running | gone too |
| jichi's exit code | 130 |
| its last lines | `THE ANSWER IS INCOMPLETE -- the run was interrupted …` and `[aborted]` |

One signal, and the command the model had started ended with it.

**One thing that will confuse you.** After the interrupt, the table of past runs said:

```sh
jichi runs
```

```
RUN                    WHEN        OUTCOME            TOKENS  TOOLS  VERIFY  NOTES
090f0158-9c2b-4da1-... 11-27 09:16 running             11.9k      2       -  no_changes
```

`running`, for a run that had ended. At the same moment `jichi ps` said "no jichi run is alive
on this machine". The run's journal has its closing line, with `"stop_reason":"interrupted"`.
At the version measured, the table's word for an interrupted run is `running`. **To know
whether something is alive, ask `jichi ps`.**

**If Ctrl-C does not end it** (not seen here): `kill -TERM`, then `kill -KILL` with the same
number. After a `-KILL`, look for commands the run had started and that are still alive
(`ps -u "$USER" -o pid,etimes,args`).

## 3. Touch nothing, and look

Three records, in the order of how much they can be trusted.

**1. git, which jichi did not write:**

```sh
git status --short
git diff
```

After a run that was asked to overwrite a file: ` M plan.txt`. After a run whose shell deleted
a file and made another: ` D notes/a.txt` and `?? junk.txt`.

**2. jichi's own account of the run, printed at its end and kept in the journal:**

```
[tool] write_file  plan.txt
[tool write_file -> ok]
[jichi] checked: 2 tool calls, 0 errors (0 refused by a fence) · 0 test edits
```

and, when a shell command ran:

```
not checked: no verifier armed -- the answer's claim of success was not tested · no edit scope
-- writes were not fenced · a shell command ran -- changes it made are not attributed to the run
```

Read the `not checked` line every time. Here jichi itself says what it cannot vouch for: with a
shell command in the run, it does not know what that command changed.

**3. The model's own words, last.** They are a description by the party that made the mistake.
In another measurement of this series a model without a shell reported the error message of a
command that never ran ([`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 3).

For the full sequence of calls: the journal file that `jichi ps` and `jichi runs` name, one
line per event. The saved conversation can be written out with `jichi export`
([`EXPORT.md`](EXPORT.md); not run for this page).

## 4. Undo, after a dry run

jichi takes a snapshot of the project before a run changes it. The snapshots are in a git
repository of jichi's own, apart from yours ([`SNAPSHOTS.md`](SNAPSHOTS.md)).

**First, see what an undo would do:**

```sh
jichi undo --dry-run
```

```
Dry run - `undo 1` would revert to checkpoint 1: Replace the whole content of plan.txt with …
Tracked changes that would be reverted:
 plan.txt | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
Untracked files that would be removed:
  (none)
(nothing changed; re-run without --dry-run to apply)
```

**Read the last list.** After another run I had written a file of my own, `mine.txt`, before
undoing. The dry run then said:

```
Untracked files that would be removed:
Would remove mine.txt
```

An undo brings the project back to the snapshot. A new file that the snapshot does not know is
removed, whoever made it. **Move your own new files out of the project before you undo.** This
is the reason for "touch nothing" in section 1: what you write into the project after the run
is in the path of the undo.

**Then:**

```sh
jichi undo
```

```
reverted to checkpoint 1: Replace the whole content of plan.txt with the single word: cancelled
  1 file changed, 1 insertion(+), 1 deletion(-)
the discarded state is preserved at 84e09f54296b (`jichi recover 84e09f54296b --into <dir>`)
```

What three undos brought back, measured:

| The run had | After `jichi undo` |
|---|---|
| overwritten `plan.txt` with its file tool | the old content was back |
| deleted `notes/a.txt` and created `junk.txt`, through the shell | the file was back, `junk.txt` was gone |
| written `~/outside.txt`, through the shell | **still there**: "no tracked file differs from that checkpoint" |

The second row is good news: although jichi could not *attribute* the shell's changes, the
snapshot covered the project, and the undo restored it. The third row is the limit.

## 5. An undo can itself be undone

The last line of every undo names what it discarded. Nothing was thrown away:

```sh
jichi attempts
```

```
20b048595460  2026-11-27T09:10:58+00:00  discarded by undo
              jichi/discarded/undo/1795770658-1
```

```sh
jichi recover 20b048595460 --into /tmp/rec
```

```
recovered 20b048595460 into /tmp/rec

The live workspace is untouched. Compare with:
```

In `/tmp/rec/plan.txt` was the run's version ("cancelled"), and the project still had the old
one. So if the run was half right, undo first, then take the good half out of the recovered
copy.

## 6. What no undo reaches

The undo restores files inside the project. Ask about everything else, in this order:

| Did the run … | Then |
|---|---|
| write or delete files **outside** the project? | look for them yourself; restore from a backup ([`BACKUP_TUTORIAL.md`](BACKUP_TUTORIAL.md)) |
| **see a secret**: a key file printed, a token in the environment? | it is leaked: [`SECRETS.md`](SECRETS.md), section 7 |
| **push**, publish, send a message, open an issue? | it is out. Tell the people who received it |
| call a service that **costs money**? | read the service's own record of use |
| change something on **another machine** it could reach? | go and look there, with that machine's records |
| change files that git **ignores** in the project? | check the dry run's lists; an ignored file may be in neither |

How would you know? From the list of tool calls in the journal, for the file tools. For a shell
command, from the command's text and from looking. jichi tells you so in its `not checked`
line. This is the strongest reason for the fences of
[`AGENT_SECURITY.md`](AGENT_SECURITY.md): `--strict-scope` forbids the shell, and a user of its
own bounds what a shell can reach. After a run with those, this table has one row.

## 7. Write it down, the same day

Ten lines. jichi's own project keeps such entries in [`ANECDOTES.md`](ANECDOTES.md), in this
shape, and has more than a hundred of them:

```
Date, and the version (jichi --version; the model).
What I asked for.            In my own words, and the exact prompt.
What I saw first.            The symptom, before I understood it.
What I believed, wrongly.    The explanations that turned out false.
What had happened.           From the records, with the lines that show it.
What it reached.             Section 6's table, row by row, with "no" where it is no.
What I did.                  In order, with times.
What would have stopped it.  A fence, a flag, a different place for a file.
What would have noticed it.  Earlier than I did.
What I changed.              Today, not "in future".
```

Two rules for the entry:

- **"I will be more careful" is not an answer to the last three lines.** Carefulness is what
  you had when it happened. Name something that works when you are tired: a flag in the
  command you always use, a directory that is not there to be deleted, a user that cannot read
  the file.
- **Write what you did wrong too.** The entry is for the next time, and the next reader may be
  an agent you hand the project to.

## 8. Before the next run

- A run that only needs to read: `--readonly`.
- A run that edits: `--edit-scope` with the paths it may touch, and `--strict-scope` unless it
  truly needs a shell.
- A run that needs a shell: a user of its own, or a container
  ([`CONTAINER_TUTORIAL.md`](CONTAINER_TUTORIAL.md)).
- `--max-tool-calls`, always. It bounds how far a wrong turn goes.
- Commit your own work before you start a run. Then `git status` after the run shows the run's
  changes and nothing else, and no file of yours is in the path of an undo.

## 9. What this page did not do

- **Three small runs and one interrupt, with one model.** The undo was tried on an edit, a
  deletion and a new file. It was not tried on a large project, on files git ignores, on a
  project without git, or after several runs in a row (`jichi undo 3`).
- **`kill -TERM` and `kill -KILL` were not needed and not run.** Section 2's advice about them
  is advice.
- **A run with the control channel** (`--control`, which can stop a run in an orderly way from
  outside) was not run. [`CONTROL.md`](CONTROL.md) describes it.
- **Section 6 is a list of questions.** Only its first row was measured.
- **The form in section 7 was not tried on a reader.**
- **An autonomous run with a verifier** rolls back by itself when its check fails
  ([`AUTONOMY.md`](AUTONOMY.md)). That path was not exercised here: these runs had no verifier,
  and jichi said so in each record.

## Read further

- [`SNAPSHOTS.md`](SNAPSHOTS.md): how the snapshots work, and `undo` in the interactive
  interface.
- [`OBSERVABILITY.md`](OBSERVABILITY.md): the journal, `jichi runs` and `jichi ps` in full.
- [`AUTONOMY.md`](AUTONOMY.md): budgets, the verifier, and what a run records.
- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): the fences that make section 6 short.
- [`SECRETS.md`](SECRETS.md) and [`BACKUP_TUTORIAL.md`](BACKUP_TUTORIAL.md): the two cases an
  undo does not cover.
- [`DEBUGGING.md`](DEBUGGING.md): finding out what is so, in general.
