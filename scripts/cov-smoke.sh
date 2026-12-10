#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Justus-Liebig-Universität Gießen
# Author: Alexander-Lars Dallmann
#
# cov-smoke.sh - what the unit suite and the smoke tier reach TOGETHER.
#
#   make cov-smoke             build everything with COV=1 from clean, run the
#                              unit suite and the whole smoke tier, print the report
#   make cov-smoke FAULT=1     the same on a FAULT=1 build, where the error-path
#                              drivers run instead of skipping
#   sh scripts/cov-smoke.sh    this script alone: it expects that COV=1 build and
#                              the unit suite's data to be there already
#
# WHY. `make cov` measures the unit suite. The smoke tier is what tests main.c,
# the harness and the terminal interface: measured on 2026-11-28, the unit
# suite alone reached 36.2 % of the lines, both together 79.1 %. A number that
# takes two hours of hand work to produce is produced once.
#
# WHAT IT DOES. It reads the totals the unit suite left (make ran it), runs the
# whole tier with keep-going on the same binaries, so that every process a
# driver starts adds to the same data files, and prints scripts/cov-report.sh's
# report with a first line that says what ran, how the tier ended and on which
# build.
#
# IT CHECKS ITSELF:
#   - the tier printed its summary line, and that line is in the report's label;
#   - both tiers together reach at least as many lines as the unit suite alone
#     (a second run can only add);
#   - a driver that failed is NAMED, and the script then ends with 1: a
#     coverage figure from a tier that was not green is not one to quote.
#
# THE TIME RATIO. A coverage build is slower, and the drivers have deadlines.
# JC_SMOKE_TIMEOUT_MULT multiplies them; it is a RATIO (this build's seconds
# over a plain build's, on the same machine) and not a constant. Unset, this
# script uses 4: `make cov` took 30 s where a plain build took 8 s on the bench
# of 2026-11-28, rounded up. Measure yours and pass it.
#
# Needs: what scripts/cov-report.sh needs. Writes: .gcda files beside the
# objects (make clean removes them) and one log, whose path it prints.
# Exit: 0 the report was printed, the checks held, the tier was green;
#       1 a check failed or a driver failed (the report is still printed);
#       2 usage, or no coverage build here.

set -u
LC_ALL=C
export LC_ALL

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
cd "$root" || exit 2
[ $# -eq 0 ] || { echo "cov-smoke: takes no argument (usage: make cov-smoke [FAULT=1])" >&2; exit 2; }
if [ -z "$(find src -name '*.gcno' 2>/dev/null | head -1)" ] || [ ! -x ./jichi ]; then
    echo "cov-smoke: no coverage build here -- run 'make cov-smoke', which builds it with COV=1" >&2
    exit 2
fi
if [ -z "$(find src tests -name '*.gcda' 2>/dev/null | head -1)" ]; then
    echo "cov-smoke: the unit suite has left no data here -- run 'make cov-smoke', which runs it first" >&2
    exit 2
fi

totals() { # -> "files lines executed branches taken"
    COV_CC="${COV_CC:-gcc}" sh "$here/cov-report.sh" --tsv |
        awk -F'\t' '{ f++; l += $2; e += $3; b += $4; t += $6 } END { printf "%d %d %d %d %d\n", f, l, e, b, t }'
}
pct() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b > 0) ? 100 * a / b : 0 }'; }

set -- $(totals)
u_lines=$2; u_exec=$3; u_br=$4; u_taken=$5
if [ "$u_exec" -le 0 ]; then
    echo "cov-smoke: the unit suite's data counts no executed line -- nothing is reported" >&2
    exit 2
fi

log=$(mktemp "${TMPDIR:-/tmp}/jichi_cov_smoke.XXXXXX") || exit 2
mult=${JC_SMOKE_TIMEOUT_MULT:-4}
echo "cov-smoke: running the whole smoke tier on the coverage build (keep-going, deadlines x$mult); log: $log"
JC_SMOKE_KEEP_GOING=1 JC_SMOKE_TIMEOUT_MULT=$mult sh tests/smoke/run.sh < /dev/null > "$log" 2>&1
tier_rc=$?
summary=$(grep -E '^smoke: (OK \([0-9]+ drivers, [0-9]+ checks\)|\([0-9]+ of [0-9]+ drivers passed, [0-9]+ checks\))' "$log" | tail -1)
failed=$(sed -n 's/^smoke: FAILED -- [0-9]* driver(s): //p' "$log" | tail -1)
rc=0
if [ -z "$summary" ]; then
    echo "cov-smoke: CHECK FAILED: the tier printed no summary line (exit $tier_rc); last lines of $log:" >&2
    tail -3 "$log" >&2
    summary="the tier printed NO summary, exit $tier_rc"
    rc=1
fi
build="a COV=1 build"
[ "${COV_SMOKE_FAULT:-}" = 1 ] && build="a COV=1 FAULT=1 build: the fault injector is compiled in and in the denominator, and the error-path drivers ran"
what="the unit suite and the whole smoke tier [${summary#smoke: }] on $build"

COV_CC="${COV_CC:-gcc}" COV_WHAT="$what" sh "$here/cov-report.sh"

set -- $(totals)
echo
echo "the unit suite alone:        $u_exec of $u_lines lines ($(pct "$u_exec" "$u_lines") %), $u_taken of $u_br branches ($(pct "$u_taken" "$u_br") %)"
echo "with the whole smoke tier:   $3 of $2 lines ($(pct "$3" "$2") %), $5 of $4 branches ($(pct "$5" "$4") %)"
if [ "$3" -lt "$u_exec" ] || [ "$2" -ne "$u_lines" ]; then
    echo "cov-smoke: CHECK FAILED: after the tier $3 of $2 lines are counted, after the unit suite alone it was $u_exec of $u_lines -- a second run can only add, and the denominator cannot move" >&2
    rc=1
fi
if [ -n "$failed" ] || [ "$tier_rc" -ne 0 ]; then
    echo "cov-smoke: the tier was NOT green (exit $tier_rc): $failed" >&2
    echo "  the figures above are from a tier with failing drivers; see $log" >&2
    rc=1
else
    rm -f "$log"
fi
exit "$rc"
