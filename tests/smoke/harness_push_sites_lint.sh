#!/bin/sh
# smoke lint: every place where the harness starts `git push` is known, and
# each one that moves <prefix>/main on the remote judges the commits first.
#
# WHY (F54). The identity check (P88) was put into `mirror push`, the path the
# push tick takes. `push backlog` moves the same ref in steps and was not
# asked; with the dial on refuse it pushed what the tick had held back. The
# patch's author had not listed who else moves that ref. A check that one
# path applies and a second path to the same ref does not is a check on a
# path. This lint is the list.
#
# UNIVERSE: the lines of src/harness/*.c that put the word "push" into a git
# child's argument list (`args[..] = "push";`, with or without a cast, and
# `ll_arg(args, &an, (char *)"push")`). Counted a second way, by file: the
# files that hold such a line.
#
# CHECKED
#   1  the floor: 5 such lines, in 5 files (today's exact count). Fewer means
#      the pattern stopped matching; more is check 2's business
#   2  the files are exactly the five named below, each with what it pushes.
#      A new one is red until someone has said what it pushes and added it
#   3  the two that push <prefix>/main judge first: jc_harness_push.c calls
#      identity_check, jc_hp_backlog.c calls jc_hp_identity_judge_tip, and in
#      jc_hp_backlog.c that call stands BEFORE the line that starts the push
# NOT CHECKED -- that the judgement is right (tests/smoke/harness_push_identity.sh
# does that, by effect, for both paths), and pushes made by a script outside
# src/harness.
. "$(dirname "$0")/_smoke.sh"
t_plan 3
tmp=$(smoke_tmp)
H="$SMOKE_ROOT/src/harness"

# file:line of every push site
( cd "$H" && grep -n -E '\] = (\(char \*\))?"push";|ll_arg\(args, &an, \(char \*\)"push"\)' ./*.c ) \
    | sed 's/^\.\///' > "$tmp/sites"
n_sites=$(grep -c . "$tmp/sites")
sed 's/:.*//' "$tmp/sites" | LC_ALL=C sort -u > "$tmp/files"
n_files=$(grep -c . "$tmp/files")

# What each file pushes. One line per file: the name, then the statement.
cat > "$tmp/known" <<'EOK'
jc_harness_init.c	the plan branch, into the local stand-in repository a rehearsal's init has just made
jc_harness_land.c	master, to a commit the gate judged (its ledger stage is the identity check there)
jc_harness_push.c	<prefix>/main and the work refset: judged by identity_check
jc_hp_backlog.c	<prefix>/main, in steps: judged by jc_hp_identity_judge_tip
jc_hp_records.c	the records branch, whose commits the harness itself makes
EOK
sed 's/	.*//' "$tmp/known" | LC_ALL=C sort -u > "$tmp/known.files"

# --- 1 ---------------------------------------------------------------------------
if [ "$n_sites" -eq 5 ] && [ "$n_files" -eq 5 ]; then
    t_ok "the floor: $n_sites lines start a git push, in $n_files files of src/harness"
else
    t_fail "the lines of src/harness that start a git push: $n_sites in $n_files file(s) (the count this lint was written at: 5 in 5) -- $(tr '\n' ' ' < "$tmp/sites" | cut -c1-300)"
fi

# --- 2 ---------------------------------------------------------------------------
new=$(LC_ALL=C comm -23 "$tmp/files" "$tmp/known.files" | tr '\n' ' ')
gone=$(LC_ALL=C comm -13 "$tmp/files" "$tmp/known.files" | tr '\n' ' ')
if [ -z "$new" ] && [ -z "$gone" ]; then
    t_ok "the files that push are exactly the five this lint names, each with what it pushes"
else
    t_fail "the files that start a git push changed: new [$new] and no longer pushing [$gone] -- for a new one, say here what it pushes; if that is <prefix>/main, it must judge the commits first as the other two do (F54)"
fi

# --- 3 ---------------------------------------------------------------------------
p_call=$(grep -c 'rc = identity_check(' "$H/jc_harness_push.c")
b_call=$(grep -n 'jc_hp_identity_judge_tip(' "$H/jc_hp_backlog.c" | sed -n 1p | sed 's/:.*//')
b_push=$(grep -n -E '\] = (\(char \*\))?"push";' "$H/jc_hp_backlog.c" | sed -n 1p | sed 's/:.*//')
if [ "$p_call" -ge 1 ] && [ -n "$b_call" ] && [ -n "$b_push" ] && [ "$b_call" -lt "$b_push" ]; then
    t_ok "the two that push <prefix>/main judge first: jc_harness_push.c calls identity_check, and jc_hp_backlog.c calls jc_hp_identity_judge_tip (line $b_call) before it starts its push (line $b_push)"
else
    t_fail "a path that pushes <prefix>/main does not judge the commits first: jc_harness_push.c calls identity_check $p_call time(s) (want at least 1); jc_hp_backlog.c calls jc_hp_identity_judge_tip at line [${b_call:-none}] and starts its push at line [${b_push:-none}] (want the call, and before the push) -- the stepwise push would carry what the tick holds back (F54)"
fi
t_done
