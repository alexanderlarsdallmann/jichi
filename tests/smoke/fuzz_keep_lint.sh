#!/bin/sh
# smoke lint: tests/fuzz/keep.sh turns a finding into a regression input that
# the gate's fuzz driver then fails on, and passes on once the defect is gone.
#
# WHY. The fuzz stage of the gate replays every file under tests/fuzz/corpus/.
# keep.sh is the one command that puts a finding there. If it stored other
# bytes than it was given, or stored them where the driver does not read, the
# stage would stay green with the "regression input" in the tree, and the
# defect could come back unseen. So this driver keeps an input for a PLANTED
# defect (tests/fuzz/fixture/deep_targets.c: an input that begins with F U Z
# aborts) and replays the corpus through the gate's own driver source
# (tests/fuzz/jc_fuzz_main.c), built against the planted registry twice: with
# the defect, and with it fixed.
#
# UNIVERSE: tests/fuzz/keep.sh as it is in the tree; the gate's driver source
# as it is in the tree, with the planted targets in place of jichi's.
#
# CHECKED, with any C compiler (keep.sh is told there is no libFuzzer build):
#   1  the refusals: a target without a corpus directory, a file that is not
#      there, a file longer than the driver reads, a name with a slash; exit 2
#      each and nothing stored
#   2  an input is stored under the target's corpus with exactly its bytes,
#      named crash- (the gate's driver says that it fails), its checksum and
#      its length, and the output says that nothing was minimised and why
#   3  THE TEETH: with the kept input the gate's driver, built WITH the
#      planted defect, is red; built with the defect fixed, it is green; and
#      without the kept input the defective build was green (the input is
#      what makes the difference)
#   4  the same bytes a second time are reported as kept already, and the
#      corpus holds them once
# CHECKED where a compiler links libFuzzer (clang); otherwise skipped by name:
#   5  a failing input with 200 bytes of padding is stored as the 3 bytes
#      that matter, and the output says from how many to how many
#   6  an input that fails only by the time bound is named slow-
#   7  an input that does not fail is kept as it came, named unit-, and the
#      output says that it was not minimised because it does not fail
. "$(dirname "$0")/_smoke.sh"
t_plan 7
tmp=$(smoke_tmp)
KEEP="$SMOKE_ROOT/tests/fuzz/keep.sh"
FIX="$SMOKE_ROOT/tests/fuzz/fixture/deep_targets.c"
INC="-I$SMOKE_ROOT/include -I$SMOKE_ROOT/tests/fuzz"
C="$tmp/corpus"
mkdir -p "$C/planted_crash" "$C/planted_slow" "$C/planted_clean"
printf 'x' > "$C/planted_crash/seed-x"
printf 'x' > "$C/planted_slow/seed-x"
printf 'x' > "$C/planted_clean/seed-x"
printf 'FUZ' > "$tmp/fuz"
{ printf 'FUZ'; printf '%0200d' 0; } > "$tmp/fuz-padded"
printf 'abc' > "$tmp/abc"
printf 'xx' > "$tmp/two"

# The gate's driver over the planted registry: with the defect, and fixed.
# shellcheck disable=SC2086 -- INC is two words on purpose
${CC:-cc} -D_POSIX_C_SOURCE=200112L $INC "$SMOKE_ROOT/tests/fuzz/jc_fuzz_main.c" "$FIX" \
    "$SMOKE_ROOT/src/platform/jc_snprintf.c" -o "$tmp/blind" > "$tmp/blind.build" 2>&1; b1=$?
# shellcheck disable=SC2086
${CC:-cc} -D_POSIX_C_SOURCE=200112L -DJC_FUZZ_FIXTURE_FIXED $INC "$SMOKE_ROOT/tests/fuzz/jc_fuzz_main.c" "$FIX" \
    "$SMOKE_ROOT/src/platform/jc_snprintf.c" -o "$tmp/blind-fixed" > "$tmp/blindf.build" 2>&1; b2=$?
replay() {  # replay BINARY -- the corpus of planted_crash, no mutation
    JC_FUZZ_ITERS=0 JC_FUZZ_CORPUS="$C" "$1" planted_crash > "$tmp/replay.out" 2>&1 < /dev/null
}
keep() {  # keep LF ARGS... -- keep.sh from the tree's root, as it is run
    _lf=$1; shift
    ( cd "$SMOKE_ROOT" && FUZZ_KEEP_LF="$_lf" FUZZ_KEEP_BLIND="$tmp/blind" FUZZ_KEEP_CORPUS="$C" \
        FUZZ_KEEP_SECONDS=2 JC_FUZZ_SLOW_MS=50 ASAN_OPTIONS=symbolize=0 UBSAN_OPTIONS=symbolize=0 \
        sh "$KEEP" "$@" < /dev/null )
}
count() { find "$C" -type f | grep -c .; }

# --- 1 ---------------------------------------------------------------------------
n0=$(count)
dd if=/dev/zero of="$tmp/huge" bs=1024 count=1025 2>/dev/null
keep /nonexistent no_such_target "$tmp/fuz" > "$tmp/o1a" 2>&1; r1a=$?
keep /nonexistent planted_crash "$tmp/not-there" > "$tmp/o1b" 2>&1; r1b=$?
keep /nonexistent planted_crash "$tmp/huge" > "$tmp/o1c" 2>&1; r1c=$?
keep /nonexistent planted_crash "$tmp/fuz" --as ../escape > "$tmp/o1d" 2>&1; r1d=$?
n1=$(count)
if [ "$r1a" -eq 2 ] && [ "$r1b" -eq 2 ] && [ "$r1c" -eq 2 ] && [ "$r1d" -eq 2 ] && [ "$n1" -eq "$n0" ] \
   && grep -q 'cut short' "$tmp/o1c" && [ ! -e "$tmp/escape" ]; then
    t_ok "the refusals: a target without a corpus, a missing file, a file longer than the driver reads, a name with a slash; exit 2 each, nothing stored"
else
    t_fail "keep.sh's refusals: unknown target rc=$r1a, missing file rc=$r1b, 1025 KiB file rc=$r1c, --as ../escape rc=$r1d (want 2 each); corpus files before $n0, after $n1 (want the same)"
fi

# --- 2 ---------------------------------------------------------------------------
if [ "$b1" -ne 0 ] || [ "$b2" -ne 0 ]; then
    for _i in 2 3 4; do t_fail "the gate's fuzz driver does not build over the planted registry with ${CC:-cc}: $(head -n 2 "$tmp/blind.build" "$tmp/blindf.build" | tr '\n' '|' | cut -c1-200)"; done
else
    replay "$tmp/blind"; before=$?
    keep /nonexistent planted_crash "$tmp/fuz" > "$tmp/o2" 2>&1; r2=$?
    want="crash-$(cksum < "$tmp/fuz" | awk '{ print $1 }')-3"
    got=$(sed -n 's/^keep: .*\/planted_crash\/\([^ ]*\) (3 bytes)$/\1/p' "$tmp/o2")
    if [ "$r2" -eq 0 ] && [ "$got" = "$want" ] && cmp -s "$C/planted_crash/$got" "$tmp/fuz" \
       && grep -q 'not minimised: no libFuzzer build here' "$tmp/o2"; then
        t_ok "an input is stored in the target's corpus with exactly its bytes, named by checksum and length ($got), and the output says nothing was minimised and why"
    else
        t_fail "keep.sh stored [$got] (want $want: the gate's driver says the input fails, so it is a crash- input even without a libFuzzer build), rc=$r2; bytes equal: $(cmp -s "$C/planted_crash/$got" "$tmp/fuz" && echo yes || echo no): $(tr '\n' '|' < "$tmp/o2" | cut -c1-200)"
    fi

    # --- 3 -----------------------------------------------------------------------
    replay "$tmp/blind"; with=$?
    replay "$tmp/blind-fixed"; fixed=$?
    if [ "$before" -eq 0 ] && [ "$with" -ne 0 ] && [ "$fixed" -eq 0 ] && grep -q 'RED with this input' "$tmp/o2"; then
        t_ok "THE TEETH: the defective build was green before, is red with the kept input, and the fixed build is green with it; keep.sh said the gate's replay is red"
    else
        t_fail "the gate's driver on planted_crash: before the input rc=$before (want 0), with it rc=$with (want non-zero), the fixed build with it rc=$fixed (want 0); keep.sh said RED: $(grep -c 'RED with this input' "$tmp/o2") (want 1) -- a kept input that does not turn the stage red guards nothing"
    fi

    # --- 4 -----------------------------------------------------------------------
    n3=$(count)
    keep /nonexistent planted_crash "$tmp/fuz" > "$tmp/o4" 2>&1; r4=$?
    n4=$(count)
    if [ "$r4" -eq 0 ] && [ "$n4" -eq "$n3" ] && grep -q 'in the corpus already' "$tmp/o4"; then
        t_ok "the same bytes a second time are reported as kept already, and the corpus holds them once"
    else
        t_fail "the same input kept twice: rc=$r4, corpus files before $n3 and after $n4 (want the same), says 'already': $(grep -c 'in the corpus already' "$tmp/o4")"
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
        -D_POSIX_C_SOURCE=200112L $INC "$SMOKE_ROOT/tests/fuzz/jc_fuzz_libfuzzer.c" "$FIX" -o "$tmp/fx_lf" > "$tmp/lf.build" 2>&1
    lf_ok=$?
fi
if [ -z "$LFCC" ] || [ "$lf_ok" -ne 0 ]; then
    for _i in 5 6 7; do t_skip_one "no compiler here links libFuzzer (tried \$CC and clang) -- minimising needs it"; done
    t_done
    exit 0
fi

# --- 5 ---------------------------------------------------------------------------
rm -f "$C/planted_crash"/crash-* "$C/planted_crash"/unit-*
keep "$tmp/fx_lf" planted_crash "$tmp/fuz-padded" > "$tmp/o5" 2>&1; r5=$?
f5="$C/planted_crash/crash-$(cksum < "$tmp/fuz" | awk '{ print $1 }')-3"
if [ "$r5" -eq 0 ] && [ -f "$f5" ] && cmp -s "$f5" "$tmp/fuz" && grep -q 'minimised from 203 to 3 bytes (it still fails)' "$tmp/o5"; then
    t_ok "a failing input with 200 bytes of padding is stored as the 3 bytes that matter, and the output says from 203 to 3"
else
    t_fail "a 203-byte failing input (FUZ and 200 digits): rc=$r5; stored as $(ls "$C/planted_crash" | tr '\n' ' ') (want $(basename "$f5") holding FUZ): $(grep -E 'minimised' "$tmp/o5" | cut -c1-160)"
fi

# --- 6 ---------------------------------------------------------------------------
keep "$tmp/fx_lf" planted_slow "$tmp/two" > "$tmp/o6" 2>&1; r6=$?
if [ "$r6" -eq 0 ] && ls "$C/planted_slow" | grep -q '^slow-[0-9]*-[0-9]*$' && grep -q 'of processor time; the bound is 50 ms' "$tmp/o6"; then
    t_ok "an input that fails only by the time bound is named slow-, and the output quotes what was measured"
else
    t_fail "an input that is slow (200 ms, bound 50 ms) and does not crash: rc=$r6, stored as [$(ls "$C/planted_slow" | tr '\n' ' ')] (want a slow-* file): $(grep -E 'what the target said' "$tmp/o6" | cut -c1-160)"
fi

# --- 7 ---------------------------------------------------------------------------
keep "$tmp/fx_lf" planted_clean "$tmp/abc" > "$tmp/o7" 2>&1; r7=$?
f7="$C/planted_clean/unit-$(cksum < "$tmp/abc" | awk '{ print $1 }')-3"
if [ "$r7" -eq 0 ] && [ -f "$f7" ] && cmp -s "$f7" "$tmp/abc" && grep -q 'not minimised: the input does not fail' "$tmp/o7"; then
    t_ok "an input that does not fail is kept as it came, named unit-, and the output says it was not minimised because it does not fail"
else
    t_fail "an input that does not fail: rc=$r7, stored as [$(ls "$C/planted_clean" | tr '\n' ' ')] (want $(basename "$f7")): $(grep -E 'minimised' "$tmp/o7" | cut -c1-160)"
fi
t_done
