# Fuzzing — letting the program meet inputs you did not think of

**Who this is for.** Anyone who writes code that reads bytes it did not make:
a file, a network reply, a model's answer, a line typed by a person. **After
reading** you can write a fuzz target, choose its seeds, say what counts as a
failure, read what a fuzzer prints, and turn a find into a test that stays.
You will also know what a green fuzz run does not tell you. **You need
first:** a C compiler and a shell; `clang` for the part on coverage guidance.
**Where it fits:** after [TEST_INTEGRITY.md](TEST_INTEGRITY.md), which says why
a check must be seen to fail; beside [DEBUGGING.md](DEBUGGING.md), which you
will need the moment a fuzzer finds something.

Every command and every number below was run on one bench on 2026-11-26
(gcc 15.2.0, clang 21.1.8, x86-64 Linux with glibc). Your seconds will differ.
The order of the results should not.

## 下手（へた）な鉄砲（てっぽう）も数（かず）撃（う）ちゃ当（あ）たる — and why that is half true

The proverb says: even a poor marksman hits something if he fires often
enough. It is the first idea anyone has about fuzzing, and it is how the
technique began: throw a very large number of random inputs at a program and
watch it fall over.

It is half true. A program that has never met a hostile input does fall over
quickly, and the first hour of fuzzing any parser is usually the most
productive hour of testing it will ever get. The other half is what this page
is about: after that first hour, **the number of shots stops mattering and the
aim starts to**. On this project's own code, two million blind shots missed a
defect that sixteen seconds of aimed ones found (the measurement is in "What
jichi's own fuzzing taught" below). The aim has three parts, and you supply
all three.

## The three things you supply

A fuzzer is a loop: make an input, run the code on it, look for trouble,
repeat. It contributes speed and persistence. You contribute:

1. **The target**: one function that takes bytes and calls the code under
   test. It decides which code can be reached at all. Code the target does not
   call is not fuzzed, however long the run.
2. **The seeds**: example inputs the fuzzer starts from. They decide where the
   search begins. A parser with five commands and a seed that uses one of them
   has four commands that a blind fuzzer will, in practice, never see.
3. **The oracle**: the rule that says "this run was wrong". Without one, a
   fuzzer only notices a program that dies. Most wrong answers do not kill the
   program.

Almost every disappointing fuzzing result is one of these three, missing or
weak. Keep them in mind as a checklist; the rest of the page fills them in.

## A worked example

The files are in [`docs/examples/fuzz/`](examples/fuzz/): a small parser with
one planted defect, and two fuzzers for it. Work in a throwaway copy.

```sh
# in the jichi checkout
T=$(mktemp -d) && cp docs/examples/fuzz/* "$T"/ && cd "$T"
```

**The code under test** reads lines such as `set color red`, `get color`,
`del color`. The defect is in `do_set`, and it is the commonest defect in C:

```c
    char name[16];
    ...
    if ((size_t)(q - p) <= sizeof name) {      /* THE DEFECT: <= must be < */
        memcpy(name, p, (size_t)(q - p));
        name[q - p] = '\0';                    /* 16 letters: writes name[16] */
```

A name of exactly 16 letters is copied, and its terminating zero is written
one byte past the array. Fifteen letters are fine. Seventeen are refused.

**The fuzzer** is `blind.c`, seventy lines. It takes a seed text, changes a few
bytes at random (change one, insert one, delete one, repeat a piece), calls
the parser, and does that as often as you ask. It learns nothing from one run
to the next. That is what *blind* means.

### Step 1: without an oracle, nothing is found

```sh
cc -std=c89 -pedantic -Wall -Wextra -o blind blind.c kv.c
./blind 'set color red
' 1000000
```

```
blind: 1000000 inputs, no fault
```

A million inputs, starting from a seed that uses the very command with the
defect, and nothing. The defect was executed many times in that run. Nothing
happened that anyone could see, because writing one byte past a small array on
the stack usually lands in padding and the program goes on.

This is the first lesson, and people skip it: **a fuzzer without an oracle is
a heater.** The program must be made to complain.

### Step 2: the sanitizer is the oracle

```sh
cc -std=c89 -pedantic -Wall -Wextra -g -fsanitize=address,undefined \
   -o blind_san blind.c kv.c
./blind_san 'set color red
' 1000000
```

```
kv.c:26:13: runtime error: index 16 out of bounds for type 'char [16]'
==...==ERROR: AddressSanitizer: stack-buffer-overflow on address ...
WRITE of size 1 at ... thread T0
    #0 ... in do_set kv.c:26
    #1 ... in kv_run kv.c:41
```

Found in under a tenth of a second, with the file, the line and the size of
the write. The same fuzzer, the same seed, the same million inputs. Only the
oracle is new: the compiler has added a check to every array access and every
memory operation, and the check aborts the program at the first violation.

### Step 3: the seed decides what can be reached

Now the same sanitizer build, from a seed that uses another command:

```sh
./blind_san 'get a
' 1000000 1
./blind_san 'get a
' 1000000 2
./blind_san 'get a
' 1000000 3
```

```
blind: 1000000 inputs, no fault
blind: 1000000 inputs, no fault
blind: 1000000 inputs, no fault
```

Three million inputs with three different random sequences, the oracle in
place, and nothing. To reach the defect from `get a`, random byte changes
would have to turn `get ` into `set ` and then grow the name to exactly 16
letters. Each of those is unlikely; together they do not happen.

Nothing in the output distinguishes this run from a run over correct code.
**"No fault" from a fuzzer means "none found from here", and "here" is the
seed.**

### Step 4: coverage guidance, which finds its own way

A coverage-guided fuzzer watches which branches of the program each input
takes. An input that reaches a branch no earlier input reached is kept and
mutated further. It needs a compiler that can instrument the code; `clang`
ships one, called libFuzzer. The target is a single function:

```c
int LLVMFuzzerTestOneInput(const unsigned char *data, size_t len)
{
    (void)kv_run((const char *)data, len);
    return 0;
}
```

```sh
clang -g -fsanitize=fuzzer,address,undefined -o lf lf.c kv.c
mkdir corpus && ./lf -max_total_time=120 corpus
```

```
#3      NEW    cov: 9 ft: 15 corp: 2/3b ...
#330    NEW    cov: 19 ft: 35 corp: 6/17b ... MS: 3 CMP-CopyPart-CopyPart-
...
kv.c:26:13: runtime error: index 16 out of bounds for type 'char [16]'
```

It starts from **nothing**, an empty `corpus` directory, and finds the defect
in 10 to 17 seconds here (six runs on two days, 6,716 to 16,305 inputs). Look at the
line with `CMP`: the fuzzer saw the program compare its input with the bytes
`set ` and tried those bytes. That is how it gets through a door that blind
mutation cannot open. `cov` is the number of code locations reached so far,
`corp` the number of inputs it has kept.

It writes the offending input to a file named `crash-<hash>`. The next two
commands are the ones you will use on every find:

```sh
./lf -minimize_crash=1 -runs=20000 crash-*    # make it as small as it will go
./lf minimized-from-*                         # run exactly that input again
```

Here the input shrinks to a line of 20 to 23 bytes, depending on the run:
`set`, a separator, and a name of sixteen characters. That is the defect in
one line, found by a program that was told nothing about
names, lengths or the number 16.

### What the four steps showed

| Step | Oracle | Seed | Engine | Result |
|---|---|---|---|---|
| 1 | none | good | blind | 1,000,000 inputs, nothing |
| 2 | sanitizer | good | blind | found in < 0.1 s |
| 3 | sanitizer | poor | blind | 3,000,000 inputs, nothing |
| 4 | sanitizer | none | coverage-guided | found in 10 to 17 s |

Read the table downwards and the order of importance appears: the oracle
first, the seed second, the engine third. People usually spend their effort in
the opposite order.

## Oracles beyond "it crashed"

A sanitizer catches memory errors and undefined behaviour. Most wrong answers
are neither. The way to catch them is a **property**: a statement that must
hold for every input, checked inside the target, with `abort()` when it fails.
The fuzzer then hunts for a counterexample.

- **Round trip.** Encode, decode, compare with the original. Print a parsed
  document and parse the print: the two trees must be equal. jichi's
  `prop_base64` target is of this kind.
- **Two implementations.** A fast version and a slow obvious one must agree.
  An old version and a new one must agree. A parser and a validator must give
  the same verdict.
- **An invariant.** A path that the fence accepts must lie under the root
  after resolving it. A repaired text must parse. A cut string must still be
  valid UTF-8. jichi's `prop_pathfence` and `prop_jsonrepair` are of this
  kind.
- **Idempotence.** Doing it twice changes nothing more than doing it once:
  normalising a path, setting a config key, formatting.
- **A bound on work.** The function must finish within a number of steps that
  grows reasonably with the input. A fuzzer reports inputs that take long
  ("slow unit"); treat that report as a find, not as noise. See the second
  measurement below.

Writing the property is the hard part and the valuable one. It makes you say
what the function is for. If you cannot state a property, that is worth
knowing before you ship the function.

## Seeds, a corpus, and a dictionary

- **Seeds are examples of valid input, one for each thing the code can do.**
  Go through the parser and ask of each branch: which of my seeds takes it?
  Your tests already hold good seeds; so do real files and recorded replies.
- **A corpus is the set of inputs worth keeping**: your seeds, plus every
  input a coverage-guided run found interesting, plus every input that ever
  found a defect. It is committed with the code. Replaying it is cheap and
  deterministic, so a past find can never come back unnoticed.
- **A dictionary is a list of words the format uses** (`set `, `"true"`,
  `Content-Length:`). It lets a fuzzer write a keyword in one step and not
  one byte at a time. For text formats it often matters more than the engine.
- **Minimise what you keep.** A find of 4 KB that reduces to 20 bytes is
  easier to understand, faster to replay, and still finds the defect after
  the code around it has changed.

## Reading a result honestly

- **A find is a fact.** The input exists, the program misbehaves on it, and
  anyone can run it again. Few kinds of evidence in testing are as good.
- **No find is a statement about the search.** It says what the target could
  reach, from those seeds, under that oracle, in that time. Report those four
  things with every green run, or report nothing.
- **Measure what was reached.** A coverage report after the run shows which
  lines the fuzzer executed. Lines it never executed were not tested by it.
  This is the single most useful check on a fuzzing setup, and the one most
  often left out.
- **Ask whether it could have found a known defect.** Take a defect that was
  found some other way, put it back, and run the fuzzer. If it does not find
  it, you have learned what your setup cannot see, at no risk.

## What jichi has

- **Targets** in `tests/fuzz/jc_fuzz_targets.c`: one small function per
  parser, all registered in one table. The same functions serve both engines.
- **`make fuzz`**: the project's own blind fuzzer (`tests/fuzz/jc_fuzz_main.c`),
  built with the sanitizers. `make fuzz TARGET=json ITERS=10000000` hunts one target
  hard. `JC_FUZZ_SEED` repeats a run exactly. It is part of `make ci`.
- **`make libfuzz CC=clang TARGET=<name>`**: libFuzzer over the same targets.
  Not part of the gate.
  Its build makes every finding of the undefined-behaviour sanitizer fatal
  (`-fno-sanitize-recover=all`). Without that flag such a finding only prints: the
  fuzzer ends with exit 0 and writes no `crash-` file, and the input is lost.
- **`make fuzz-deep CC=clang OUT=<dir>`**: the deep pass. libFuzzer over
  every target for a stated time, with a corpus that is kept between runs and
  a record of every run, all in `<dir>`, which must be outside the tree. Not
  part of the gate. See [Every night](#every-night-a-deep-pass-that-remembers).
- **`sh tests/fuzz/keep.sh <target> <file>`**: from a find to a regression
  input by one command: it makes the input smaller, names it by its content,
  puts it into the target's corpus and says what to commit.
- **`make fuzz-cov`**: what the corpora reach, per target, as a table
  ([`BUILD.md`](BUILD.md)). A target that reports `ok` over a dozen lines is
  running nothing; this is where it shows.
- **`tests/fuzz/corpus/<target>/`**: committed inputs, replayed before every
  run, and the starting points of the mutation. A find goes there as
  `crash-<what>`.
- **`tests/fuzz/dict/<target>`**: words of the format, one per line, which the
  mutation may insert whole.

To add a target: write the function (bytes in, call the parser, free what you
allocated, `abort()` if a property fails); add one line to the table with a
seed that exercises the format; run it once with a defect planted in the
parser, to see that it can fail; then commit seeds for every branch you care
about.

## Every night: a deep pass that remembers

The gate's run is short on purpose. It replays every committed input and
mutates for a few seconds, so a change that breaks an old find is caught within
minutes. Finding something new takes hours. libFuzzer can spend them in pieces:
the inputs that reached new code stay in a corpus directory, and the next run
starts from there. That is the whole idea of a nightly pass.

### By hand first

Work in a clean checkout of the commit you want to test, never in the tree you
are editing.

1. **Build the libFuzzer binary once:**

   ```sh
   make clean && make CC=clang FUZZ=1 run_fuzz_lf
   ```

   If the link fails with `cannot find -lstdc++`, read the comment above the
   `libfuzz` target in the Makefile.
2. **List the targets.** Their names are the first strings of the table
   `JC_FUZZ_TARGETS` at the end of `tests/fuzz/jc_fuzz_targets.c`:

   ```sh
   sed -n 's/^    { "\([a-z0-9_]*\)",.*/\1/p' tests/fuzz/jc_fuzz_targets.c
   ```

   Running `./run_fuzz_lf` with no `JC_FUZZ_TARGET`, or with a name that is
   not a target, prints them too and ends with exit status 2. (Until
   2026-12-04 it printed them from inside the fuzz callback. libFuzzer took
   that exit for a defect of the target: it reported `fuzz target exited`,
   ended with exit status 77 after some seconds and saved the empty input as
   `./crash-da39a3ee...` in the checkout. A typo in a variable looked like a
   crash of jichi. The target is chosen before libFuzzer starts now.)
3. **Run one target for five minutes**, with its corpus kept outside the tree:

   ```sh
   mkdir -p "$HOME/fuzz/corpus/json" "$HOME/fuzz/findings/json"
   JC_FUZZ_TARGET=json ./run_fuzz_lf -max_total_time=300 -timeout=10 \
       -artifact_prefix="$HOME/fuzz/findings/json/" "$HOME/fuzz/corpus/json" tests/fuzz/corpus/json < /dev/null
   ```

   - The first directory is where libFuzzer writes what it learns. The second
     is only read: it holds the committed seeds. Your checkout stays clean.
   - Undefined behaviour is a find without any option. The `FUZZ=1` build
     makes every finding of the undefined-behaviour sanitizer fatal
     (`-fno-sanitize-recover=all`). Measured on 2026-12-04 on the review
     machine (M2), with a signed
     overflow planted behind the input `UBX!`: the run printed `runtime error:
     signed integer overflow`, ended with exit status 1 and wrote
     `crash-<hash>`.
     - Before the build had that flag it let the sanitizer *recover*, and
       this step needed `UBSAN_OPTIONS=halt_on_error=1`. Measured on 2026-11-28 without
       it: the same error was printed, the run ended with exit status 0 and
       left no file. A fuzzer that prints a finding and reports success has
       lost it. The option does no harm today and changes nothing: with it
       the run of 2026-12-04 ended the same way and wrote the same file.
   - `-timeout=10` makes an input that runs ten seconds a find. libFuzzer's
     default is 1,200 seconds. Choose the number from what your targets
     normally take. Both of jichi's drivers also flag one second of
     *processor* time (`JC_FUZZ_SLOW_MS`): the input runs to its end, is
     timed, and over the bound the libFuzzer build says what it measured and
     aborts, so the input is kept as a `crash-` file.
4. **Read the end of the output.**
   - `Done <n> runs in <s> second(s)` and a last line `#<n> DONE cov: ... corp: ...`
     are the size of the search. Step 3 as written, on 2026-12-04 on M2:
     `Done 10869816 runs in 301 second(s)`, `cov: 182`, no find. The kept corpus
     held 359 inputs afterwards.
   - A file in `$HOME/fuzz/findings/json/` (`crash-`, `leak-`, `timeout-`,
     `oom-`) is a find.
5. **Turn a find into a regression input.**
   1. Keep it:

      ```sh
      sh tests/fuzz/keep.sh json "$HOME/fuzz/findings/json/crash-<hash>"
      ```

      With the libFuzzer binary of step 1 in the checkout, this first
      searches for a shorter input that still fails, for 30 seconds. Then it
      names the input (`crash-`, `slow-` or `unit-`, its checksum and its
      length; `--as crash-<what-it-is>` gives it a name that says more),
      copies it into `tests/fuzz/corpus/json/` and prints the line to commit.
   2. Run `make fuzz TARGET=json`. The project's driver replays every corpus
      file first, so it now fails. That is your red. (`keep.sh` says the same
      if `./run_fuzz` is built: "the gate's replay is RED with this input".)
   3. Fix the parser and see it pass.
   4. Commit the file with the fix. From then on `make ci` replays it on
      every change.

   Measured on 2026-11-28: with the planted overflow, `make fuzz TARGET=base64`
   failed (exit status 2) on the copied file. With the plant removed and the
   file kept, it passed.

### Every night, without you

The same steps, run by a scheduler. Four rules make the difference between a
routine and noise:

- **Start from a clean checkout of the commit your gate last accepted**, not
  from your working tree.
- **Run at the lowest priority, and never beside your gate.** They compete for
  the processor. A gate slowed by a fuzzer is a measurement you have spoiled.
- **Keep the corpus between nights**, and keep each find with the commit it
  was found on.
- **Write one line per night:** the date, the commit, the number of targets,
  the seconds each, the number of finds.

One command does steps 1 to 4 for every target:

```sh
make fuzz-deep CC=clang OUT="$HOME/fuzz" FUZZ_DEEP_SECONDS=300 < /dev/null
```

It builds the libFuzzer binary from clean and then runs `scripts/fuzz-deep.sh`.
What that adds to the steps you did by hand:

- **It keeps the corpus between runs and keeps it small.** Each target's own
  corpus is `$HOME/fuzz/corpus/<target>`. After every run it is reduced to the
  inputs that reach something the committed corpus does not, and the next run
  starts from them.
- **It writes a record of every run**, `$HOME/fuzz/run-<time>-<commit>/REPORT.txt`:
  the command, the commit, the compiler, one line per target and every find
  with the two commands that follow from it. "Nothing found" is written out
  in words. One line per run is added to `$HOME/fuzz/runs.txt`: that is the
  line of the fourth rule.
- **It refuses to write into the checkout.** `OUT` must be outside it.
- **It says when a search did not happen.** A target that did not start, or
  ran no input, is reported as `NOT RUN`, and the command ends with exit
  status 3. Exit status 1 means a find, 0 means every target ran and nothing
  was found.
- **It does not name newly covered functions** (`-print_funcs=0`). Resolving
  those names cost about twenty seconds each time on M2. From an empty corpus
  that is the first thing that happens: the `json` target, at 5 seconds, did 4
  runs with the names and 456,564 without.

Measured on 2026-12-04 on M2, at the default of 60 seconds per target and
with another output directory: 24 targets in 1,498 seconds, 71 million inputs,
nothing found, 8,055 inputs kept. libFuzzer's coverage count grew in every
target (`constraint` from 423 to 843). A second run at 5 seconds per target
started from the kept inputs: 22 of the 24 targets began at the count the
first run had ended with. It changed no tracked file and left no file of its
own in the checkout.

On Linux, a systemd user timer can start it each night. Put these two
files in `~/.config/systemd/user/`, check them with
`systemd-analyze --user verify`, then run
`systemctl --user enable --now fuzz-nightly.timer`:

```ini
# fuzz-nightly.service
[Service]
Type=oneshot
Nice=19
IgnoreSIGPIPE=no
WorkingDirectory=%h/fuzz-checkout
ExecStart=/usr/bin/make fuzz-deep CC=clang OUT=%h/fuzz FUZZ_DEEP_SECONDS=300
```

`IgnoreSIGPIPE=no` is there because a systemd unit ignores that signal unless
told otherwise, and everything it starts inherits that
([SIGPIPE_TUTORIAL.md](SIGPIPE_TUTORIAL.md)).

```ini
# fuzz-nightly.timer
[Timer]
OnCalendar=*-*-* 03:07:00

[Install]
WantedBy=timers.target
```

The timer does not update the checkout. Do that yourself, or in the script,
to the commit your gate last accepted.

### Reading a night honestly

- "300 s, two million runs, no find" is a statement about that search. Report
  all of it. A night is never "clean".
- Watch `cov:` over the nights. When it stops growing for a target, more time
  on the same seeds buys little; new seeds or a dictionary buy more.
- Now and then, plant a known defect (as in step 3) and see that the night
  finds it. A nightly pass that has never found anything may be one that
  cannot.

### What jichi's own development does

The machine that gates jichi's changes runs this every night:
- master, as the gate last accepted it;
- every registered target for five minutes;
- at the lowest priority, after the nightly sanitizer run and never beside a
  gate.

Each find becomes a card, with its input as a regression file. The five
minutes per target are a first choice, not a measured one. They are to be set
from how each target's coverage grows over the first nights.

### Exercises

1. Plant the overflow of step 3 in one target and run step 3. Read the
   output and the findings directory. Then keep the find with
   `tests/fuzz/keep.sh` and see `make fuzz` fail on it.
2. Run one target for 60 seconds, twice, with the same corpus directory. How
   many inputs did the second run start from, and did `cov:` grow?
3. Keep the one-line record for three nights by hand, then let the script keep
   it.

## What jichi's own fuzzing taught

These are measurements on jichi itself, taken for this page. They are here
because they are not flattering, and a page about honest testing should show
its own project's gaps.

**The gate's fuzz stage is small.** `make ci` runs the blind fuzzer for 2,000
inputs per target under the sanitizers: 24 targets in 0.4 seconds. At 200,000
inputs per target the same stage takes 28 seconds and finds nothing more.
Counting source lines reached per target shows why: the seed alone reaches
most of what will ever be reached. Over the 24 targets, 2,000 inputs add 18 %
on average (between nothing and 37 %); a thousand times more inputs add 7 %.

| Target | seed only | 2,000 | 200,000 | 2,000,000 |
|---|---|---|---|---|
| `json` | 193 | 234 | 243 | 264 |
| `sse` | 106 | 113 | 115 | 115 |
| `yaml` | 239 | 316 | 407 | 413 |
| `prov_openai` | 398 | 460 | 488 | 494 |

(Lines of `src/` executed, by `gcov`.) A blind fuzzer that always starts
again from one seed stays near that seed. Summed over all 24 targets: 5,791
lines at 2,000 inputs, 6,310 at 2,000,000, and 7,258 for sixty seconds of
coverage guidance from an empty corpus.

**A target existed, and the defect was still not found.** A review of jichi
found, by reading, a 16-letter overflow in the code that reads constraints
out of a request. A fuzz target for that code had existed for months. Put
back, the defect survives:

| Setup | Result |
|---|---|
| the gate's blind fuzzer, shipped seed, 2,000,000 inputs | not found |
| libFuzzer, empty corpus, 120 s (625,068 inputs) | not found |
| libFuzzer, one seed of the right shape (`Never run make.`) | found in 16 s |
| libFuzzer, two seeds and a nine-word dictionary, three runs | found in 10 s, 12 s, 29 s |
| the blind fuzzer with that seed, 2,000,000 inputs, three random sequences | found twice, missed once |
| the blind fuzzer with that seed and a nine-word dictionary, 2,000,000 inputs, ten sequences | found in 10 of 10 |
| the same, at the gate's 2,000 inputs, ten sequences | **found in 0 of 10** |
| the same without the dictionary, at 2,000 inputs, ten sequences | found in 0 of 10 |

The defect needed a particular phrase before it. The shipped seed did not
contain that kind of phrase, so neither engine got there. With a seed that
did, even the blind fuzzer usually found it. The engine was never the
problem. This is step 3 of the worked example, on real code.

**Read the last two rows before you trust a gate.** With the right seed and
the right words, the blind fuzzer finds this defect every time in two million
inputs, and never in two thousand. The first draft of this section said the
defect was found "within the gate's budget". That was a misreading of my own
table: the two finds were at two million inputs. So, plainly: **the 2,000
inputs per target that `make ci` runs are a regression replay and a light
search.** They show that the committed inputs still pass and that nothing
shallow broke. They are not where a defect like this one is found. That needs
a longer run, outside the gate, and somebody who starts it. (The blind fuzzer
reads a word list per target from `tests/fuzz/dict/<target>`, and mutates
from every file under `tests/fuzz/corpus/<target>/`, not from one seed.)

**One minute of coverage guidance found something the gate had not.** A
60-second libFuzzer run on each target reported no memory error in any of
them, and one *slow unit*: jichi's glob matcher takes time that grows
exponentially with the number of `*` in a pattern.

| Pattern | Against | Time (ordinary build) |
|---|---|---|
| 4 stars, 9 bytes | 40 letters | 0.008 s |
| 8 stars, 17 bytes | 40 letters | 0.44 s |
| 10 stars, 21 bytes | 40 letters | 5.3 s |
| 12 stars, 25 bytes | 40 letters | 42 s |
| 14 stars, 29 bytes | 40 letters | 213 s |

The same target is in the gate's fuzz stage. The blind fuzzer runs each input
to completion and has no notion of "too long", so it could not report this
even if it produced the input. A bound on work is an oracle too, and somebody
has to supply it.

These times are of 0.15.0. The matcher was rewritten for 0.15.1: one loop with
two points to resume from, in place of a function that calls itself. The way
it was made safe to change is worth more than the fix: **the old matcher was
kept, inside the unit tests, as a reference**, and the new one is compared
with it on 21,347,383 pairs of pattern and text, every one short enough for
the old matcher to answer. The comparison was shown to fail on a deliberately
broken new matcher before it was trusted. A slow, obviously right
implementation kept as the judge of a fast one is the strongest oracle this
page knows.

The gate's fuzzer has its bound on work now: it measures the processor time of
every input and fails a target when one input takes longer than a second
(`JC_FUZZ_SLOW_MS`; the input runs to its end, so this is a measurement and not
a deadline). Put back, the matcher of 0.15.0 is caught by it: one input of 62
bytes, 15.8 seconds. With the new matcher the slowest input of that target
takes 0.1 milliseconds.

**The other report of that minute was a wrong oracle.** A property target
checks that a generated config contains no literal key, by searching the text
for `"apiKey"`. The fuzzer found a model name ending in `"apiKey`: written
into the config, correctly escaped, it is followed by the closing quote, and
the search matches. The config was right and the check was wrong. A fuzzer
tests your oracle as hard as it tests your code, and a report says only that
the two disagree. Which of them is at fault is for you to find out.

(Fixed in 0.15.1: the target now parses the generated config and asks whether
it has such a member. The input that fooled the old check is a corpus file.)

**Better seeds found a real defect in the first long run.** After the
measurements above, seeds were written for every target from its format's
grammar, one per branch, and each was kept only if a coverage report showed
that it reaches a line the shipped seed does not: 175 kept, 36 dropped. The
first run of 200,000 inputs with them stopped in the target for the tool
protocol's messages. An error message from a tool server carried the number
`1e300` as its error code, and jichi converted that number to an integer
without asking whether it fits. In C that conversion is undefined: the
result differs between processors. The sanitizer said so.

One find, and then the part a fuzzer cannot do: a search of the source for
the same shape found 34 such conversions, four of them reachable from outside
in a way the sanitizer confirmed. One was in the code that decides whether a
project's own configuration, which the user has not trusted, only *narrows*
a limit. On x86-64 the out-of-range number came out as one that
passed for a narrowing, and in one path widened the limit it was meant to
narrow. Fixed in 0.15.1 ([`../CHANGELOG.md`](../CHANGELOG.md)).

Three things to take from it. The seeds found it, in a target that had
existed all along. The fuzzer found one place and a person's search found the
other thirty-three. And the finding that mattered was not the one the fuzzer
reported. The seeds are in `tests/fuzz/corpus/`, one commit per target, each
with the lines and branches it adds in its message.

## With an agent beside you

An agent is good at the parts of this that are tedious for a person, and
poor at one part that matters.

- Ask it to **list the branches of a parser and write one seed for each**.
  Then check the list against a coverage report, not against its word.
- Ask it to **propose properties**: "what must be true of the output for
  every input?" Reject any property it cannot show failing on a planted
  defect.
- Ask it to **minimise and explain a find**. Then run the minimised input
  yourself.
- Do not accept "I fuzzed it and found nothing". Ask for the target, the
  seeds, the oracle, the time and the coverage. If any of the five is
  missing, the sentence is empty.

## The honest limits of this page

- The worked example is one planted defect in forty lines. Real defects need
  more state, and real targets are harder to write than `lf.c`.
- The measurements on jichi are one bench, three days in November 2026, 60 to
  400 seconds a run.
  Serious campaigns run for hours or days; nothing here says what they would
  find.
- Nothing here covers fuzzing code that keeps state between calls, speaks a
  protocol over several messages, or depends on time. Those need a target
  that sets up and tears down, and they are a subject of their own.
- AFL++ and honggfuzz are other coverage-guided fuzzers; they were not on
  this bench and are not described.
- A fuzzer finds what your oracle can see. It does not find a wrong design, a
  missing check that no property states, or a secret written to a log.

## Read further

- [TEST_INTEGRITY.md](TEST_INTEGRITY.md): a check that was never seen failing
  has never been seen working. It holds for a fuzz target as for any test.
- [DEBUGGING.md](DEBUGGING.md): what to do with a find, from the sanitizer's
  report to the cause.
- [`proposals/2026-07-fuzzing-suite.md`](proposals/2026-07-fuzzing-suite.md):
  why jichi's fuzzing is built as it is, and what it chose not to do
  (primary).
- [HARDENING.md](HARDENING.md): the threat model the targets come from.
- The libFuzzer manual, <https://llvm.org/docs/LibFuzzer.html> (primary): every
  option used above, and the meaning of each column the fuzzer prints.
- The sanitizers' documentation, <https://github.com/google/sanitizers/wiki>
  (primary): what each one checks, and what it costs.
