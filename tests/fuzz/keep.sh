#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Justus-Liebig-Universität Gießen
# Author: Alexander-Lars Dallmann
#
# keep.sh - from a finding to a regression input, by one command.
#
#   sh tests/fuzz/keep.sh <target> <file>
#   sh tests/fuzz/keep.sh <target> <file> --as crash-int-cast-overflow-1e300
#   sh tests/fuzz/keep.sh <target> <file> --no-minimise
#
# WHY. An input that made a fuzz target fail is worth more than the fix it
# leads to: the fix repairs one line, the input tests every later version of
# that line. The gate's fuzz stage replays every file under tests/fuzz/corpus/
# on every run, so keeping an input there is all it takes. It was six steps
# by hand, and a finding that is fixed and not kept is found again, or not.
#
# WHAT IT DOES.
#   1. Makes the input smaller, when it can: with a libFuzzer build of the
#      driver here (./run_fuzz_lf) and an input that fails in it, libFuzzer's
#      -minimize_crash searches for a shorter input that still fails. The
#      result is checked: it must still fail, or the input is kept as it came.
#      Without such a build, or for an input that does not fail there (a
#      corpus input that only reaches something new), nothing is minimised,
#      and the output says which of the two it was. Without it the gate's own
#      driver (./run_fuzz), if built, still says whether the input fails.
#   2. Names it by what it is and by its content: crash-, slow- or unit-,
#      then cksum's checksum and the length (POSIX cksum; no tool outside the
#      standard is needed). --as gives it a name a person chose instead; the
#      corpora's older files have such names, and a name that says what the
#      input does is better than a number where someone knows it.
#   3. Copies it into tests/fuzz/corpus/<target>/. An input with the same
#      bytes that is there already is reported and not stored twice.
#   4. Replays the target's corpus through the gate's own driver, when it is
#      built (./run_fuzz), and says whether the stage is RED with the new
#      input. Before the fix it should be; after it, green.
#   5. Prints what to commit and a line for the changelog.
#
# THE TIME FOR MINIMISING is 30 s (FUZZ_KEEP_SECONDS). That number is
# unmeasured for real findings: it is a budget for a best-effort search, and
# whatever the search reaches in it is kept, so it bounds no result. libFuzzer
# uses all of it: on the planted defect of tests/fuzz/fixture it brought 203
# bytes down to the 3 that matter and then went on trying until the 30 s were
# over (measured 2026-12-04). So this command takes that long for an input
# that fails; give FUZZ_KEEP_SECONDS=5 for a small one.
#
# Needs: cp, cmp, cksum, wc, sed, awk. Optional: ./run_fuzz_lf (clang),
#   ./run_fuzz. Run from the tree's root.
# Environment: FUZZ_KEEP_LF (default ./run_fuzz_lf), FUZZ_KEEP_BLIND
#   (./run_fuzz), FUZZ_KEEP_CORPUS (tests/fuzz/corpus), FUZZ_KEEP_SECONDS.
# Exit: 0 the input is in the corpus (or was there already); 2 usage, or the
#       input cannot be kept, with the reason.

set -u
LC_ALL=C
export LC_ALL

usage() {
    sed -n '8,10p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
}
die() { echo "keep: $*" >&2; exit 2; }

target=""; file=""; as=""; minimise=1
while [ $# -gt 0 ]; do
    case "$1" in
        --as) [ $# -ge 2 ] || usage; as=$2; shift 2 ;;
        --no-minimise) minimise=0; shift ;;
        -h|--help) usage ;;
        -*) echo "keep: unknown option '$1'" >&2; usage ;;
        *)  if [ -z "$target" ]; then target=$1
            elif [ -z "$file" ]; then file=$1
            else usage; fi
            shift ;;
    esac
done
[ -n "$target" ] && [ -n "$file" ] || usage
lf=${FUZZ_KEEP_LF:-./run_fuzz_lf}
blind=${FUZZ_KEEP_BLIND:-./run_fuzz}
corpus=${FUZZ_KEEP_CORPUS:-tests/fuzz/corpus}
secs=${FUZZ_KEEP_SECONDS:-30}
case "$secs" in ''|*[!0-9]*|0) die "FUZZ_KEEP_SECONDS must be a whole number above 0, not '$secs'" ;; esac
case "$target" in *[!A-Za-z0-9_]*) die "'$target' is not a target name" ;; esac
[ -d "$corpus/$target" ] || die "no corpus directory $corpus/$target -- is '$target' a fuzz target? ($(ls "$corpus" 2>/dev/null | tr '\n' ' '))"
[ -f "$file" ] || die "no such file: $file"
case "$as" in
    '') ;;
    *[!A-Za-z0-9._-]*|.*|README*) die "--as '$as': a name of letters, digits, dot, dash and underscore, not beginning with a dot" ;;
esac
bytes=$(wc -c < "$file" | tr -d ' ')
# The gate's driver reads at most this much of a corpus file (CORPUS_MAX in
# tests/fuzz/jc_fuzz_main.c). A longer input would be replayed cut short: a
# regression input that tests something else than it was kept for.
[ "$bytes" -le 1048576 ] || die "$file has $bytes bytes; the gate's driver reads 1048576 of a corpus file, so this input would be replayed cut short"

work=${TMPDIR:-/tmp}/jichi_fuzz_keep.$$
mkdir -p "$work" || die "cannot create $work"
trap 'rm -rf "${work:?}"' EXIT
trap 'rm -rf "${work:?}"; exit 143' INT TERM
cp "$file" "$work/in" || die "cannot read $file"
# These very bytes may be kept already: say so before anything is searched.
for f in "$corpus/$target"/*; do
    [ -f "$f" ] || continue
    if cmp -s "$f" "$work/in"; then
        echo "keep: these bytes are in the corpus already: $f"
        echo "keep: nothing stored."
        exit 0
    fi
done

# --- does it fail in the libFuzzer build, and why -------------------------------
kind=unit; said=""; how="not minimised: no libFuzzer build here ($lf)"
if [ -x "$lf" ]; then
    JC_FUZZ_TARGET="$target" "$lf" "$work/in" > "$work/replay.log" 2>&1 < /dev/null
    rc=$?
    if [ "$rc" -eq 2 ] && grep -q 'set JC_FUZZ_TARGET to one of' "$work/replay.log"; then
        die "'$target' is not a target of $lf: $(sed -n 's/^  \([A-Za-z0-9_]*\)$/\1/p' "$work/replay.log" | tr '\n' ' ')"
    fi
    if [ "$rc" -ne 0 ]; then
        kind=crash
        if grep -q '^FUZZ: .* of processor time; the bound is' "$work/replay.log"; then kind=slow; fi
        said=$(grep -E '^FUZZ: |ERROR: |SUMMARY: ' "$work/replay.log" | head -n 1 | cut -c1-200)
        how="not minimised: --no-minimise"
        if [ "$minimise" -eq 1 ]; then
            JC_FUZZ_TARGET="$target" "$lf" -minimize_crash=1 -max_total_time="$secs" \
                -exact_artifact_path="$work/min" "$work/in" > "$work/min.log" 2>&1 < /dev/null
            how="not minimised: libFuzzer found no shorter input that fails in $secs s"
            if [ -s "$work/min" ] || [ -f "$work/min" ]; then
                mbytes=$(wc -c < "$work/min" | tr -d ' ')
                JC_FUZZ_TARGET="$target" "$lf" "$work/min" > "$work/min.replay" 2>&1 < /dev/null
                if [ $? -ne 0 ] && [ "$mbytes" -lt "$bytes" ]; then
                    how="minimised from $bytes to $mbytes bytes (it still fails)"
                    cp "$work/min" "$work/in"; bytes=$mbytes
                fi
            fi
        fi
    else
        how="not minimised: the input does not fail in $lf (kept as a corpus input)"
    fi
elif [ -x "$blind" ]; then
    # No libFuzzer build: the gate's own driver can still say whether this one
    # input fails, replaying a corpus that holds nothing else.
    mkdir -p "$work/one/$target" && cp "$work/in" "$work/one/$target/in"
    JC_FUZZ_ITERS=0 JC_FUZZ_CORPUS="$work/one" "$blind" "$target" > "$work/replay.log" 2>&1 < /dev/null
    if [ $? -ne 0 ]; then
        kind=crash
        if grep -q '^FUZZ: .* of processor time; the bound is' "$work/replay.log"; then kind=slow; fi
        said=$(grep -E '^FUZZ: |ERROR: |SUMMARY: ' "$work/replay.log" | head -n 1 | cut -c1-200)
    fi
fi

# --- its name -------------------------------------------------------------------
if [ -n "$as" ]; then
    name=$as
else
    sum=$(cksum < "$work/in" | awk '{ print $1 }')
    name="$kind-$sum-$bytes"
fi
for f in "$corpus/$target"/*; do
    [ -f "$f" ] || continue
    if cmp -s "$f" "$work/in"; then
        echo "keep: these bytes are in the corpus already: $f"
        echo "keep: nothing stored."
        exit 0
    fi
done
dest="$corpus/$target/$name"
[ ! -e "$dest" ] || die "$dest exists with other bytes; choose another name with --as"
cp "$work/in" "$dest" || die "cannot write $dest"

# --- the gate's replay with it ---------------------------------------------------
gate="not run: the gate's driver is not built here ($blind)"
if [ -x "$blind" ]; then
    JC_FUZZ_ITERS=0 JC_FUZZ_CORPUS="$corpus" "$blind" "$target" > "$work/gate.log" 2>&1 < /dev/null
    grc=$?
    if [ "$grc" -eq 0 ] && [ "$kind" = unit ]; then
        gate="GREEN with this input (exit 0)"
    elif [ "$grc" -eq 0 ]; then
        gate="GREEN with this input (exit 0), although it fails in $lf: the gate's driver does not see what the search saw, so this input does not yet guard the fix in the gate"
    else
        gate="RED with this input (exit $grc): as it should be until the fix is in"
    fi
fi

echo "keep: $dest ($bytes bytes)"
echo "  $how"
[ -n "$said" ] && echo "  what the target said: $said"
echo "  the gate's replay of $target ($blind, JC_FUZZ_ITERS=0): $gate"
echo "  to commit:   git add $dest"
echo "  changelog:   - fuzz: a regression input for the \`$target\` target, \`$name\` ($bytes bytes)."
exit 0
