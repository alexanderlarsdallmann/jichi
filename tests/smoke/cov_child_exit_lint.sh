#!/bin/sh
# smoke lint: a forked child of jichi leaves through ONE macro, and in a
# coverage build that macro writes the child's coverage data first.
#
# WHY. gcov writes a process's data from an atexit handler. A forked child that
# has done its work leaves with _exit(), which runs no handler, so it leaves no
# data: code that only children run reads as never run. Measured on this tree on
# 2026-11-28, by running the unit suite and the whole smoke tier twice: 646
# lines were missing from the report, 381 of them in the parallel child's own
# code (src/tools/jc_tool_parallel.c) and 30 of the 70 lines of the shell fence
# (src/util/jc_landlock.c). The total was right within a point. The two places
# a reader asks "is this tested?" about were understated by five.
#
# THE REPAIR. include/jc_childexit.h defines JC_CHILD_EXIT(code). In a normal
# build it IS _exit(code). In a COV=1 build (the Makefile adds -DJC_COV) it
# calls __gcov_dump() first. Nothing changes in a product binary.
#
# CHECKED
#   1  the universe: the places in src/ that call _exit(), counted two ways
#      (by the macro's name and by the raw call), at least 7
#   2  every one of them goes through JC_CHILD_EXIT: no raw _exit( call is
#      left in src/ (comments apart), and the header is the only definition
#   3  a COV=1 build defines JC_COV and a normal build does not, as make
#      itself computes the flags
#   4  by effect: tests/cov/selftest.sh, whose check 7 runs a function only
#      in a forked child and wants its lines counted
# NOT CHECKED -- a child that is ended by a signal, which writes nothing either;
# and exit() in a child, which does run the handler.
# Check 4 is skipped where there is no gcc with a gcov that has --stdout.
. "$(dirname "$0")/_smoke.sh"

t_plan 4
tmp=$(smoke_tmp)
MK=$(smoke_make)

# The raw calls: a line of code (not a comment line) that calls _exit(.
# Two extractions on purpose: grep on the stripped text, and awk on the lines.
find "$SMOKE_ROOT/src" -name '*.c' | sort > "$tmp/files"
: > "$tmp/raw"; : > "$tmp/mac"
while read -r f; do
    rel=${f#"$SMOKE_ROOT"/}
    # code lines only: drop block-comment continuation lines (" * ...") and
    # whole-line comments, then what follows an opening comment on the line
    sed -e '/^[[:space:]]*\*/d' -e '/^[[:space:]]*\/\*/d' -e 's/\/\*.*//' "$f" > "$tmp/code"
    grep -n -E '(^|[^A-Za-z0-9_])_exit\(' "$tmp/code" | sed "s|^|$rel:|" >> "$tmp/raw"
    awk -v r="$rel" '/JC_CHILD_EXIT\(/ { print r ":" $0 }' "$tmp/code" >> "$tmp/mac"
done < "$tmp/files"
NRAW=$(wc -l < "$tmp/raw" | tr -d ' ')
NMAC=$(wc -l < "$tmp/mac" | tr -d ' ')
NMAC2=$(cat $(cat "$tmp/files") | grep -c 'JC_CHILD_EXIT(')

# --- 1 ---------------------------------------------------------------------------
if [ "$NMAC" -ge 7 ] && [ "$NMAC2" -ge "$NMAC" ]; then
    t_ok "the universe: $NMAC place(s) in src/ leave through JC_CHILD_EXIT (a second count over the raw files finds $NMAC2, comments included)"
else
    t_fail "the universe is not the one meant: $NMAC code line(s) in src/ use JC_CHILD_EXIT (want at least 7; a second count finds $NMAC2) -- with none, check 2 is green over nothing"
fi

# --- 2 ---------------------------------------------------------------------------
NDEF=$(grep -c '^#define JC_CHILD_EXIT(' "$SMOKE_ROOT/include/jc_childexit.h" 2>/dev/null)
if [ "$NRAW" -eq 0 ] && [ "${NDEF:-0}" -ge 1 ]; then
    t_ok "no raw _exit( call is left in src/: every leaving child goes through the macro"
else
    t_fail "a child leaves with a raw _exit(), so a coverage build loses what it ran ($NRAW site(s); the macro is defined ${NDEF:-0} time(s) in include/jc_childexit.h): $(head -8 "$tmp/raw" | cut -c1-80 | tr '\n' '|')"
fi

# --- 3 ---------------------------------------------------------------------------
flags() {
    ( cd "$SMOKE_ROOT" && "$MK" -s --eval='jc_print_cov: ; @echo $(COVFLAGS)' "$@" jc_print_cov < /dev/null 2>/dev/null )
}
F_COV=$(flags COV=1); F_PLAIN=$(flags)
case "$F_COV" in *--coverage*) c1=1 ;; *) c1=0 ;; esac
case "$F_COV" in *-DJC_COV*) c2=1 ;; *) c2=0 ;; esac
case "$F_PLAIN" in *JC_COV*|*--coverage*) c3=0 ;; *) c3=1 ;; esac
if [ "$c1" -eq 1 ] && [ "$c2" -eq 1 ] && [ "$c3" -eq 1 ]; then
    t_ok "a COV=1 build defines JC_COV beside --coverage, and a normal build has neither"
else
    t_fail "the coverage build's flags: COV=1 gives [$F_COV] (want --coverage and -DJC_COV), a normal build gives [$F_PLAIN] (want neither) -- without the define the macro is a plain _exit in the measuring build too"
fi

# --- 4 ---------------------------------------------------------------------------
if ! command -v gcc > /dev/null 2>&1 || ! gcov --help 2> /dev/null | grep -q -- '--stdout'; then
    t_skip_one "by effect: no gcc with a gcov that has --stdout here"
else
    CC=gcc sh "$SMOKE_ROOT/tests/cov/selftest.sh" > "$tmp/self.out" 2>&1; src=$?
    if [ "$src" -eq 0 ] && grep -q '^ok - child\.c' "$tmp/self.out" && grep -q 'cov selftest: OK (7 checks)' "$tmp/self.out"; then
        t_ok "by effect: code that only a forked child ran is counted (the coverage self-test, 7 checks)"
    else
        t_fail "the coverage self-test: exit $src: $(grep -E '^not ok|FAILED|cannot run' "$tmp/self.out" | head -3 | cut -c1-200 | tr '\n' '|')"
    fi
fi
t_done
