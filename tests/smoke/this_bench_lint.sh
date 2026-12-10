#!/bin/sh
# smoke lint: the phrase "this bench" does not spread, and the pages that name
# machines by their id do not use it (2026-12-04).
#
# WHY THIS EXISTS. A figure measured on "this bench" names no machine. A
# reader on another computer cannot tell which machine produced it, or whether
# their own numbers should match. Counted on 2026-12-03, the phrase stood on 184
# lines in 100 public files, and "bench" had four senses that no page defined. The
# operator decided on 2026-12-03 that a figure names its machine by its id in
# docs/MACHINES.md: the session runbook first, the other pages as they are revised.
# So this is a CEILING, the docs_opener_lint shape: a new use makes the count rise,
# and a page revised to name its machine makes it fall -- and then the ceiling here
# must fall with it, so the gain is recorded.
#
# UNIVERSE     -- every text file in the tree except .git/, docs/internal/ (never
#                 published) and examples/, where "this bench" means the example's
#                 own working set-up (VOCABULARY.md, "bench", sense 2) and is right.
#                 Enumerated twice on 2026-12-04, before the runbook was revised: by
#                 `git grep` over the tracked files and by find + grep over a built
#                 tree, 135 lines in 67 files both ways.
# A USE        -- a line holding "this bench", in any case, where the phrase does not
#                 follow a double quote directly: a quoted "this bench" is about the
#                 phrase (as on MACHINES.md), not a use of it.
#   1  the files read are the tree's (floor JC_TB_FLOOR)
#   2  the instrument fires: a planted use is counted and a planted quote is not
#   3  the revised pages hold no use: SESSION_RUNBOOK.md, MACHINES.md, VOCABULARY.md
#   4  uses in the universe: exactly the ceiling (JC_TB_CEIL)
# NOT CHECKED  -- a phrase broken across two lines (PLATFORMS.md had one, in its
#                 "JC_SMOKE_TIMEOUT_MULT is a RATIO" paragraph, until 2026-12-04);
#                 the other words that stand for a machine ("the development box",
#                 "the reference box", "here"); and which sense of "bench" a use has.
#                 A reader decides those.
. "$(dirname "$0")/_smoke.sh"

t_plan 4
root=$(cd "$(dirname "$0")/../.." && pwd)
JC_TB_FLOOR=2788
JC_TB_CEIL=133
JC_TB_PAT='(^|[^"])this[[:space:]]bench'

# tb_files DIR -- the universe under DIR, one path per line
tb_files() {
    find "$1" \( -path "$1/.git" -o -path "$1/docs/internal" -o -path "$1/examples" \) \
        -prune -o -type f -print
}
# tb_uses DIR -- the number of lines in DIR's universe that hold a use
tb_uses() {
    tb_files "$1" | while IFS= read -r f; do
        grep -I -i -E "$JC_TB_PAT" "$f" 2>/dev/null
    done | wc -l | tr -d ' '
}

# --- 1: the files read are the tree's -----------------------------------------------
nfiles=$(tb_files "$root" | wc -l | tr -d ' ')
if [ "$nfiles" -ge "$JC_TB_FLOOR" ]; then
    t_ok "the files read are the tree's ($nfiles files, floor $JC_TB_FLOOR)"
else
    t_fail "only $nfiles files under $root (floor $JC_TB_FLOOR) -- the scan is not reading the tree"
fi

# --- 2: the instrument fires --------------------------------------------------------
# The planted lines are built with printf, so this file holds no use itself.
plant=$(smoke_tmp)
mkdir -p "$plant/docs" "$plant/docs/internal" "$plant/examples"
printf 'Measured on this %s: 4 s.\n' bench > "$plant/docs/use.md"
printf 'Older pages say "this %s".\n' bench > "$plant/docs/quote.md"
printf 'Measured on this %s: 4 s.\n' bench > "$plant/docs/internal/skipped.md"
printf 'This %s coaches.\n' bench > "$plant/examples/skipped.md"
pn=$(tb_uses "$plant")
if [ "$pn" -eq 1 ]; then
    t_ok "the instrument fires: of four planted lines it counts the one use, not the quote or the two pruned paths"
else
    t_fail "the instrument counted $pn of the four planted lines, not 1 -- the pattern or the pruning is broken"
fi

# --- 3: the revised pages hold no use -----------------------------------------------
bad=""
for p in docs/SESSION_RUNBOOK.md docs/MACHINES.md docs/VOCABULARY.md; do
    if [ ! -f "$root/$p" ]; then
        bad="$bad $p(missing)"
    elif grep -q -i -E "$JC_TB_PAT" "$root/$p"; then
        bad="$bad $p"
    fi
done
if [ -z "$bad" ]; then
    t_ok "the revised pages name machines by id: no use in SESSION_RUNBOOK.md, MACHINES.md, VOCABULARY.md"
else
    t_fail "a use of the phrase, or a missing page, in:$bad -- name the machine by its id in docs/MACHINES.md"
fi

# --- 4: the ceiling -----------------------------------------------------------------
n=$(tb_uses "$root")
if [ "$n" -eq "$JC_TB_CEIL" ]; then
    t_ok "uses of the phrase: $n lines, at the ceiling"
elif [ "$n" -gt "$JC_TB_CEIL" ]; then
    t_fail "uses of the phrase: $n lines, above the ceiling of $JC_TB_CEIL -- name the machine by its id in docs/MACHINES.md instead"
else
    t_fail "uses of the phrase: $n lines, below the ceiling of $JC_TB_CEIL -- good: lower the ceiling in this lint to $n"
fi

t_done
