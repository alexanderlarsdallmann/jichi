#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Justus-Liebig-Universität Gießen
# Author: Alexander-Lars Dallmann
#
# cov-report.sh - print what a coverage build's run reached: lines and branches
# of every compiled file under src/, per directory and in total.
#
#   make cov                      build with COV=1, run the unit suite, print this
#   sh scripts/cov-report.sh      print it again from the data that is there
#   sh scripts/cov-report.sh --tsv    one line per file, for a program
#
# THE ONE THING THIS SCRIPT EXISTS TO GET RIGHT: THE DENOMINATOR. gcc writes a
# .gcno file for every object it COMPILES and a .gcda file only for an object
# whose code RAN. A report made from the .gcda files therefore leaves out every
# file the tests never enter, and its percentages are of a smaller program than
# the one that ships. The first hand-made measurement of this tree did exactly
# that: 24 of 224 files were missing from its sums (the review of 2026-11-24).
# So the list here is the .gcno files. For one without data gcov says "assuming
# not executed" and every line of it counts as not executed.
# tests/cov/selftest.sh holds that property on a three-file fixture.
#
# WHAT THE NUMBERS ARE. Lines and branches as gcc's gcov counts them, at the
# optimisation level of the build (the default build passes no -O flag). A
# branch here is a way out of a decision in gcc's own graph of the function. It
# is not a conditional jump of the machine code, and it is not a condition of
# the source expression. "Taken" means taken at least once.
#
# WHAT THEY ARE NOT. They are the run's, not the project's: `make cov` runs the
# unit suite only, and the smoke tier reaches much that the unit suite does
# not. And a line that ran is not a line that was checked.
#
# Needs: gcov with --stdout (gcc 9 or later), find, sort, awk. Nothing is
# written into the tree; one temporary file under ${TMPDIR:-/tmp} is removed.
# Exit: 0 a report was printed; 2 usage, no gcov, or no coverage build here.

set -u
LC_ALL=C
export LC_ALL

mode=text
root=src
while [ $# -gt 0 ]; do
    case "$1" in
        --tsv) mode=tsv ;;
        --root)
            shift
            [ $# -gt 0 ] || { echo "cov-report: --root needs a directory" >&2; exit 2; }
            root=$1 ;;
        -h|--help)
            sed -n '5,12p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "cov-report: unknown argument '$1' (usage: cov-report.sh [--tsv] [--root <dir>])" >&2
            exit 2 ;;
    esac
    shift
done

gcov=${GCOV:-gcov}
if ! command -v "$gcov" > /dev/null 2>&1; then
    echo "cov-report: no '$gcov' on PATH (it comes with gcc; set GCOV to name another)" >&2
    exit 2
fi
if ! "$gcov" --help 2> /dev/null | grep -q -- '--stdout'; then
    echo "cov-report: this $gcov has no --stdout option (gcc 9 or later is needed)" >&2
    exit 2
fi

list=$(find "$root" -name '*.gcno' | sort)
if [ -z "$list" ]; then
    echo "cov-report: no .gcno file under $root/ -- this is not a coverage build (run 'make cov')" >&2
    exit 2
fi

tmp=$(mktemp "${TMPDIR:-/tmp}/jichi_cov.XXXXXX") || exit 2
trap 'rm -f "$tmp"' EXIT
trap 'rm -f "$tmp"; exit 143' INT TERM

# One record per compiled file: path, lines, lines executed, branches,
# branches executed, branches taken at least once. gcov's --stdout text is read
# line by line, so the counts are exact (its summary lines give percentages
# rounded to two places). A .gcno names every source that put code into the
# object; only the object's own .c is counted, so that no file counts twice.
for g in $list; do
    want=${g%.gcno}.c
    "$gcov" -b -c -t "$g" 2> /dev/null | awk -v want="$want" '
        /^ *-: *0:Source:/ {
            src = $0
            sub(/^.*Source:/, "", src)
            on = (src == want)
            if (on) seen = 1
            next
        }
        !on { next }
        /^branch +[0-9]+ never executed/ { b++; next }
        /^branch +[0-9]+ taken / { b++; be++; if ($4 + 0 > 0) bt++; next }
        /^(call|function|unconditional) / { next }
        {
            n = split($0, f, ":")
            if (n < 2) next
            c = f[1]
            gsub(/ /, "", c)
            if (c == "-" || c == "") next
            if (c ~ /^[#=]+$/) { l++; next }
            if (c ~ /^[0-9]/) { l++; if (c + 0 > 0) le++ }
        }
        END { printf "%s\t%d\t%d\t%d\t%d\t%d\t%d\n", want, l, le, b, be, bt, seen }
    ' >> "$tmp"
done

if [ "$mode" = tsv ]; then
    # path, lines, executed, branches, branches executed, taken, 1 if gcov named the source
    cat "$tmp"
    exit 0
fi

what=${COV_WHAT:-the unit suite (run_tests)}
ccv=$(${COV_CC:-cc} --version 2> /dev/null | sed -n '1p')
rev=$(git rev-parse --short=9 HEAD 2> /dev/null || echo unknown)
[ -n "$(git status --short 2> /dev/null | grep -v '^??')" ] && rev="$rev, with local changes"

echo "coverage of $root/ by: $what"
echo "  compiler: ${ccv:-unknown}; commit: $rev"
echo "  lines and branches as gcc's gcov counts them; a branch is 'taken' when taken at least once"
echo
sort "$tmp" | awk -F '\t' '
    function pct(a, b) { return (b > 0) ? sprintf("%5.1f %%", 100.0 * a / b) : "    -  " }
    {
        d = $1
        sub(/\/[^\/]*$/, "", d)
        if (!(d in files)) order[++nd] = d
        files[d]++; L[d] += $2; LE[d] += $3; B[d] += $4; BT[d] += $6
        tf++; tl += $2; tle += $3; tb += $4; tbt += $6
        if ($7 + 0 == 0) nodata[++nn] = $1
        else if ($3 + 0 == 0 && $2 + 0 > 0) never[++nv] = $1 " (" $2 " lines)"
    }
    END {
        fmt = "%-22s %5s %8s %9s %8s  %8s %9s %8s\n"
        printf fmt, "directory", "files", "lines", "executed", "", "branches", "taken", ""
        for (i = 1; i <= nd; i++) {
            d = order[i]
            printf fmt, d, files[d], L[d], LE[d], pct(LE[d], L[d]), B[d], BT[d], pct(BT[d], B[d])
        }
        printf fmt, "total", tf, tl, tle, pct(tle, tl), tb, tbt, pct(tbt, tb)
        printf "\nnever entered: %d file(s), counted above with every line not executed\n", nv
        for (i = 1; i <= nv; i++) print "  " never[i]
        if (nn > 0) {
            printf "\nNO LINE DATA for %d compiled file(s): gcov did not name their source. They are\n", nn
            print "counted as 0 lines, so the totals above are TOO SMALL by these files:"
            for (i = 1; i <= nn; i++) print "  " nodata[i]
        }
    }
'
