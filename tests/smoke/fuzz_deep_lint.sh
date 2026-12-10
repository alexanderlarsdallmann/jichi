#!/bin/sh
# smoke lint: jichi's fuzzing tools report what they are there to report.
#
# WHY. A fuzzing tool's usual result is "nothing found", and "nothing" from a
# tool that was never seen finding anything is no result. So this driver puts
# three PLANTED targets (tests/fuzz/fixture/deep_targets.c: one that crashes on
# an input beginning with F U Z, one that is slow on an input of two bytes or
# more, one with no defect) behind the tools as they are in the tree, in place
# of jichi's own targets, and checks that each tool says what is there.
#
# UNIVERSE: the gate's fuzz driver (tests/fuzz/jc_fuzz_main.c), the libFuzzer
# entry point (tests/fuzz/jc_fuzz_libfuzzer.c) and the deep pass (scripts/
# fuzz-deep.sh, `make fuzz-deep`), as they are in the tree, over the planted
# registry. jichi's own 24 targets are NOT searched here: that is the deep pass
# itself, and it takes half an hour.
#
# CHECKED (a check marked [libFuzzer] is skipped by name where no compiler
# links libFuzzer; that is clang):
#   1  the gate's own driver refuses a number it cannot read in full:
#      JC_FUZZ_ITERS=1e7 and JC_FUZZ_SLOW_MS=fast end with exit 2 and name
#      the variable, and a number written in full still runs. (strtoul read
#      1e7 as 1 and fast as 0: the documented command for hunting one target
#      hard ran one mutation and printed ok, and a typo turned the time
#      oracle off. Measured 2026-12-04.)
#   2  the time oracle of the libFuzzer entry point: the planted slow input,
#      with the bound between its two speeds, ends the process by abort and
#      the line says what was measured; the fast input passes; bound 0 turns
#      the check off; a bound that is not a number is refused with exit 2
#   3  [libFuzzer] a target name that does not exist is a refusal, not a crash: exit 2,
#      the list of targets, and no file left in the working directory. (It
#      used to be libFuzzer's "fuzz target exited": exit 77 after six
#      seconds, with a crash-* file for the empty input written into the
#      tree. Measured 2026-12-04.)
#   4  the script refuses a run without an output directory and one whose
#      output directory is inside the tree -- written relative, written
#      absolute, and reached through a link -- and creates nothing there
#   5  [libFuzzer] the planted crash is FOUND: exit 1, the record names the target, the
#      kept input begins with F U Z, and replaying it fails
#   6  [libFuzzer] the planted slow input is found as a finding, and the target's log
#      says the time that was measured and the bound
#   7  [libFuzzer] the target without a defect: exit 0, the record says "nothing found"
#      in words, and what the search learned is kept outside the tree; a
#      SECOND run starts from it (its record shows a kept corpus above zero
#      and a coverage count at the start that is the first run's at the end),
#      and runs.txt has one line for each run: the pass remembers
#   8  [libFuzzer] the corpus the four runs above started from is unchanged, file for
#      file (and the four runs did happen)
#   9  [libFuzzer] a search that did not run is not reported as a search that found
#      nothing: a target that executes no input ends the run with exit 3 and
#      the words NOT RUN, and a program that is no fuzz driver with exit 2
# NOT CHECKED -- that a search of a given length finds a given real defect.
# That is a property of the search and of luck, and it is why the deep pass
# is not a gate stage.
. "$(dirname "$0")/_smoke.sh"
t_plan 9
tmp=$(smoke_tmp)
SCRIPT="$SMOKE_ROOT/scripts/fuzz-deep.sh"
SHIM="$SMOKE_ROOT/tests/fuzz/jc_fuzz_libfuzzer.c"
FIX="$SMOKE_ROOT/tests/fuzz/fixture/deep_targets.c"
INC="-I$SMOKE_ROOT/include -I$SMOKE_ROOT/tests/fuzz"

# --- the planted registry behind the entry point, without libFuzzer ---------------
cat > "$tmp/main.c" <<'EOF'
#include <stdio.h>
#include <string.h>
int LLVMFuzzerTestOneInput(const unsigned char *data, size_t len);
int main(int argc, char **argv)
{
    const char *in = argc > 1 ? argv[1] : "";
    LLVMFuzzerTestOneInput((const unsigned char *)in, strlen(in));
    puts("returned");
    return 0;
}
EOF
# (The runs below turn the sanitizers' symbolizer off: for a planted defect
# nobody reads the stack, and resolving it took 12 s per finding here, against
# 0.06 s without.)
# shellcheck disable=SC2086 -- INC is two words on purpose
${CC:-cc} -D_POSIX_C_SOURCE=200112L $INC "$SHIM" "$FIX" "$tmp/main.c" -o "$tmp/plain" > "$tmp/plain.build" 2>&1
plain_ok=$?

# --- 1 ---------------------------------------------------------------------------
# shellcheck disable=SC2086
${CC:-cc} -D_POSIX_C_SOURCE=200112L $INC "$SMOKE_ROOT/tests/fuzz/jc_fuzz_main.c" "$FIX" \
    "$SMOKE_ROOT/src/platform/jc_snprintf.c" -o "$tmp/blind" > "$tmp/blind.build" 2>&1
if [ $? -ne 0 ]; then
    t_fail "the gate's fuzz driver does not build over the planted registry with ${CC:-cc}: $(head -n 2 "$tmp/blind.build" | tr '\n' '|' | cut -c1-200)"
else
    mkdir -p "$tmp/c9/planted_clean"; printf 'x' > "$tmp/c9/planted_clean/seed-x"
    b9() { JC_FUZZ_CORPUS="$tmp/c9" "$tmp/blind" planted_clean > "$tmp/o9" 2>&1 < /dev/null; }
    # POSIX sh: an env-assignment prefix on a function call (VAR=x b9) does not
    # reach the child on every /bin/sh (FreeBSD sh drops it; dash, bash keep it).
    # Export it into the shell environment, unset it after, so it is inherited.
    export JC_FUZZ_ITERS=1e7; b9; r9a=$?; unset JC_FUZZ_ITERS
    m9a=$(grep -c 'JC_FUZZ_ITERS must be a whole number' "$tmp/o9")
    export JC_FUZZ_SLOW_MS=fast; b9; r9b=$?; unset JC_FUZZ_SLOW_MS
    m9b=$(grep -c 'JC_FUZZ_SLOW_MS must be a whole number' "$tmp/o9")
    export JC_FUZZ_ITERS=12; export JC_FUZZ_SLOW_MS=0x40; b9; r9c=$?
    unset JC_FUZZ_ITERS JC_FUZZ_SLOW_MS
    if [ "$r9a" -eq 2 ] && [ "$m9a" -eq 1 ] && [ "$r9b" -eq 2 ] && [ "$m9b" -eq 1 ] && [ "$r9c" -eq 0 ]; then
        t_ok "the gate's driver refuses a number it cannot read in full (JC_FUZZ_ITERS=1e7, JC_FUZZ_SLOW_MS=fast: exit 2, the variable named), and runs with numbers written in full"
    else
        t_fail "the gate's fuzz driver: JC_FUZZ_ITERS=1e7 rc=$r9a (want 2; it used to run ONE mutation and print ok), JC_FUZZ_SLOW_MS=fast rc=$r9b (want 2; it used to turn the time oracle off), JC_FUZZ_ITERS=12 JC_FUZZ_SLOW_MS=0x40 rc=$r9c (want 0)"
    fi
fi

# --- 2 ---------------------------------------------------------------------------
if [ "$plain_ok" -ne 0 ]; then
    t_fail "the libFuzzer entry point and the planted registry do not compile with ${CC:-cc}: $(head -n 3 "$tmp/plain.build" | tr '\n' '|' | cut -c1-240)"
else
    JC_FUZZ_TARGET=planted_slow JC_FUZZ_SLOW_MS=50 "$tmp/plain" Sxx > "$tmp/o1a" 2> "$tmp/e1a"; r1a=$?
    JC_FUZZ_TARGET=planted_slow JC_FUZZ_SLOW_MS=50 "$tmp/plain" x > "$tmp/o1b" 2> "$tmp/e1b"; r1b=$?
    JC_FUZZ_TARGET=planted_slow JC_FUZZ_SLOW_MS=0 "$tmp/plain" Sxx > "$tmp/o1c" 2> "$tmp/e1c"; r1c=$?
    JC_FUZZ_TARGET=planted_slow JC_FUZZ_SLOW_MS=fast "$tmp/plain" Sxx > "$tmp/o1d" 2> "$tmp/e1d"; r1d=$?
    if [ "$r1a" -gt 128 ] && ! grep -q returned "$tmp/o1a" \
       && grep -q 'planted_slow: one input of 3 byte(s) took [0-9]* ms of processor time; the bound is 50 ms' "$tmp/e1a" \
       && [ "$r1b" -eq 0 ] && grep -q returned "$tmp/o1b" \
       && [ "$r1c" -eq 0 ] && grep -q returned "$tmp/o1c" \
       && [ "$r1d" -eq 2 ] && grep -q 'JC_FUZZ_SLOW_MS must be a number' "$tmp/e1d"; then
        t_ok "the entry point's time oracle: the slow planted input ends by a signal and the line says what was measured against which bound; the fast one passes; 0 turns it off; a word is refused"
    else
        t_fail "the entry point's time oracle: slow input, bound 50: rc=$r1a (want above 128, by abort) [$(cut -c1-120 "$tmp/e1a")]; fast input: rc=$r1b (want 0); bound 0: rc=$r1c (want 0); bound 'fast': rc=$r1d (want 2) -- an input that is a failure in the gate would be a pass in the deep search"
    fi
fi

# --- a compiler that links libFuzzer ----------------------------------------------
printf 'int LLVMFuzzerTestOneInput(const unsigned char *d, unsigned long n) { (void)d; (void)n; return 0; }\n' > "$tmp/probe.c"
LFCC=""
for _c in "${CC:-}" clang; do
    [ -n "$_c" ] || continue
    command -v "$_c" > /dev/null 2>&1 || continue
    if "$_c" -fsanitize=fuzzer "$tmp/probe.c" -o "$tmp/probe" > /dev/null 2>&1; then LFCC=$_c; break; fi
done
lf_ok=1
if [ -n "$LFCC" ]; then
    # shellcheck disable=SC2086
    "$LFCC" -g -fsanitize=fuzzer,address,undefined -fno-sanitize-recover=all \
        -D_POSIX_C_SOURCE=200112L $INC "$SHIM" "$FIX" -o "$tmp/fx_lf" > "$tmp/lf.build" 2>&1
    lf_ok=$?
fi
have_lf=1
lf_why=""
if [ -z "$LFCC" ]; then
    have_lf=0; lf_why="no compiler here links libFuzzer (tried \$CC and clang with -fsanitize=fuzzer)"
elif [ "$lf_ok" -ne 0 ]; then
    have_lf=0; lf_why="$LFCC links libFuzzer but the planted driver did not build: $(head -n 2 "$tmp/lf.build" | tr '\n' '|' | cut -c1-160)"
fi

# --- 3 ---------------------------------------------------------------------------
if [ "$have_lf" -eq 0 ]; then
    t_skip_one "$lf_why -- the libFuzzer build needs clang"
else
    mkdir -p "$tmp/cwd8"
    ( cd "$tmp/cwd8" && JC_FUZZ_TARGET=no_such_target "$tmp/fx_lf" < /dev/null ) > "$tmp/o8" 2>&1; r8=$?
    left8=$(find "$tmp/cwd8" -type f | grep -c .)
    if [ "$r8" -eq 2 ] && [ "$left8" -eq 0 ] && grep -q '^  planted_crash$' "$tmp/o8" && ! grep -q 'fuzz target exited' "$tmp/o8"; then
        t_ok "a target name that does not exist is a refusal: exit 2, the targets listed, nothing written into the working directory"
    else
        t_fail "JC_FUZZ_TARGET=no_such_target: rc=$r8 (want 2), files left in the working directory: $left8 (want 0), the output $(grep -c 'fuzz target exited' "$tmp/o8") time(s) says 'fuzz target exited' (want 0) -- a typo in a variable is reported as a crash of the target, and its crash file lands in the tree"
    fi
fi

# --- 4 ---------------------------------------------------------------------------
# A stand-in driver that lists the planted targets, so that the refusals are
# reached without libFuzzer. It must never be asked to search.
cat > "$tmp/lister" <<'EOF'
#!/bin/sh
echo "jc_fuzz_lf: set JC_FUZZ_TARGET to one of:" >&2
echo "  planted_crash" >&2
exit 2
EOF
chmod +x "$tmp/lister"
mkdir -p "$tmp/corpus/planted_crash" "$tmp/corpus/planted_slow" "$tmp/corpus/planted_clean" "$tmp/dict"
printf 'x' > "$tmp/corpus/planted_crash/seed-x"
printf 'x' > "$tmp/corpus/planted_slow/seed-x"
printf 'x' > "$tmp/corpus/planted_clean/seed-x"
printf '# words for the planted target\nab\\n\n"q"\n\\x41\n' > "$tmp/dict/planted_clean"
# The runs below stand in a SCRATCH directory that plays the tree: the script
# takes its working directory for the tree. If its refusal is broken, what it
# then writes "into the tree" lands in the scratch directory, never in the
# repository. (The first form of this check ran in the real tree, and with the
# refusal perturbed away it left twelve files under tests/.)
TREE="$tmp/tree"
mkdir -p "$TREE/tests"
ln -s "$TREE/tests" "$tmp/link-into-tree" 2>/dev/null
N="jc_fuzz_deep_lint_$$"
deep() {  # deep BIN ARGS... -- the script, run from the directory that plays the tree
    _b=$1; shift
    ( cd "$TREE" && FUZZ_DEEP_BIN="$_b" FUZZ_DEEP_CORPUS="$tmp/corpus" \
        FUZZ_DEEP_DICT="$tmp/dict" FUZZ_DEEP_ARGS=-seed=1 JC_FUZZ_SLOW_MS=50 \
        ASAN_OPTIONS=symbolize=0 UBSAN_OPTIONS=symbolize=0 \
        sh "$SCRIPT" "$@" < /dev/null )
}
deep "$tmp/lister" --seconds 1 > "$tmp/o2a" 2>&1; r2a=$?
deep "$tmp/lister" --out "tests/$N/a" --seconds 1 > "$tmp/o2b" 2>&1; r2b=$?
deep "$tmp/lister" --out "$TREE/tests/$N/b" --seconds 1 > "$tmp/o2c" 2>&1; r2c=$?
if [ -d "$tmp/link-into-tree" ]; then
    deep "$tmp/lister" --out "$tmp/link-into-tree/$N/c" --seconds 1 > "$tmp/o2d" 2>&1; r2d=$?
else
    r2d=2; echo "is inside the tree" > "$tmp/o2d"
fi
made=0
[ -e "$TREE/tests/$N" ] && made=1
if [ "$r2a" -eq 2 ] && grep -q 'no output directory' "$tmp/o2a" \
   && [ "$r2b" -eq 2 ] && grep -q 'is inside the tree' "$tmp/o2b" \
   && [ "$r2c" -eq 2 ] && grep -q 'is inside the tree' "$tmp/o2c" \
   && [ "$r2d" -eq 2 ] && grep -q 'is inside the tree' "$tmp/o2d" \
   && [ "$made" -eq 0 ]; then
    t_ok "the script refuses a run without an output directory and one inside the tree (written relative, absolute, and through a link), and creates nothing there"
else
    t_fail "the script's refusals: no --out: rc=$r2a; inside, relative: rc=$r2b; inside, absolute: rc=$r2c; through a link: rc=$r2d (want 2 each); something was created under tests/: $made (want 0) -- the deep pass must leave the tree as it found it"
fi

if [ "$have_lf" -eq 0 ]; then
    for _i in 5 6 7 8 9; do t_skip_one "$lf_why -- the deep pass itself needs clang"; done
    t_done
    exit 0
fi
( cd "$tmp/corpus" && find . -type f | LC_ALL=C sort | while read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done ) > "$tmp/corpus.before"


# --- 5 ---------------------------------------------------------------------------
deep "$tmp/fx_lf" --out "$tmp/out3" --seconds 5 planted_crash > "$tmp/o3" 2>&1; r3=$?
f3=$(find "$tmp/out3" -path '*/findings/planted_crash/crash-*' -type f | head -n 1)
head3=""
[ -n "$f3" ] && head3=$(dd if="$f3" bs=1 count=3 2>/dev/null)
r3r=0
[ -n "$f3" ] && { ASAN_OPTIONS=symbolize=0 UBSAN_OPTIONS=symbolize=0 JC_FUZZ_TARGET=planted_crash "$tmp/fx_lf" "$f3" > /dev/null 2>&1; r3r=$?; }
if [ "$r3" -eq 1 ] && [ "$head3" = FUZ ] && [ "$r3r" -ne 0 ] \
   && grep -q '^Findings: 1$' "$tmp/o3" && grep -q 'keep as a regression input: sh tests/fuzz/keep.sh planted_crash ' "$tmp/o3"; then
    t_ok "the planted crash is found: exit 1, the record names it with the commands that follow, the kept input begins with FUZ, and replaying it fails"
else
    t_fail "the planted crash (an input beginning with FUZ): the run ended with rc=$r3 (want 1), the kept input begins with [$head3] (want FUZ), its replay ended with rc=$r3r (want non-zero): $(grep -E '^Findings|^planted_crash|NOT RUN' "$tmp/o3" | tr '\n' '|' | cut -c1-220) -- a deep pass that cannot find this finds nothing"
fi

# --- 6 ---------------------------------------------------------------------------
deep "$tmp/fx_lf" --out "$tmp/out4" --seconds 5 planted_slow > "$tmp/o4" 2>&1; r4=$?
l4=$(find "$tmp/out4" -name planted_slow.log -type f | head -n 1)
if [ "$r4" -eq 1 ] && grep -q '^Findings: 1$' "$tmp/o4" && [ -n "$l4" ] \
   && grep -q 'planted_slow: one input of [0-9]* byte(s) took [0-9]* ms of processor time; the bound is 50 ms' "$l4"; then
    t_ok "the planted slow input is a finding, and the target's log says the time that was measured and the bound"
else
    t_fail "the planted slow target (200 ms on an input of two bytes or more, bound 50 ms): the run ended with rc=$r4 (want 1): $(grep -E '^Findings|^planted_slow|NOT RUN' "$tmp/o4" | tr '\n' '|' | cut -c1-220)"
fi

# --- 7 ---------------------------------------------------------------------------
deep "$tmp/fx_lf" --out "$tmp/out5" --seconds 2 planted_clean > "$tmp/o5" 2>&1; r5=$?
n5=$(find "$tmp/out5/corpus/planted_clean" -type f 2>/dev/null | grep -c .)
end5=$(awk '$1 == "planted_clean" { print $8 }' "$tmp/o5")
deep "$tmp/fx_lf" --out "$tmp/out5" --seconds 2 planted_clean > "$tmp/o5b" 2>&1; r5b=$?
kept5b=$(awk '$1 == "planted_clean" { print $3 }' "$tmp/o5b")
start5b=$(awk '$1 == "planted_clean" { print $7 }' "$tmp/o5b")
lines5=$(grep -c . "$tmp/out5/runs.txt" 2>/dev/null)
if [ "$r5" -eq 0 ] && grep -q '^Findings: nothing found in 1 target(s) at 2 s each\.$' "$tmp/o5" && [ "$n5" -ge 1 ] \
   && [ "$r5b" -eq 0 ] && [ "${kept5b:-0}" -ge 1 ] && [ -n "$end5" ] && [ "$start5b" = "$end5" ] && [ "$lines5" = 2 ]; then
    t_ok "the target without a defect: exit 0, nothing found in words, $n5 input(s) kept outside the tree; the second run starts from $kept5b of them at the coverage the first ended with ($end5), and runs.txt has a line for each"
else
    t_fail "the target without a defect: first run rc=$r5 (want 0), inputs kept: $n5 (want at least 1), its last coverage count [$end5]; second run rc=$r5b, kept corpus at its start [$kept5b] (want above 0), its first coverage count [$start5b] (want $end5); lines in runs.txt: $lines5 (want 2) -- a deep pass that starts from nothing every time is not one that remembers"
fi

# --- 8 ---------------------------------------------------------------------------
( cd "$tmp/corpus" && find . -type f | LC_ALL=C sort | while read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done ) > "$tmp/corpus.after"
ran8=$(cat "$tmp/out3/runs.txt" "$tmp/out4/runs.txt" "$tmp/out5/runs.txt" 2>/dev/null | grep -c .)
if [ "$ran8" -lt 4 ]; then
    t_fail "the corpus cannot be judged: $ran8 of the four runs above left a line in their runs.txt -- 'unchanged' after runs that did not happen says nothing"
elif [ -s "$tmp/corpus.before" ] && cmp -s "$tmp/corpus.before" "$tmp/corpus.after"; then
    t_ok "the corpus the $ran8 runs started from is unchanged, file for file ($(grep -c . "$tmp/corpus.before") files)"
else
    t_fail "the corpus the runs started from changed: before $(grep -c . "$tmp/corpus.before") file(s), after $(grep -c . "$tmp/corpus.after") -- the deep pass wrote into the directory it must only read"
fi

# --- 9 ---------------------------------------------------------------------------
( cd "$TREE" && FUZZ_DEEP_BIN="$tmp/fx_lf" FUZZ_DEEP_CORPUS="$tmp/corpus" FUZZ_DEEP_DICT="$tmp/dict" \
    FUZZ_DEEP_ARGS=-help=1 sh "$SCRIPT" --out "$tmp/out7" --seconds 2 planted_clean < /dev/null ) > "$tmp/o7a" 2>&1; r7a=$?
printf '#!/bin/sh\nexit 0\n' > "$tmp/notadriver"; chmod +x "$tmp/notadriver"
deep "$tmp/notadriver" --out "$tmp/out7b" --seconds 2 > "$tmp/o7b" 2>&1; r7b=$?
if [ "$r7a" -eq 3 ] && grep -q 'NOT RUN' "$tmp/o7a" && ! grep -q '^Findings: nothing found' "$tmp/o7a" \
   && [ "$r7b" -eq 2 ] && grep -q 'did not list its targets' "$tmp/o7b"; then
    t_ok "a search that did not run is not a search that found nothing: a target that executes no input ends the run with exit 3 and the words NOT RUN, a program that is no fuzz driver with exit 2"
else
    t_fail "a target made to execute no input (libFuzzer asked for its help text): rc=$r7a (want 3) with $(grep -c 'NOT RUN' "$tmp/o7a") line(s) saying NOT RUN (want at least 1) and $(grep -c '^Findings: nothing found' "$tmp/o7a") saying nothing found (want 0); a program that is no fuzz driver: rc=$r7b (want 2) -- silence would read as a clean search"
fi
t_done
