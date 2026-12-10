#!/bin/sh
# smoke lint: `make fuzz-cov` runs, its sums check out, and no fuzz target
# replays its corpus over next to nothing.
#
# WHY. A fuzz target has no assertion of its own: one that runs nothing cannot
# fail. On 2026-11-28 a change made the provider factory refuse a model without
# an address; the two provider targets then created nothing, fed nothing to any
# parser and reported "ok" over 12 lines of code each. The fuzz stage of the
# gate, eleven build stages and the whole smoke tier were green. The table of
# `make fuzz-cov` showed it at a glance: two rows of 12 between rows of hundreds.
# This driver is that glance, kept.
#
# HOW. A throwaway COPY of what the build needs (src include tests/fuzz scripts
# Makefile) under $TMPDIR, cleaned first: a copy carries the objects that lie in
# the tree, and objects of another build mode do not link. `make fuzz-cov` there.
#
# CHECKED
#   1  `make fuzz-cov` ends with exit 0 in the copy and prints its checks line
#      (every target replays and reaches code; the union lies between the best
#      target and the sum; a second count of the total agrees)
#   2  the table has one row per target the driver itself lists, at least 20
#   3  no target reaches fewer than JC_FUZZ_COV_FLOOR lines (20). The floor is
#      below the smallest honest target today (27) and above what a target that
#      builds its fixture and runs nothing reaches (12).
#   4  the instrument: the report script refuses a build without coverage data
#      (exit 2), so a green here is not a script that prints whatever it is given
# NOT CHECKED -- that a target reaches the code it is NAMED for, or enough of
# it. Skipped as a whole where there is no gcc with a gcov that has --stdout:
# the measuring build is gcc's.
. "$(dirname "$0")/_smoke.sh"

MK=$(smoke_make)
command -v gcc > /dev/null 2>&1 || t_skip "no gcc here: the coverage build is gcc's"
gcov --help 2> /dev/null | grep -q -- '--stdout' || t_skip "no gcov with --stdout here (gcc 9 or later)"

t_plan 4
tmp=$(smoke_tmp)
FLOOR=${JC_FUZZ_COV_FLOOR:-20}

mkdir -p "$tmp/copy/tests" &&
    cp -R "$SMOKE_ROOT/src" "$SMOKE_ROOT/include" "$SMOKE_ROOT/scripts" "$SMOKE_ROOT/Makefile" "$tmp/copy/" &&
    cp -R "$SMOKE_ROOT/tests/fuzz" "$tmp/copy/tests/" || { t_fail "cannot make the throwaway copy"; t_done; }

# --- 4 first, on the copy before anything is built: no coverage data -> exit 2 ---
( cd "$tmp/copy" && "$MK" -s clean > /dev/null 2>&1; : > run_fuzz; chmod +x run_fuzz
  sh scripts/fuzz-cov.sh > "$tmp/nodata.out" 2>&1 ); rc_nodata=$?
rm -f "$tmp/copy/run_fuzz"

( cd "$tmp/copy" && "$MK" CC=gcc fuzz-cov < /dev/null > "$tmp/out.txt" 2>&1 ); rc=$?

# --- 1 ---------------------------------------------------------------------------
if [ "$rc" -eq 0 ] && grep -q '^checks: every target replays and reaches code' "$tmp/out.txt"; then
    t_ok "make fuzz-cov ends with exit 0 and its own checks hold"
else
    t_fail "make fuzz-cov: exit $rc; last lines: $(tail -3 "$tmp/out.txt" | tr '\n' '|' | cut -c1-300)"
fi

# --- 2 ---------------------------------------------------------------------------
# the rows: "name  lines  pct%  branches  pct%"; the all-together row has spaces in its name
awk '$3 ~ /%$/ && $5 ~ /%$/ && NF == 5 { print $1, $2 }' "$tmp/out.txt" > "$tmp/rows.txt"
NROWS=$(wc -l < "$tmp/rows.txt" | tr -d ' ')
NLIST=$( ( cd "$tmp/copy" && JC_FUZZ_ITERS=0 ./run_fuzz < /dev/null 2>/dev/null ) | awk '$1 == "fuzz:" && $3 == "ok"' | wc -l | tr -d ' ')
if [ "$NROWS" -ge 20 ] && [ "$NROWS" -eq "$NLIST" ]; then
    t_ok "the table has a row for each of the $NLIST targets the driver lists"
else
    t_fail "the table has $NROWS target row(s), the driver lists $NLIST (want the same number, at least 20)"
fi

# --- 3 ---------------------------------------------------------------------------
LOW=$(awk -v f="$FLOOR" '$2 + 0 < f { printf " %s(%d)", $1, $2 }' "$tmp/rows.txt")
if [ "$NROWS" -ge 1 ] && [ -z "$LOW" ]; then
    t_ok "every target's corpus reaches at least $FLOOR lines (the least: $(sort -k2,2n "$tmp/rows.txt" | head -1 | awk '{ print $1 " " $2 }'))"
else
    t_fail "a fuzz target that runs next to nothing:$LOW -- under $FLOOR lines. It reports ok and tests nothing; look at what its fixture fails to build"
fi

# --- 4 ---------------------------------------------------------------------------
if [ "$rc_nodata" -eq 2 ] && grep -q 'not a coverage build' "$tmp/nodata.out"; then
    t_ok "the instrument: the report refuses a build without coverage data (exit 2)"
else
    t_fail "the report did not refuse a build without coverage data: exit $rc_nodata [$(head -2 "$tmp/nodata.out" | tr '\n' '|' | cut -c1-200)]"
fi
t_done
