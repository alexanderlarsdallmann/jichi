#!/bin/sh
# smoke: the `control` help surfaces name every control verb (M1261, card [204],
# SV:0248 C6). The codec's parse function (jc_control_type_parse in
# src/util/jc_control_proto.c) is the ground truth for the verb universe --
# the same independent route describe.sh reads -- and every control help
# surface must name the whole set:
#
#   1. the `jichi --help` block for `control <sock> <verb>`
#   2. the `jichi --help` line for the `--control` flag
#   3. `run_control`'s usage line (`jichi control` with too few args, rc 2, stderr)
#   4. the unknown-verb error (`jichi control <sock> <junk>`, rc 2, stderr)
#   5. man/jichi.1's `--control` option entry
#   6. man/jichi.1's `control <sock> <verb>` command entry
#
# RED ON THE CURRENT HEAD: cells 1, 5 and 6 name only SIX of the nine
# (they miss stop-task, inject-task, cancel-cmd). Cells 2, 3 and 4 are green
# controls -- they already name all nine and must stay green.
#
# THE CHECKS: SET equality with the codec's verb set (order-insensitive), so a
# dropped OR an invented verb goes red. "Invented" is bounded by construction:
# only the codec's own verb names are searched for, so any other word in a help
# sentence can never register as a verb. Order in the --help block is asserted
# separately (codec enum order), so a re-order cannot hide behind the set check
# (B3). describe's control section is covered by describe.sh (M752,
# enum-generated) and docs/CONTROL.md already says nine; both are out of scope.
#
# Budget: the 60 s tier list entry (run.sh). Three `"$BIN"` invocations
# (--help, two control runs) -- seconds of wall.
. "$(dirname "$0")/_smoke.sh"

smoke_home
tmp=$(smoke_tmp)

# Decide first, plan second (M672): a missing binary must not print a plan.
if [ ! -x "$BIN" ]; then
    t_fail "the tier binary is missing ($BIN) -- build jichi first (a red here is not evidence about the control help)"
    exit 3
fi

t_plan 11

# --- ground truth: the codec's parse table, read from the source -------------
# The idiom yields exactly one verb per strcmp arm of jc_control_type_parse,
# in enum order (the class is [a-z-] because M1149's per-worker verbs are
# hyphenated; a narrower class once read six of the eight silently).
PROTO="$SMOKE_ROOT/src/util/jc_control_proto.c"
want=$(sed -n 's/.*strcmp(s, "\([a-z-]*\)") == 0) *return JC_CTL_.*/\1/p' "$PROTO")
nwant=$(printf '%s\n' "$want" | grep -c .)
if [ "$nwant" -eq 9 ]; then
    t_ok "ground truth: the codec parses $nwant control verbs in order ($want)"
else
    t_fail "ground truth extraction read $nwant verbs (want exactly 9) -- the parse function's shape changed; fix the sed idiom, do not lower the floor: $(printf '%s' "$want" | tr '\n' ' ')"
fi
want_s=$(printf '%s\n' "$want" | sort | tr '\n' ' ')

# verbs_present FILE -- print (one per line) the codec verbs FILE names as
# WHOLE words. -w matters: without it the missing verb "inject" would still
# register inside the superstring "inject-task". FILE is an argument, not
# stdin: a grep on the function's stdin would drain it on the first verb and
# the eight others would read EOF.
verbs_present() {
    _vp_v=""
    _vp_i=0
    while [ $_vp_i -lt $nwant ]; do
        _vp_i=$((_vp_i + 1))
        _vp_v=$(printf '%s\n' "$want" | sed -n "${_vp_i}p")
        grep -qwF -- "$_vp_v" "$1" && printf '%s\n' "$_vp_v"
    done
}

# set_eq NAME FILE (FILE: the surface's verb list, one per line).
set_eq() {
    _got_s=$(sort "$2" | tr '\n' ' ')
    [ "$_got_s" = "$want_s" ]
}

# --- surfaces 1+2: `jichi --help` ---------------------------------------------
"$BIN" --help < /dev/null 2>"$tmp/e_help" > "$tmp/help.txt"; rc_help=$?
if [ "$rc_help" -eq 0 ] && [ -s "$tmp/help.txt" ]; then
    t_ok "--help read (rc 0, $(wc -l < "$tmp/help.txt" | tr -d '[:space:]') lines)"
else
    t_fail "--help unreadable (rc=$rc_help): $(head_bytes 120 "$tmp/e_help" | tr '\n' '; ')"
fi

# The control block: the entry line plus its continuations, up to the next
# 2-space command line (per_verb_help's column convention: continuations carry
# 25 leading spaces, so the next `^  [a-z]` line ends the block).
awk '/^  control <sock> <verb>/{f=1; print; next}
     f && /^  [a-z]/{exit}
     f' "$tmp/help.txt" > "$tmp/ctl_block"
if [ -s "$tmp/ctl_block" ] && head -1 "$tmp/ctl_block" | grep -q 'Steer a running'; then
    :
else
    t_fail "the --help control block was not found in the help text"
    t_fail "cannot continue"
    t_done
fi
verbs_present "$tmp/ctl_block" > "$tmp/ctl_block_v"
if set_eq block "$tmp/ctl_block_v"; then
    t_ok "--help control block names every codec verb (set of $nwant)"
else
    t_fail "--help control block misses verbs; has: $(tr '\n' ' ' < "$tmp/ctl_block_v")(codec: $want_s)"
fi
# Order in the block alone: the PRESENT verbs' first CUMULATIVE character
# offsets must be strictly increasing in codec order, so a re-order goes red
# here without the set cell's cooperation (B3: order asserted separately).
# Cumulative because the block wraps: a per-line column resets at each line
# end and "resume" on line 2 would sort before "pause" on line 1. A verb the
# set cell already counted missing (offset 0) is skipped, not double-punished.
order_ok=1
prev=-1
i=0
while [ $i -lt $nwant ]; do
    v=$(printf '%s\n' "$want" | sed -n "$((i+1))p")
    pos=$(awk -v v="$v" 'BEGIN{best=0; off=0}
        {p=index($0,v); if (p>0 && (best==0 || off+p<best)) best=off+p}
        {off+=length($0)+1}
        END{print best}' "$tmp/ctl_block")
    if [ "$pos" -ne 0 ] && [ "$pos" -le "$prev" ]; then
        order_ok=0
    elif [ "$pos" -ne 0 ]; then
        prev=$pos
    fi
    i=$((i+1))
done
if [ "$order_ok" -eq 1 ]; then
    t_ok "--help control block lists the present verbs in the codec's enum order"
else
    t_fail "--help control block is out of codec order (want: $want)"
fi

# The --control flag line: the `jichi control <sock> ...` recipe sits on its
# own continuation line of the flag's help.
flagline=$(grep -F 'jichi control <sock>' "$tmp/help.txt" | head -1)
if [ -z "$flagline" ]; then
    t_fail "the --help --control flag line was not found in the help text"
    t_fail "cannot continue"
    t_done
fi
printf '%s\n' "$flagline" > "$tmp/flagline"
verbs_present "$tmp/flagline" > "$tmp/flag_v"
if set_eq flag "$tmp/flag_v"; then
    t_ok "--help --control flag line names every codec verb (set of $nwant) [green control]"
else
    t_fail "--help --control flag line misses verbs; has: $(tr '\n' ' ' < "$tmp/flag_v")(codec: $want_s)"
fi

# --- surfaces 3+4: the control client's own errors ----------------------------
"$BIN" control < /dev/null 2>"$tmp/e_usage" > "$tmp/usage.txt"; rc_usage=$?
if [ "$rc_usage" -eq 2 ]; then
    t_ok "control with too few args exits 2 (usage on stderr)"
else
    t_fail "control with too few args exited $rc_usage (want 2): $(head_bytes 120 "$tmp/usage.txt" | tr '\n' '; ')"
fi
if [ -s "$tmp/e_usage" ]; then
    verbs_present "$tmp/e_usage" > "$tmp/usage_v"
    if set_eq usage "$tmp/usage_v"; then
        t_ok "control usage line names every codec verb (set of $nwant) [green control]"
    else
        t_fail "control usage line misses verbs; has: $(tr '\n' ' ' < "$tmp/usage_v")(codec: $want_s)"
    fi
else
    t_fail "the usage stderr is empty"
    t_fail "cannot continue"
    t_done
fi

"$BIN" control /nonexistent.sock notaverb < /dev/null 2>"$tmp/e_unknown" > "$tmp/unknown.txt"; rc_unknown=$?
if [ "$rc_unknown" -eq 2 ]; then
    t_ok "control with an unknown verb exits 2 (error on stderr)"
else
    t_fail "control with an unknown verb exited $rc_unknown (want 2): $(head_bytes 120 "$tmp/unknown.txt" | tr '\n' '; ')"
fi
unknown_line=$(grep -F 'unknown control verb' "$tmp/e_unknown" | head -1)
if [ -z "$unknown_line" ]; then
    t_fail "the unknown-verb error line was not found on stderr"
    t_fail "cannot continue"
    t_done
fi
printf '%s\n' "$unknown_line" > "$tmp/unknownline"
verbs_present "$tmp/unknownline" > "$tmp/unknown_v"
if set_eq unknown "$tmp/unknown_v"; then
    t_ok "the unknown-verb error names every codec verb (set of $nwant) [green control]"
else
    t_fail "the unknown-verb error misses verbs; has: $(tr '\n' ' ' < "$tmp/unknown_v")(codec: $want_s)"
fi

# --- surfaces 5+6: man/jichi.1 --------------------------------------------------
MAN="$SMOKE_ROOT/man/jichi.1"
if [ ! -f "$MAN" ]; then
    t_fail "the man page is missing ($MAN)"
    t_fail "cannot continue"
    t_done
fi
# de-roff first (man_page_lint's rule: the page writes every hyphen as \-, and
# a pattern on the raw source truncates \-\-control to --control).
sed 's/\\-/-/g' "$MAN" > "$tmp/man.txt"

# The recipe may wrap (the man page wraps the verb list across lines); read
# from the `jichi control <sock>` line through the line that closes it.
man_flag=$(awk '/jichi control <sock>/{f=1} f{print} f&&/\)$/{exit}' \
    "$tmp/man.txt")
if [ -z "$man_flag" ]; then
    t_fail "the man page's --control entry was not found"
    t_fail "cannot continue"
    t_done
fi
printf '%s\n' "$man_flag" > "$tmp/man_flagline"
verbs_present "$tmp/man_flagline" > "$tmp/man_flag_v"
if set_eq man_flag "$tmp/man_flag_v"; then
    t_ok "man page --control entry names every codec verb (set of $nwant)"
else
    t_fail "man page --control entry misses verbs; has: $(tr '\n' ' ' < "$tmp/man_flag_v")(codec: $want_s)"
fi

# The command entry: the lines after its `.B` title, up to the next roff
# request (the following entry's `.TP`).
awk '/^\.B control <sock> <verb>$/{f=1;next} f && /^\./{exit} f' \
    "$tmp/man.txt" > "$tmp/man_block"
if [ -s "$tmp/man_block" ] && head -1 "$tmp/man_block" | grep -q 'Steer a running'; then
    verbs_present "$tmp/man_block" > "$tmp/man_block_v"
    if set_eq man_block "$tmp/man_block_v"; then
        t_ok "man page control command entry names every codec verb (set of $nwant)"
    else
        t_fail "man page control command entry misses verbs; has: $(tr '\n' ' ' < "$tmp/man_block_v")(codec: $want_s)"
    fi
else
    t_fail "the man page's control command entry was not found"
    t_fail "cannot continue"
    t_done
fi

t_done
