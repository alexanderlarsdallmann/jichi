#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Justus-Liebig-Universität Gießen
# Author: Alexander-Lars Dallmann
#
# fuzz-deep.sh - the deep pass: a coverage-guided search of every fuzz target
# for a stated time, OUTSIDE the gate, with a record of what it did.
#
#   make fuzz-deep CC=clang OUT=<dir>              every target, 60 s each
#   make fuzz-deep CC=clang OUT=<dir> SECONDS=600 TARGETS="glob json"
#   sh scripts/fuzz-deep.sh --out <dir> [--seconds N] [target ...]
#                                                  from a libFuzzer build that is there
#
# WHY IT IS NOT IN THE GATE. The gate must give the same verdict on the same
# commit twice. A coverage-guided run is a search: it may find on Tuesday what
# it missed on Monday. So it runs beside the gate, on a rhythm someone owns
# (before a release, and once a month), and EVERY run leaves a record, the
# ones that found nothing too. A search nobody recorded did not happen.
#
# WHAT ONE RUN DOES, per target:
#   1. searches with the libFuzzer build for the stated time. It starts from
#      two corpora: <out>/corpus/<target>, which this pass keeps BETWEEN its
#      runs, and the tree's tests/fuzz/corpus/<target>, which it only reads.
#      The target's word list, if it has one (tests/fuzz/dict/<target>), is
#      given in libFuzzer's format. The tree is never written: `make libfuzz`
#      grows the corpus directory in the tree, which is right for a hunt by
#      hand and wrong for a run that must leave the tree as it found it;
#   2. reduces the kept corpus to the inputs that reach something the tree's
#      corpus does not (libFuzzer's -merge=1). That is what the next run
#      starts from, so a pass that runs every night goes on where the last
#      one stopped, and the kept corpus does not grow without bound;
#   3. keeps every finding in the run's own directory:
#      findings/<target>/crash-*, timeout-*, oom-*, leak-*, slow-unit-*. An
#      input over the processor-time bound (JC_FUZZ_SLOW_MS, one second by
#      default) is a crash-* file: the entry point aborts on it and says what
#      it measured, see the target's log.
#
# THE RECORD is <out>/run-<UTC time>-<commit>/REPORT.txt: the command, the
# commit, the compiler, the seconds, one line per target (the tree's corpus
# files, the kept corpus before and after, runs, coverage at the start and at
# the end as libFuzzer counts it, findings) and each finding with the two
# commands that follow from it: replay it, and keep it as a regression input
# (tests/fuzz/keep.sh). "Nothing found" is written out in words. And one line
# per run is appended to <out>/runs.txt: the date, the commit, the targets,
# the seconds, the findings.
#
# IT CHECKS ITSELF, because a search that did not run looks like a search
# that found nothing:
#   - a target whose log has no line of libFuzzer's start is reported as NOT
#     RUN and fails the run (exit 3);
#   - a target that executed no input is the same;
#   - the number of targets in the report must be the number asked for.
#
# -print_funcs=0, AND WHY. libFuzzer names each newly covered function when it
# first reaches one, and resolving a name starts a symbolizer, which took
# about twenty seconds here each time it happened. Measured on 2026-12-04 at
# 5 s per target: the json target from an empty corpus did 4 runs in 27 s with
# the names and 456,564 in 6 s without; a target whose kept corpus was one
# input did 4 runs in 22 s, and 777,095 without. With a seeded corpus a new
# function is rare, and two passes of 60 s over all 24 targets did about as
# many runs with the names as without; from an empty corpus it is the first
# thing that happens. A finding is still reported with its stack: that is a
# separate report, and worth its seconds.
#
# A LIMIT THAT IS NOT SET HERE: libFuzzer ends a single input after 1200 s of
# wall time (its own default for -timeout). This script passes no -timeout, so
# that number is libFuzzer's, not jichi's. FUZZ_DEEP_ARGS adds options.
#
# Needs: a libFuzzer build of the fuzz driver (clang; `make fuzz-deep` builds
#   it), cp, cmp, find, awk, sed, date. --out must be OUTSIDE the tree.
# Environment: FUZZ_DEEP_BIN (default ./run_fuzz_lf), FUZZ_DEEP_CORPUS
#   (tests/fuzz/corpus), FUZZ_DEEP_DICT (tests/fuzz/dict), FUZZ_DEEP_ARGS
#   (extra libFuzzer options, for example -seed=1), JC_FUZZ_SLOW_MS.
# Exit: 0 every target ran and nothing was found; 1 at least one finding;
#       2 usage, or no libFuzzer build here; 3 a target did not run.

set -u
LC_ALL=C
export LC_ALL

usage() {
    sed -n '9,13p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
}

out=""; secs=60; targets=""
while [ $# -gt 0 ]; do
    case "$1" in
        --out) [ $# -ge 2 ] || usage; out=$2; shift 2 ;;
        --seconds) [ $# -ge 2 ] || usage; secs=$2; shift 2 ;;
        -h|--help) usage ;;
        -*) echo "fuzz-deep: unknown option '$1'" >&2; usage ;;
        *) targets="$targets $1"; shift ;;
    esac
done
bin=${FUZZ_DEEP_BIN:-./run_fuzz_lf}
corpus=${FUZZ_DEEP_CORPUS:-tests/fuzz/corpus}
dictdir=${FUZZ_DEEP_DICT:-tests/fuzz/dict}

case "$secs" in
    ''|*[!0-9]*|0) echo "fuzz-deep: --seconds must be a whole number above 0, not '$secs'" >&2; exit 2 ;;
esac
if [ -z "$out" ]; then
    echo "fuzz-deep: no output directory. Give one OUTSIDE the tree: make fuzz-deep CC=clang OUT=<dir>" >&2
    echo "  (the run's record, its new corpus files and its findings go there; nothing is written into the tree)" >&2
    exit 2
fi
tree=$(pwd -P)
inside() {
    echo "fuzz-deep: '$1' is inside the tree ($tree). The deep pass must leave the tree as it found it: give a directory outside." >&2
    exit 2
}
# Judged BEFORE anything is created: the nearest directory above the wanted
# one that exists is resolved as the system resolves it (so a link that leads
# back into the tree is seen), and the rest of the path is put behind it.
case "$out" in
    /*) want=$out ;;
    *) want="$(pwd)/$out" ;;
esac
anc=$want; rest=""
while [ ! -d "$anc" ] && [ "$anc" != / ] && [ -n "$anc" ]; do
    rest="/$(basename "$anc")$rest"
    anc=$(dirname "$anc")
done
phys="$(cd "$anc" 2>/dev/null && pwd -P)$rest"
case "$phys/" in
    "$tree"/*) inside "$out" ;;
esac
mkdir -p "$out" 2>/dev/null || { echo "fuzz-deep: cannot create '$out'" >&2; exit 2; }
out=$(cd "$out" && pwd -P) || exit 2
if [ ! -x "$bin" ]; then
    echo "fuzz-deep: no $bin here -- run 'make fuzz-deep CC=clang OUT=<dir>', which builds it" >&2
    exit 2
fi
# The binary's own list of targets (it prints them when asked for none).
all=$(JC_FUZZ_TARGET= "$bin" 2>&1 < /dev/null | sed -n 's/^  \([A-Za-z0-9_]*\)$/\1/p')
if [ -z "$all" ]; then
    echo "fuzz-deep: $bin did not list its targets -- is it a libFuzzer build of the fuzz driver?" >&2
    exit 2
fi
if [ -z "$targets" ]; then
    targets=$all
else
    for t in $targets; do
        printf '%s\n' "$all" | grep -q -x "$t" || {
            echo "fuzz-deep: unknown target '$t'. The targets are: $(printf '%s ' $all)" >&2
            exit 2
        }
    done
fi
nwant=$(printf '%s\n' $targets | grep -c .)

commit=$(git rev-parse --short=9 HEAD 2>/dev/null || echo unknown)
dirty=""
[ -n "$(git status --short 2>/dev/null)" ] && dirty=" (with uncommitted changes)"
stamp=$(date -u '+%Y%m%dT%H%M%SZ')
run="$out/run-$stamp-$commit"
mkdir -p "$run/log" "$run/work" || exit 2
rep="$run/REPORT.txt"

# One word list in libFuzzer's format from the in-tree one (tests/fuzz/dict/
# README): a word per line, # comments; \n \r \t \# become bytes libFuzzer
# can read, a double quote is escaped, \\ and \xHH are the same in both.
to_lf_dict() {
    awk '
        /^#/ || /^$/ { next }
        {
            s = $0; o = ""
            while (length(s) > 0) {
                c = substr(s, 1, 1)
                if (c == "\\" && length(s) >= 2) {
                    d = substr(s, 2, 1)
                    if (d == "n") { o = o "\\x0a"; s = substr(s, 3) }
                    else if (d == "r") { o = o "\\x0d"; s = substr(s, 3) }
                    else if (d == "t") { o = o "\\x09"; s = substr(s, 3) }
                    else if (d == "#") { o = o "#"; s = substr(s, 3) }
                    else if (d == "\\") { o = o "\\\\"; s = substr(s, 3) }
                    else if (d == "x") { o = o substr(s, 1, 4); s = substr(s, 5) }
                    else { o = o "\\\\"; s = substr(s, 2) }
                } else if (c == "\"") { o = o "\\\""; s = substr(s, 2) }
                else { o = o c; s = substr(s, 2) }
            }
            print "\"" o "\""
        }' "$1"
}

t0=$(date +%s)
{
    echo "fuzz-deep: a coverage-guided search of $nwant target(s), $secs s each"
    echo "  started: $(date -u '+%Y-%m-%d %H:%M:%S') UTC; commit: $commit$dirty"
    echo "  binary: $bin; compiler of record: $("${CC:-clang}" --version 2>/dev/null | sed -n 1p)"
    echo "  processor-time bound per input: ${JC_FUZZ_SLOW_MS:-1000} ms (JC_FUZZ_SLOW_MS; 0 is off)"
    echo "  extra libFuzzer options: ${FUZZ_DEEP_ARGS:-none}"
    echo
    printf '%-20s %6s %11s %10s %7s %7s %s\n' target corpus kept runs cov0 cov1 findings
} > "$rep"

nfind=0; nnotrun=0; nrep=0; findlist="$run/work/findings.txt"; : > "$findlist"
for t in $targets; do
    w="$run/work/$t"
    kept="$out/corpus/$t"
    mkdir -p "$w/merged" "$kept" "$run/findings/$t" || exit 2
    nseed=0; seeddir=""
    if [ -d "$corpus/$t" ]; then
        seeddir="$corpus/$t"
        for f in "$corpus/$t"/*; do
            [ -f "$f" ] || continue
            cp "$f" "$w/merged/" && nseed=$((nseed + 1))
        done
    fi
    k0=$(find "$kept" -type f | grep -c .)
    dictopt=""
    if [ -f "$dictdir/$t" ]; then
        to_lf_dict "$dictdir/$t" > "$w/dict.txt"
        [ -s "$w/dict.txt" ] && dictopt="-dict=$w/dict.txt"
    fi
    log="$run/log/$t.log"
    # The kept corpus is the FIRST directory: libFuzzer writes what it learns
    # there. The tree's is the second: it is only read.
    # shellcheck disable=SC2086 -- the option variables are word-split on purpose
    JC_FUZZ_TARGET="$t" "$bin" -max_total_time="$secs" -print_final_stats=1 -print_funcs=0 \
        -artifact_prefix="$run/findings/$t/" $dictopt ${FUZZ_DEEP_ARGS:-} \
        "$kept" $seeddir > "$log" 2>&1 < /dev/null
    rc=$?
    started=$(grep -c -E '^#[0-9]+[[:space:]]+(INITED|READ)|^INFO: A corpus is not provided' "$log")
    runs=$(sed -n 's/^stat::number_of_executed_units:[[:space:]]*\([0-9]*\).*/\1/p' "$log" | tail -n 1)
    [ -n "$runs" ] || runs=$(sed -n 's/^#\([0-9]*\)[[:space:]].*/\1/p' "$log" | tail -n 1)
    cov0=$(sed -n 's/^#[0-9]*[[:space:]]*INITED[[:space:]]*cov: \([0-9]*\).*/\1/p' "$log" | head -n 1)
    cov1=$(sed -n 's/^#[0-9]*[[:space:]].* cov: \([0-9]*\).*/\1/p' "$log" | tail -n 1)
    # Reduce the kept corpus to what reaches something the tree's does not.
    # The time bound is off here: a slow input must not end the reduction.
    k1="$k0 (not reduced)"
    if JC_FUZZ_TARGET="$t" JC_FUZZ_SLOW_MS=0 "$bin" -merge=1 "$w/merged" "$kept" \
        > "$run/log/$t.merge.log" 2>&1 < /dev/null; then
        mkdir -p "$w/next" || exit 2
        for f in "$w/merged"/*; do
            [ -f "$f" ] || continue
            [ -n "$seeddir" ] && [ -f "$seeddir/$(basename "$f")" ] && cmp -s "$f" "$seeddir/$(basename "$f")" && continue
            cp "$f" "$w/next/"
        done
        rm -rf "${kept:?}" && mv "$w/next" "$kept" && k1=$(find "$kept" -type f | grep -c .)
    fi
    nf=0
    for f in "$run/findings/$t"/*; do
        [ -f "$f" ] || continue
        nf=$((nf + 1)); nfind=$((nfind + 1))
        printf '%s %s\n' "$t" "$f" >> "$findlist"
    done
    note="none"
    [ "$nf" -gt 0 ] && note="$nf (libFuzzer ended with exit $rc)"
    if [ "$started" -eq 0 ] || [ -z "$runs" ] || [ "$runs" = 0 ]; then
        note="NOT RUN (exit $rc; see log/$t.log)"
        nnotrun=$((nnotrun + 1))
    fi
    printf '%-20s %6s %11s %10s %7s %7s %s\n' "$t" "$nseed" "$k0 -> $k1" "${runs:-0}" "${cov0:--}" "${cov1:--}" "$note" >> "$rep"
    nrep=$((nrep + 1))
    rm -rf "${w:?}"
done
{
    echo
    echo "  ended: $(date -u '+%Y-%m-%d %H:%M:%S') UTC, after $(( $(date +%s) - t0 )) s"
    echo "  corpus = the tree's corpus files; kept = the pass's own corpus before and after this run ($out/corpus/<target>):"
    echo "  inputs that reach something the tree's corpus does not; cov0, cov1 = libFuzzer's coverage count after"
    echo "  reading both corpora and at the end"
    echo
    if [ "$nfind" -eq 0 ] && [ "$nnotrun" -eq 0 ]; then
        echo "Findings: nothing found in $nrep target(s) at $secs s each."
    elif [ "$nfind" -eq 0 ]; then
        echo "Findings: none in the $((nrep - nnotrun)) target(s) that ran. $nnotrun did not run, so this is not a clean search."
    else
        echo "Findings: $nfind"
        while read -r ft ff; do
            echo "  $ft: $ff"
            case "$(basename "$ff")" in
                slow-unit-*) echo "      what it says: $(grep -E '^Slowest unit: ' "$run/log/$ft.log" | tail -n 1 | cut -c1-120) (libFuzzer's own report of an input over ten seconds of wall time)" ;;
                *) echo "      what it says: $(grep -E 'ERROR: |^FUZZ: |SUMMARY: ' "$run/log/$ft.log" | head -n 2 | tr '\n' ' ' | cut -c1-240)" ;;
            esac
            echo "      replay: JC_FUZZ_TARGET=$ft $bin $ff"
            echo "      keep as a regression input: sh tests/fuzz/keep.sh $ft $ff"
        done < "$findlist"
    fi
    if [ "$nnotrun" -gt 0 ]; then
        echo
        echo "NOT RUN: $nnotrun target(s) did not start or executed no input. This run is not a search of them."
    fi
    if [ "$nrep" -ne "$nwant" ]; then
        echo
        echo "CHECK FAILED: $nwant target(s) were asked for and $nrep are in this report."
    fi
} >> "$rep"
rm -rf "${run:?}/work"
find "$run/findings" -type d -empty -exec rmdir {} + 2>/dev/null
echo "$(date -u '+%Y-%m-%d %H:%M') UTC  $commit$dirty  $nrep target(s), $secs s each, $nfind finding(s), $nnotrun not run  $(basename "$run")" >> "$out/runs.txt"
cat "$rep"
echo
echo "fuzz-deep: the record is $rep"
if [ "$nnotrun" -gt 0 ] || [ "$nrep" -ne "$nwant" ]; then exit 3; fi
[ "$nfind" -eq 0 ] || exit 1
exit 0
