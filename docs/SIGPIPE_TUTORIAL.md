# Tutorial: a broken pipe, and a measurement that measured nothing

*What happens to `producer | head -n 1` when the signal that normally ends the producer is
switched off; why a shell cannot switch it back on; and how a measurement of exactly that came
back clean twice because one harmless-looking word in the command had undone its condition.
Every command on this page was run on 2026-12-03, and the mistake in section 6 is told as it
happened.*

**Who this is for:** self-learners who write shell tests or run them under a service manager, a
scheduler or an agent; and agents that take measurements. **What you can do after reading it:**
say why a pipeline that is silent in your terminal prints `Broken pipe` in a nightly job; read
from the system, not from your command line, whether a process ignores a signal; and check a
measurement "under a condition" so that a clean result means something. **What you need
first:** a shell, and the habit of reading [`TESTING_RUNBOOK.md`](TESTING_RUNBOOK.md) step 2,
"Prove the instrument can fail". This page is one long example of that step.

| Section | You learn |
|---|---|
| [1](#1-the-short-version) | the whole story in ten lines |
| [2](#2-when-the-reader-leaves-first) | what a pipe does when the reader leaves first |
| [3](#3-the-same-pipeline-with-the-signal-ignored) | what changes when SIGPIPE is ignored, and who ignores it |
| [4](#4-a-shell-cannot-take-it-back) | why no shell script can repair it, and what can |
| [5](#5-where-jichi-met-it) | the two places jichi met it: the program, then its tests |
| [6](#6-the-measurement-that-measured-nothing) | a measurement that was clean because it was empty |
| [7](#7-the-measurement-done-again) | the same measurement with its condition in place |
| [8](#8-what-to-take-from-it) | six rules, each tied to the moment it applies |
| [9](#9-for-an-agent) | the same rules as a checklist for an agent |
| [10](#10-exercises) | five things to try |

---

## 1. The short version

- A producer that writes into a pipe whose reader has gone is ended by a signal, SIGPIPE. That
  is why `yes | head -n 1` stops. It is silent and it is what you want.
- A process can **ignore** SIGPIPE. Then the same write fails with an error instead, and the
  producer says so: `Broken pipe`, `I/O error`.
- An ignored signal is **inherited**. Every program started by an ignoring process ignores it
  too, across any number of shells.
- A non-interactive shell **cannot undo** that. Only a program that is not a shell can.
- systemd starts services with SIGPIPE ignored unless told otherwise. So a test tier that is
  silent in a terminal can print errors, or fail, in a nightly unit.
- To see how much of jichi's test tier is affected, I ran the tier "under a parent that
  ignores SIGPIPE". It came back clean. I reported that.
- The run had not been under that condition at all. I had put `nice -n 19` in front of it,
  and the `nice` on this machine switches SIGPIPE back on.
- I found out because the result was **too clean**, and I then did what should have come
  first: I made the instrument fire on purpose, and it did not.
- The rule: **a measurement under a condition is checked from inside the thing measured,**
  never from the command that was meant to set the condition.

## 2. When the reader leaves first

```sh
sh -c 'yes | head -n 1; echo "exit of the pipeline: $?"'
```

```
y
exit of the pipeline: 0
```

`yes` writes `y` forever. `head -n 1` reads one line and exits. The next time `yes` writes,
there is no reader, and the kernel sends it SIGPIPE, signal 13, whose default action is to end
the process. Nothing is printed. A shell reports a pipeline's status as that of its last
command, so you see 0. `bash` can show each part:

```sh
bash -c 'yes | head -n 1 > /dev/null; echo "yes: ${PIPESTATUS[0]}  head: ${PIPESTATUS[1]}"'
```

```
yes: 141  head: 0
```

141 is 128 + 13: ended by signal 13. This is the design working. A producer whose output
nobody will read should stop, and it should not have to check every write to find that out.

## 3. The same pipeline with the signal ignored

`trap '' PIPE` tells a shell to ignore SIGPIPE. Run the same pipeline under it:

```sh
sh -c 'trap "" PIPE; yes | head -n 1; echo "exit of the pipeline: $?"'
```

```
y
yes: standard output: Broken pipe
exit of the pipeline: 0
```

Now no signal ends `yes`. Its write fails with the error EPIPE, it reports the error on
standard error, and it exits with status 1. The pipeline's status is still 0, because `head`
was last and `head` was fine. So **a script that looks only at exit codes sees no difference,
and a script (or a person) that reads standard error sees an error.**

A shell's own `printf` does the same. This is the form that started the story:

```sh
sh -c 'trap "" PIPE; big=$(seq 1 200000); printf "%s\n" "$big" | head -n 1'
```

```
1
sh: 1: printf: printf: I/O error
```

`sh` here is `dash`. `bash` words it differently (`printf: write error: Broken pipe`).

**It needs a producer that is still writing.** The same line with three short words is silent:

```sh
sh -c 'trap "" PIPE; printf "%s\n" a b c | head -n 1'
```

```
a
```

A pipe holds 65,536 bytes by default on Linux (`pipe(7)`). A producer that has written everything into
that buffer and finished before the reader leaves never learns that the reader left. The
200,000 numbers above are 1,288,895 bytes, so `printf` is still writing when `head` exits.
This is why the fault shows in one test out of hundreds and only on some days: it needs a
large enough output and a reader that leaves early.

**The condition is inherited.** From `signal(7)`, as installed on this machine:

> A child created via fork(2) inherits a copy of its parent's signal dispositions. During an
> execve(2), the dispositions of handled signals are reset to the default; the dispositions of
> ignored signals are left unchanged.

So "ignored" travels down through every shell and every program a process starts, until some
program changes it on purpose.

**You can read it.** Linux shows each process's ignored signals as a bit mask. Bit 12 (counting
from 0) is signal 13, which is `1000` in the hexadecimal the kernel prints:

```sh
sh -c 'grep SigIgn /proc/self/status'
sh -c 'trap "" PIPE; grep SigIgn /proc/self/status'
```

```
SigIgn:	0000000000000000
SigIgn:	0000000000001000
```

Other bits may be set on your system (job-control signals, for one). Look at the fourth digit
from the right: `1`, `3`, `5`, `7`, `9`, `b`, `d` or `f` there means SIGPIPE is ignored.

**Who ignores SIGPIPE.** More than you would guess:

- **systemd, for every service, by default.** `systemd.exec(5)`, as installed here:
  "`IgnoreSIGPIPE=` Takes a boolean argument. If true, SIGPIPE is ignored in the executed
  process. Defaults to true since SIGPIPE is generally only useful in shell pipelines."
  A nightly job in a unit therefore runs its shell scripts with the signal ignored.
- **Programs that talk to sockets,** because a peer that hangs up would otherwise end them.
  jichi is one (section 5). Python is another: `python3 -c 'import signal;
  print(signal.getsignal(signal.SIGPIPE))'` prints `1`, which is "ignore".
- **Anything started by one of those,** unless the starter resets it first.

## 4. A shell cannot take it back

It would be convenient to write `trap - PIPE` at the top of a test and be done. It does not
work, by rule. From `bash(1)`, as installed here:

> When the shell is not interactive, signals ignored upon entry to the shell cannot be trapped
> or reset.

Measured, in `dash` and in `bash`: an outer shell ignores the signal, an inner one tries to
reset it, and the mask is unchanged.

```sh
sh -c 'trap "" PIPE; sh -c "trap - PIPE; grep SigIgn /proc/self/status"'
bash -c 'trap "" PIPE; bash -c "trap - PIPE; grep SigIgn /proc/self/status"'
```

```
SigIgn:	0000000000001000
SigIgn:	0000000000001000
```

(The shell that set the ignore itself can lift it again. It is the *inherited* ignore that a
script cannot touch.)

**What can take it back** is any program that is not a shell and that sets the signal to its
default before it starts the next one. Measured on this machine, for a child started through
each wrapper while the parent ignores SIGPIPE:

| Started through | uutils coreutils 0.10.0 | GNU coreutils 9.7 |
|---|---|---|
| nothing | ignored | ignored |
| `nice -n 19` | **default** | ignored |
| `nohup` | **default** | ignored |
| `stdbuf -o0` | **default** | ignored |
| `timeout 10` | ignored | ignored |
| `env` | ignored | ignored |
| `env --default-signal=PIPE` | **default** | **default** |

Also measured: `setsid -w`, `ionice -c 3`, `taskset -c 0`, `chrt -o 0` and `script -q -c`
(util-linux 2.41.3) all leave it ignored. A child that Python's `subprocess.run` starts has
the default, although Python itself ignores the signal.

Two things in that table matter for the rest of this page.

- `env --default-signal=PIPE <command>` is a real repair, and both implementations here have
  it. It is an extension, so try it before you rely on it elsewhere; a test tier that must
  also run where it is missing needs a small helper program of its own.
- **The same command name behaves differently on two machines.** This machine's `nice` comes
  from uutils, a reimplementation of the core utilities in Rust (Ubuntu ships it as
  `coreutils-from-uutils`; GNU's is installed beside it as `gnunice`). Three of its tools
  hand SIGPIPE back to their command. GNU's do not. Neither is wrong: nothing promises
  either behaviour. Keep that in mind for section 6.
- **And a machine can change under a job.** The nightly job of section 5 starts its tier
  through `nice -n 19`. On 2026-11-29 a system update on that machine replaced GNU's `nice`
  by this one. The job did not change. Its drivers ran with the signal ignored that night.
  On the two runs since (it runs only when the main branch has moved) they had the default,
  by this mechanism. That was measured afterwards, not on those nights: the machine's keeper
  read the package log and then, in a unit built as the job builds it, the mask with and
  without `nice`. The two later logs hold no broken-pipe line; nobody recorded the mask
  while they ran.

## 5. Where jichi met it

**In the program, first.** jichi ignores SIGPIPE, because it holds network connections. Every command a model ran through jichi therefore inherited the ignored signal, until this
was repaired. The repair is in `src/util/jc_proc.c`: `jc_proc_child_sigreset` sets SIGPIPE to its default in the
child before the command starts. Its comment says: "exec preserves an IGNORED disposition, so a
child inherits jichi's SIGPIPE = SIG_IGN and a pipeline producer stops dying when its consumer
exits." `tests/smoke/posix_utils_lint.sh` check 6 holds every place that starts a program to it.

**In the tests, second.** On 2026-11-29 a nightly run of the smoke tier in a systemd unit, on
another machine, failed in the driver `o2_unit_stage`. Between that driver's check lines stood
two lines of the kind shown in section 3, `printf: printf: I/O error`, from two places of the
form `printf '%s\n' "$big" | head -n 1`. In a terminal nobody had ever seen them. They were
changed to `sed -n 1p`, which reads its input to the end, and the lines went away.

The two lines were not why the driver failed. It failed on two of its own checks, for a
reason that has nothing to do with pipes. They were *found* because someone read a failing
driver's output line by line. That matters for what follows: a broken-pipe line is easy to
take for the cause of whatever fails near it.

*A correction, kept visible.* The first form of this page said here that the driver's four
checks had passed and that it was counted as failed all the same. That came from a message
about the night's record, not from the record, and the message was wrong; the record shows
checks 3 and 4 as `not ok`. The person who wrote the message read the record again and said
so. A report of a record is one step further from the facts than the record. When a page
rests on one, ask for the lines.

That repairs two places. How many are there? Counted in `tests/smoke/*.sh` on the commit of
that week, two ways that agree:

| Form | Files | Lines |
|---|---|---|
| a producer piped into `head -n 1` | 41 | 74 |
| a producer piped into any first-line reader (`head -1`, `head -n 1`, `sed -n 1p`, `sed q`) | 220 | 488 |
| a producer piped into `grep -q`, which also leaves at its first match | 220 | 844 |

About 1,300 lines. A lint that flags each one and allows the harmless ones by name would
allow nearly all of them, and would have to be kept in step with every new test. That is the
wrong tool. The class has **one root**: the tier's drivers inherit an ignored SIGPIPE. So the
plan was to measure how much the tier is affected when it does, and then to repair the root.

## 6. The measurement that measured nothing

**The plan.** Run the whole smoke tier twice on one commit: once as usual, once with SIGPIPE
ignored in the parent. Compare which drivers change their result and which print a
broken-pipe line.

**What I ran** for the second half:

```sh
( trap '' PIPE; JC_SMOKE_KEEP_GOING=1 nice -n 19 sh tests/smoke/run.sh < /dev/null > tier.log 2>&1 )
```

`trap '' PIPE` sets the condition. `nice -n 19` is there out of habit and courtesy: it lowers
the priority of a job of nearly an hour on a shared machine.

**What came back.** 601 of 602 drivers passed. The one failure had nothing to do with pipes:
the binary's build stamp did not match the commit, because I had rewritten commit messages
after building. I rebuilt, the driver passed, and I ran the measurement again, this time
keeping every driver's output so that I could count broken-pipe lines. The two runs, usual
and "ignored", were identical: the same drivers passed, and **not one log out of 602 named a
broken pipe** in either.

**What I said.** After the first run I told the maintainer that under a parent that ignores
SIGPIPE no driver changed its result. That sentence was false. The run had not been under that
condition.

**Why I doubted it.** Not from insight. The second result was *too clean*. The tier has about
1,300 early-closing readers. One of those forms had printed an error on another machine a
week earlier. Zero lines in 602 logs, and two runs equal to the last digit, did not look like
"the tier is robust". It looked like two runs of the same thing.

**What I should have done first, and did then.** I planted the fault: a throwaway driver
holding the exact form that had failed, written so that it always fails and so shows its own
output. Run in a plain shell under `trap '' PIPE`, the form printed `printf: I/O error`. Run
through my measuring command, it printed nothing. So the instrument could not fire. Whatever
the tier had done under it, it had not been tested.

**Finding the cause** took four commands. Read the mask of a child, with one link of the chain
at a time:

```sh
( trap '' PIPE; sh -c 'grep SigIgn /proc/self/status' )
( trap '' PIPE; timeout 10 sh -c 'grep SigIgn /proc/self/status' )
( trap '' PIPE; nice -n 19 sh -c 'grep SigIgn /proc/self/status' )
nice --version
```

The first two showed the bit for SIGPIPE set. The third showed it clear. The fourth said
`nice (uutils coreutils) 0.10.0`. That is the table of section 4: this machine's `nice` gives
SIGPIPE back its default. The word I had added out of courtesy had removed the condition I
was measuring, for every driver, in both runs.

Three things about this mistake are worth more than the mistake.

- **Nothing was broken.** Every tool did what it does. The measurement was wrong because of
  how two correct things were combined.
- **It would have passed review.** The command reads correctly. On a machine with GNU's
  `nice` it *is* correct. It was wrong on this machine, this year.
- **The result was the comfortable one.** "No driver is affected" was what I would have
  liked to find. A measurement that agrees with the hope needs the harder look, and I gave
  it the easier one, twice.

## 7. The measurement, done again

**The command, corrected.** `nice` goes outside the shell that sets the condition, so
nothing stands between the condition and the tier:

```sh
nice -n 19 sh -c 'trap "" PIPE; exec sh tests/smoke/run.sh' < /dev/null > tier.log 2>&1
```

**The instrument first, this time.** Before the long run, the planted driver went through
exactly this command. It reported its own mask, `SigIgn: 0000000000001000`, and the planted
form printed `printf: printf: I/O error`. Through the same command without the `trap`, the
mask was zero and nothing was printed. Then the measurement, with the runner's mask written
into the record at its start.

| | As usual | SIGPIPE ignored in every driver |
|---|---|---|
| drivers that pass | 601 of 602 | 601 of 602 |
| drivers whose count of passed and failed checks differs from the other run | none | none |
| driver logs with a line that names a broken pipe | 0 | 2 |

- **No driver changes its result.** The one failure is the same in both runs and is the
  measurement's own: a lint that objects to the backup file my measuring edit left in the
  tree. The edit made the runner keep each driver's output, which it otherwise deletes for a
  driver that passes; without that, the third row could not have been counted at all.
- **Two drivers print a line and pass anyway:** `accessible` (`yes: standard output: Broken
  pipe`) and `acp_line_cap` (`tr: write error: Broken pipe`).
- **The original case, reproduced.** The old form of `o2_unit_stage`, taken from the commit
  before its repair and run under an ignoring parent, printed the same two lines the nightly
  had shown, from the same two places, passed its four checks and exited 0. Through the
  tier's runner it counted as passed. So the runner in the tree does not fail a driver for
  such a line, and nothing else did that night either: the driver had failed on its own
  checks (section 5), and the two lines stood beside the failure, not behind it.

So the honest answer to "how much of the tier is affected" is: on this machine, in its
results, nothing; in its output, two drivers. That is much less than 1,300 candidate lines
suggested. The void run also said "nothing". The difference is that this run can show the
mask that proves its condition held, and the two places where something did happen.

**What this does not show.**

- It is a lower bound for the lines. Many pipelines in the drivers send standard error to
  `/dev/null` or to a file the driver then reads for something else; an error written there
  is not in the log.
- One machine, `dash`, one run of each kind. A shell or a tool that words or handles the
  error differently may fail where these passed.
- A command that a driver starts through jichi has the default again (section 5), and so
  does one started through this machine's `nice`, `nohup` or `stdbuf`. The condition held at
  the driver's own level, which is where the 1,300 lines are.
- A consumer that treats any line on standard error as a failure will still see failures.
  The tier's runner is not such a consumer. A wrapper around it may be.

**The repair** follows from sections 3 and 4. For a job in a systemd unit it is one line,
`IgnoreSIGPIPE=no`, **in the unit that runs the job**. The keeper of the other machine put
that line on the nightly's unit and then measured: nothing had changed. The unit only starts
the run. Its script launches the tier with `systemd-run`, as a new transient unit, and a new
unit does not inherit the setting of the one that started it; it needs
`systemd-run -p IgnoreSIGPIPE=no`. The same lesson as section 6, on another machine and in
other hands: the setting was written, and whether it was in force had to be read from inside
the job. The script has since been given that option, and it was checked the way this page
asks: a probe unit started with the script's own options, and the mask read inside it,
before and after. The next nightly run will show it in its own log.

For a tier that should behave the same wherever it is started, the runner has to start each
driver through a program that sets the signal to its default, since no shell can.

**The runner does that now.** `tests/smoke/run.sh` starts each driver through
`tests/tools/sigdfl`, a small C89 program: it sets SIGPIPE to its default with `sigaction`
and then *becomes* the driver's shell with `execvp`. Two things about it are worth reading
in its source.

- **It does not start the shell as a child.** The runner puts a deadline on every driver and
  signals the process it started when the time is up. A helper that stayed in between would
  receive that signal, and the driver would run on. A process that replaces itself keeps its
  number, so the deadline still reaches the driver.
- **It can also say how the signal stands.** `tests/tools/sigdfl -p` prints
  `SIGPIPE=ignored` or `SIGPIPE=default` for the place it is started from. That is the probe
  of section 8, rule 1, for a system without `/proc`.

`tests/smoke/runner_sigpipe_lint.sh` holds the repair, and it follows this page's own rules.
It puts a copy of the runner and one planted driver into a scratch directory and starts that
runner from a parent that ignores the signal. First it shows that the condition is real: the
planted driver, started directly from that parent, finds the signal ignored, and its writer
reports a failed write. Then the same through the runner: the default, and no failed write.
The retry that the runner makes after a failure is checked the same way.

**What the repair does not cover.** A driver that someone starts alone, with
`sh tests/smoke/NAME.sh`, does not pass through the runner and has what its caller has. So
have the drivers that `make smoke-faults` starts one by one. And only SIGPIPE is set back:
a background job ignores the interrupt signal and a job under `nohup` ignores the hangup
because someone asked for that.

**And the measurement of this section?** After the repair, the command at the top of this
section no longer puts the condition into the drivers. That is the repair working, and it
would be section 6 a second time if nobody noticed. To take the measurement again, tell the
runner to leave the signal as it finds it:

```sh
nice -n 19 sh -c 'trap "" PIPE; JC_SMOKE_KEEP_SIGPIPE=1; export JC_SMOKE_KEEP_SIGPIPE; exec sh tests/smoke/run.sh' < /dev/null > tier.log 2>&1
```

The runner says so in its first lines, and the lint's seventh check holds that this way
stays open.

## 8. What to take from it

Each rule is tied to the moment at which it applies, because a rule that is only "be careful"
is not one.

1. **When you write "under condition X":** add one step that reads X *from inside the thing
   you measure*, and keep its output with the result. Here: one driver that prints its own
   `SigIgn`. The command line that was meant to set X is a statement of intent, not evidence.
2. **Before you believe a zero:** make the instrument fire once on purpose. Plant the fault
   you are looking for and see it reported through the very same command. "No findings" from
   an instrument that has never been seen to find anything is not a finding. (This is
   `TESTING_RUNBOOK.md` step 2. It applies to measurements as much as to tests.)
3. **When a result is cleaner than what you already know:** stop and treat it as a
   measurement of the instrument. I knew of one real case and about 1,300 candidates. Zero
   contradicted that, and the contradiction was the signal.
4. **When you add a word to a command for convenience** (`nice`, `timeout`, `nohup`, `sudo`,
   `env`, `stdbuf`, a container, an SSH hop): it is now part of the experiment. Ask what it
   changes besides what you added it for: signals, environment, working directory, limits,
   open files, the terminal.
5. **When you record a result:** record the tools' versions, not only their names
   (`nice --version`, the shell's, the kernel's). The same name is two programs on two
   machines, and "it was clean" will be read later on the other one.
6. **When you find that something you reported was wrong:** say so in the same place and with
   the same weight, say what the wrong run did measure, and keep its record beside the right
   one. The void run here is not deleted. It is the control that shows what `nice` does.

## 9. For an agent

If you are an agent taking a measurement, the same rules as steps. Do them in this order, and
do not report before step 4.

1. Write down the condition and the claim before you run anything: "with SIGPIPE ignored in
   every driver, which drivers change?"
2. Build a probe that shows the condition from inside (here `grep SigIgn /proc/self/status`
   in a driver) and a planted fault that must be reported.
3. Run the probe and the planted fault **through the exact command you will use for the
   measurement**, wrappers included. If the planted fault is not reported, stop: you have a
   fact about your command, and that is the next thing to investigate.
4. Only then run the measurement. Keep the probe's output in the record.
5. If the result is "nothing", say what the instrument was shown able to find, and what it
   was not.
6. If you later find the run was void, withdraw the claim where you made it, in plain words,
   before you do anything else with the corrected result.

A wrapper you add for politeness or safety (`nice`, `timeout`, `env -i`) belongs to step 3.
So does one that the environment adds for you: a service manager, a container, a tool that
runs your commands in its own shell.

## 10. Exercises

1. Run the three pipelines of sections 2 and 3 on your machine. Does your `yes` word the error
   as shown? What does `yes --version` say?
2. Print the `SigIgn` mask of your interactive shell, of a command run from `cron` or a
   systemd unit, and of a command run through your editor or agent. Which of them ignore
   SIGPIPE?
3. Build the table of section 4 for your machine: for each of `nice`, `nohup`, `timeout`,
   `env`, `stdbuf`, does a child still ignore SIGPIPE? If you have two implementations of a
   tool, do they agree?
4. Take a test script of your own that pipes into `head` or `grep -q`. Run it as
   `env --default-signal=PIPE sh yourtest.sh` and as `sh -c 'trap "" PIPE; exec sh
   yourtest.sh'`. Compare standard error.
5. Build the smoke tools (`make smoke-tools`) and run `tests/tools/sigdfl -p` from your
   interactive shell and from each place of exercise 2. Then run
   `sh -c 'trap "" PIPE; tests/tools/sigdfl tests/tools/sigdfl -p'`. Why does the last one
   print `default`?
6. Think of a measurement you made recently "under" some setting: a locale, a time zone, an
   environment variable, a user, a network that was meant to be off. How would you read that
   setting from inside the process you measured? Did you?

## Terms

The words jichi's own documents lean on are defined in one place,
[`VOCABULARY.md`](VOCABULARY.md). The words of this page:

- **Disposition:** what a process does when a signal arrives: the default action, a handler of
  its own, or nothing (ignore).
- **EPIPE:** the error a write returns when the pipe has no reader and SIGPIPE is ignored or
  handled. Tools report it as "Broken pipe" or "I/O error".
- **Instrument:** whatever turns what happened into what you read: here the command, its
  wrappers, the log and the pattern you search it with.
- **Producer, reader:** the two sides of a pipe. The producer writes, the reader reads.
- **SIGPIPE:** signal 13, sent to a process that writes to a pipe nobody reads. By default it
  ends the process.
- **Void:** said of a measurement whose condition was not in force. Its numbers are real and
  answer a different question.
- **Wrapper:** a program whose job is to start another one with something changed: `nice`,
  `timeout`, `env`, `nohup`, `sudo`.

## Read further

- [`TESTING_RUNBOOK.md`](TESTING_RUNBOOK.md): step 2, "Prove the instrument can fail", and
  step 8 on measurement runs.
- [`TEST_INTEGRITY.md`](TEST_INTEGRITY.md): why a green result is a claim about a universe.
- [`TESTING_TUTORIAL.md`](TESTING_TUTORIAL.md): writing tests and reading what they say.
- `signal(7)`, `pipe(7)`, `systemd.exec(5)` and your shell's manual, for the quotations above.

*Measured: every command and table on this page was run on 2026-12-03 on Linux 7.0, with
`dash` as `sh`, bash 5.3.9, uutils coreutils 0.10.0, GNU coreutils 9.7 and util-linux 2.41.3.
The three quotations are from the manual pages installed on that machine. What is said of the
nightly job and its machine (sections 4, 5 and 7) was observed and measured there by its
keeper, and is reported from their record and their measurements, not from mine. No BSD and
no other `env` was tried for this page.*
