#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Justus-Liebig-Universität Gießen
# Author: Alexander-Lars Dallmann
#
# fuzz-cov.sh - print what the fuzz corpora reach: per target the lines and
# branches of src/ that a replay of its corpus runs, the same for all targets
# together, and the functions never entered in the files the fuzzing does enter.
#
#   make fuzz-cov                 build run_fuzz with COV=1 from clean, then this
#   sh scripts/fuzz-cov.sh        the report again, from a COV=1 run_fuzz that is there
#   sh scripts/fuzz-cov.sh --functions    also list the never-entered functions by name
#
# WHY. The fuzz stage of the gate replays every corpus file and then mutates.
# How much of the program that reaches was known once, from a measurement made
# by hand, and to nobody afterwards. A number nobody can print decays: a target
# can lose its corpus, or a parser can grow a branch no seed enters, and the
# stage stays green. This prints the number.
#
# WHAT IS MEASURED. The REPLAY only (JC_FUZZ_ITERS=0): the corpus files, no
# mutation. That is deterministic, so the same commit prints the same report,
# and it is what every later search starts from. What a search of some length
# reaches beyond it is a different question and depends on the seed.
#
# HOW. For each target: remove the .gcda files, replay that target alone, read
# the totals from scripts/cov-report.sh --tsv. Then once more with every target.
# The denominator is cov-report.sh's: every compiled file under src/, entered or
# not (see its header). run_fuzz links the library, so the three programs' own
# files (main.c, the harness's verbs) are not in it: this is coverage of the
# library by the corpora.
#
# IT CHECKS ITSELF, because a report that prints zeros looks like a report:
#   - a target that fails its replay stops the script;
#   - a target that reaches no line stops it;
#   - all targets together must reach at least as much as the best single one,
#     and no more than their sum;
#   - the total line count is counted a second way (gcov's own "Lines executed"
#     summaries) and must agree.
#
# Needs: a COV=1 build of run_fuzz (gcc), gcov with --stdout, find, awk, sort.
# Writes: only .gcda files beside the objects, which `make clean` removes.
# Exit: 0 a report was printed and its checks held; 1 a check failed;
#       2 usage, or no coverage build here.

set -u
LC_ALL=C
export LC_ALL

here=$(cd "$(dirname "$0")" && pwd)
bin=${FUZZ_BIN:-./run_fuzz}
want_fn=0
case "${1:-}" in
    --functions) want_fn=1 ;;
    -h|--help) sed -n '5,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    '') ;;
    *) echo "fuzz-cov: unknown argument '$1' (usage: fuzz-cov.sh [--functions])" >&2; exit 2 ;;
esac
if [ ! -x "$bin" ]; then
    echo "fuzz-cov: no $bin here -- run 'make fuzz-cov', which builds it with COV=1" >&2
    exit 2
fi
if [ -z "$(find tests/fuzz src -name '*.gcno' 2>/dev/null | head -1)" ]; then
    echo "fuzz-cov: $bin is not a coverage build (no .gcno files) -- run 'make fuzz-cov'" >&2
    exit 2
fi
gcov=${GCOV:-gcov}

clear_data() { find . -name '*.gcda' -exec rm -f {} +; }
# totals -> "files lines executed branches taken" from cov-report.sh --tsv
totals() {
    COV_CC="${COV_CC:-gcc}" sh "$here/cov-report.sh" --tsv |
        awk -F'\t' '{ f++; l += $2; e += $3; b += $4; t += $6 } END { printf "%d %d %d %d %d\n", f, l, e, b, t }'
}

# The targets, from the driver itself: one replay of everything, which also
# shows that every target passes before anything is counted.
clear_data
# Standard output only: a target may write a notice to standard error in the
# middle of its own "ok" line, and the name would then be lost without a word.
err_tmp=${TMPDIR:-/tmp}/jc_fuzzcov_err.$$
all_out=$(JC_FUZZ_ITERS=0 "$bin" < /dev/null 2> "$err_tmp"); all_rc=$?
if [ "$all_rc" -ne 0 ]; then
    printf '%s\n' "$all_out" | tail -3 >&2
    tail -3 "$err_tmp" >&2
    rm -f "$err_tmp"
    echo "fuzz-cov: the replay of all corpora failed (exit $all_rc) -- nothing is reported" >&2
    exit 1
fi
rm -f "$err_tmp"
targets=$(printf '%s\n' "$all_out" | awk '$1 == "fuzz:" && $3 == "ok" { print $2 }')
ntargets=$(printf '%s\n' "$targets" | awk 'NF' | wc -l | tr -d ' ')
said=$(printf '%s\n' "$all_out" | awk '$1 == "fuzz:" && $3 ~ /^target/ { print $2 + 0 }' | tail -1)
if [ "${said:-0}" -ne "$ntargets" ]; then
    echo "fuzz-cov: $bin says it ran ${said:-?} target(s), and $ntargets name(s) could be read from its output -- nothing is reported" >&2
    exit 1
fi
if [ "$ntargets" -lt 1 ]; then
    echo "fuzz-cov: could not read the target names from $bin's output -- nothing is reported" >&2
    exit 1
fi
set -- $(totals)
all_files=$1; all_lines=$2; all_exec=$3; all_br=$4; all_taken=$5

# The second route to the total: gcov's own per-file summary lines.
second=$(find src -name '*.gcno' | sort | while read -r g; do
             "$gcov" -n -o "$(dirname "$g")" "$g" 2>/dev/null
         done | awk '/^File / { infile = ($2 ~ /^.src\//) }
                     /^Lines executed:/ && infile { split($2, a, ":"); pct = a[2] + 0; n = $NF + 0;
                                                    e += int(pct * n / 100 + 0.5); infile = 0 }
                     END { print e + 0 }')

# The never-entered functions of the files the corpora enter (kept for the end).
fn_tmp=${TMPDIR:-/tmp}/jc_fuzzcov.$$
trap 'rm -f "$fn_tmp"' EXIT HUP INT TERM
# "Entered" is a file with at least one executed line. A .gcda file does not
# show that: every object linked into the program writes one when it exits.
entered=$(COV_CC="${COV_CC:-gcc}" sh "$here/cov-report.sh" --tsv | awk -F'\t' '$3 > 0 { print $1 }')
for c in $entered; do
    "$gcov" -n -f -o "$(dirname "$c")" "${c%.c}.gcno" 2>/dev/null |
        awk -v src="$c" '
            /^Function / { fn = $2; gsub(/\047/, "", fn) }
            /^Lines executed:/ && fn != "" { split($2, a, ":"); if (a[2] + 0 == 0) print src "\t" fn; fn = "" }
            /^File / { fn = "" }'
done > "$fn_tmp"
entered_files=$(printf '%s\n' "$entered" | awk 'NF' | wc -l | tr -d ' ')
never_fn=$(wc -l < "$fn_tmp" | tr -d ' ')

echo "what the fuzz corpora reach: a replay of every corpus file, no mutation (JC_FUZZ_ITERS=0)"
echo "  $("${COV_CC:-gcc}" --version 2>/dev/null | head -1); commit: $(git rev-parse --short=9 HEAD 2>/dev/null || echo '?')"
echo "  of the library under src/ ($all_files compiled files, $all_lines lines, $all_br branches); the programs' own files are not linked into run_fuzz"
echo
printf '%-18s %8s %8s %9s %8s\n' target lines "" branches ""
best=0; sum=0; bad=0; low=""
for t in $targets; do
    clear_data
    if ! JC_FUZZ_ITERS=0 "$bin" "$t" < /dev/null > /dev/null 2>&1; then
        echo "fuzz-cov: target $t failed its replay alone" >&2; bad=1; continue
    fi
    set -- $(totals)
    if [ "$3" -le 0 ]; then
        echo "fuzz-cov: target $t reaches no line -- a corpus that runs nothing" >&2; bad=1
    fi
    [ "$3" -gt "$best" ] && best=$3
    low="$low$3 $t
"
    sum=$((sum + $3))
    printf '%-18s %8d %7s%% %9d %7s%%\n' "$t" "$3" "$(awk -v a="$3" -v b="$2" 'BEGIN { printf "%.1f", 100 * a / b }')" \
        "$5" "$(awk -v a="$5" -v b="$4" 'BEGIN { printf "%.1f", (b > 0) ? 100 * a / b : 0 }')"
done
clear_data
printf '%-18s %8d %7s%% %9d %7s%%\n' "all $ntargets together" "$all_exec" \
    "$(awk -v a="$all_exec" -v b="$all_lines" 'BEGIN { printf "%.1f", 100 * a / b }')" \
    "$all_taken" "$(awk -v a="$all_taken" -v b="$all_br" 'BEGIN { printf "%.1f", (b > 0) ? 100 * a / b : 0 }')"
echo
echo "the three targets that reach least: $(printf '%s' "$low" | sort -n | head -3 | awk '{ printf "%s%s (%d)", (NR > 1) ? ", " : "", $2, $1 }')"
echo "files entered: $entered_files of $all_files; functions never entered in those files: $never_fn"
if [ "$want_fn" -eq 1 ]; then
    awk -F'\t' '{ print "  " $1 ": " $2 }' "$fn_tmp"
else
    awk -F'\t' '{ n[$1]++ } END { for (f in n) printf "  %4d  %s\n", n[f], f }' "$fn_tmp" | sort -rn | head -10
    echo "  (the ten files with the most; --functions lists every name)"
fi

rc=0
[ "$bad" -eq 0 ] || rc=1
if [ "$all_exec" -lt "$best" ] || [ "$all_exec" -gt "$sum" ]; then
    echo "fuzz-cov: CHECK FAILED: all targets together reach $all_exec lines, the best single target $best, the sum of all $sum -- the union must lie between them" >&2
    rc=1
fi
if [ "$second" -ne "$all_exec" ]; then
    echo "fuzz-cov: CHECK FAILED: the total counted a second way (gcov's own summaries) is $second lines, the report says $all_exec" >&2
    rc=1
fi
[ "$rc" -ne 0 ] || echo "checks: every target replays and reaches code; the union lies between the best target ($best) and the sum ($sum); a second count of the total agrees ($second)"
exit "$rc"
