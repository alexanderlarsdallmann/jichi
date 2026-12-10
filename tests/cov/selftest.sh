#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Justus-Liebig-Universität Gießen
# Author: Alexander-Lars Dallmann
#
# tests/cov/selftest.sh - scripts/cov-report.sh, checked on a fixture it cannot
# get right by accident. `make cov` runs this first, so a report is never
# printed by a script that has stopped counting correctly.
#
# THE FIXTURE (tests/cov/fixture/): three files.
#   entered.c  compiled, linked and run; one decision, one side of it taken
#   main.c     compiled, linked and run
#   never.c    compiled and NOT linked: it has a .gcno and no .gcda
# never.c is the point. A report made from the files that wrote data leaves it
# out, and so reports a smaller program than was compiled. That mistake was
# made by hand on this tree once (24 of 224 files missing from the sums).
#
# AND A SECOND PROGRAM (2026-12-03), built apart from the first:
#   forks.c    forks; the parent waits and never calls the function below
#   child.c    a function that runs ONLY in the forked child, which leaves
#              with JC_CHILD_EXIT (include/jc_childexit.h)
# gcov writes its data from an atexit handler, and _exit() runs none. So a
# child that leaves with a plain _exit() leaves no data, and code that only a
# child runs reads as never run. Measured on this tree on 2026-11-28: 646 lines,
# 381 of them the parallel child's own code and 30 of the 70 lines of the
# shell fence. In a COV=1 build JC_CHILD_EXIT writes the data first.
#
# THE CHECKS are relations, not gcc's exact line counts, which may differ
# between compiler versions:
#   1  three files are reported
#   2  never.c is reported, with lines, none of them executed
#   3  never.c is named under "never entered" in the text report
#   4  entered.c has a branch that was taken and a branch that was not
#   5  every file's source was named by gcov (no "NO LINE DATA")
#   6  the text report's total of lines is the sum of the three files' lines
#   7  child.c, which only the forked child ran, has executed lines
#
# Exit 0: all six hold. Exit 1: one does not. Exit 2: this machine cannot run
# the test (no compiler with --coverage, or no gcov with --stdout); `make cov`
# stops there too, since the report could not be made either.

set -u
LC_ALL=C
export LC_ALL

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
report=$root/scripts/cov-report.sh
cc=${CC:-cc}
gcov=${GCOV:-gcov}

[ -f "$report" ] || { echo "cov selftest: FAILED -- $report does not exist"; exit 1; }
command -v "$gcov" > /dev/null 2>&1 || { echo "cov selftest: cannot run: no '$gcov' on PATH"; exit 2; }
"$gcov" --help 2> /dev/null | grep -q -- '--stdout' || {
    echo "cov selftest: cannot run: this $gcov has no --stdout (gcc 9 or later is needed)"; exit 2; }

t=$(mktemp -d "${TMPDIR:-/tmp}/jichi_covtest.XXXXXX") || exit 2
trap 'rm -rf "$t"' EXIT
trap 'rm -rf "$t"; exit 143' INT TERM

mkdir "$t/src" && cp "$here/fixture/entered.c" "$here/fixture/never.c" "$here/fixture/main.c" "$t/src/" || exit 2
(
    cd "$t" || exit 2
    $cc --coverage -c src/entered.c -o src/entered.o &&
    $cc --coverage -c src/never.c -o src/never.o &&
    $cc --coverage -c src/main.c -o src/main.o &&
    $cc --coverage -o prog src/entered.o src/main.o &&
    ./prog
) > "$t/build.log" 2>&1 || {
    echo "cov selftest: cannot run: '$cc --coverage' did not build and run the fixture:"
    sed -n '1,5p' "$t/build.log"
    exit 2
}
if [ -f "$t/src/never.gcda" ] || [ ! -f "$t/src/never.gcno" ] || [ ! -f "$t/src/entered.gcda" ]; then
    echo "cov selftest: cannot run: the fixture is not what the test assumes (never.gcda present, or never.gcno or entered.gcda missing)"
    exit 2
fi

(cd "$t" && GCOV="$gcov" sh "$report" --tsv) > "$t/tsv" 2> "$t/err"
(cd "$t" && GCOV="$gcov" COV_CC="$cc" COV_WHAT="the fixture" sh "$report") > "$t/text" 2>> "$t/err"

fail=0
ok() { echo "ok - $1"; }
bad() { echo "not ok - $1"; fail=1; }

n=$(grep -c . "$t/tsv")
[ "$n" -eq 3 ] && ok "three files are reported" \
    || bad "three files are reported (got $n): a compiled file is missing from the report"

# fields: path lines executed branches branches-executed taken seen
nl=$(awk -F '\t' '$1 == "src/never.c" { print $2 }' "$t/tsv")
ne=$(awk -F '\t' '$1 == "src/never.c" { print $3 }' "$t/tsv")
if [ -n "$nl" ] && [ "$nl" -gt 0 ] && [ "$ne" -eq 0 ]; then
    ok "never.c is reported: $nl lines, 0 executed"
else
    bad "never.c is reported with lines and none executed (lines='$nl' executed='$ne'): the file that never ran is not in the denominator"
fi

if sed -n '/^never entered/,$p' "$t/text" | grep -q 'src/never\.c'; then
    ok "never.c is named under 'never entered'"
else
    bad "never.c is named under 'never entered' in the text report"
fi

eb=$(awk -F '\t' '$1 == "src/entered.c" { print $4 }' "$t/tsv")
et=$(awk -F '\t' '$1 == "src/entered.c" { print $6 }' "$t/tsv")
if [ -n "$eb" ] && [ "$eb" -ge 2 ] && [ "$et" -ge 1 ] && [ "$et" -lt "$eb" ]; then
    ok "entered.c: $eb branches, $et taken (one side of its decision, not both)"
else
    bad "entered.c has a branch taken and a branch not taken (branches='$eb' taken='$et')"
fi

if awk -F '\t' '$7 + 0 == 0 { exit 1 }' "$t/tsv" && ! grep -q 'NO LINE DATA' "$t/text"; then
    ok "gcov named the source of every compiled file"
else
    bad "gcov named the source of every compiled file (a file would be counted as 0 lines)"
fi

sum=$(awk -F '\t' '{ s += $2 } END { print s + 0 }' "$t/tsv")
tot=$(awk '$1 == "total" { print $3 }' "$t/text")
if [ -n "$tot" ] && [ "$tot" -eq "$sum" ] && [ "$sum" -gt 0 ]; then
    ok "the report's total of lines ($tot) is the sum over the three files"
else
    bad "the report's total of lines ('$tot') is the sum over the three files ($sum)"
fi

# --- 7: the forked child's code is counted -------------------------------------
t2=$t/second
mkdir -p "$t2/src" && cp "$here/fixture/forks.c" "$here/fixture/child.c" "$t2/src/" || exit 2
(
    cd "$t2" || exit 2
    $cc --coverage -DJC_COV -I "$root/include" -c src/forks.c -o src/forks.o &&
    $cc --coverage -DJC_COV -I "$root/include" -c src/child.c -o src/child.o &&
    $cc --coverage -o prog2 src/forks.o src/child.o &&
    ./prog2
) > "$t2/build.log" 2>&1
rc2=$?
(cd "$t2" && GCOV="$gcov" sh "$report" --tsv) > "$t2/tsv" 2>> "$t/err"
ce=$(awk -F '\t' '$1 == "src/child.c" { print $3 }' "$t2/tsv")
cl=$(awk -F '\t' '$1 == "src/child.c" { print $2 }' "$t2/tsv")
if [ "$rc2" -eq 0 ] && [ -n "$ce" ] && [ "$ce" -gt 0 ]; then
    ok "child.c, run only by a forked child that left with JC_CHILD_EXIT: $ce of $cl lines executed"
else
    bad "child.c ran only in a forked child and has executed lines (program rc=$rc2, lines='$cl' executed='$ce'): a child that leaves with _exit() wrote no coverage data, so what only children run reads as never run: $(sed -n '1,2p' "$t2/build.log" | tr '\n' ' ')"
fi

if [ "$fail" -eq 0 ]; then
    echo "cov selftest: OK (7 checks)"
    exit 0
fi
echo "cov selftest: FAILED"
[ -s "$t/err" ] && sed -n '1,5p' "$t/err"
exit 1
