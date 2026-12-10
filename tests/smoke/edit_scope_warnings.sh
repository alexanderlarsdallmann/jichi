#!/bin/sh
# smoke: --edit-scope warns at parse time about a pattern that can match no
# file in the workspace -- an absolute one (card [125]) or one holding
# whitespace -- and stays quiet about a pattern that works.
#
# THE DEFECT. jc_env_path_in_scope makes a workspace path root-relative
# (jc_env_relpath) before it matches the globs, so an ABSOLUTE pattern such as
# '/tmp/ws/**' never meets a file in the workspace: every write is refused as
# out of scope, and nothing said why. Reproduced in SV:2337 (j) on the pinned
# binary 0e301f54: absolute 3/3 refused, '**' 3/3 written; the drive's
# review.sh passed an absolute pattern until then. main.c already warned about
# a pattern holding whitespace, and no driver checked that warning either.
#
#   1  an absolute pattern (the workspace's own path + /**): the warning names it
#      and says it is absolute
#   2  ... and the effect it predicts: the in-workspace write is refused
#   3  control '**': the write lands and neither warning is printed
#   4  a pattern holding whitespace: the existing warning is printed
# Every cell is one headless turn against the mock model, which asks for one
# write_file of a.txt and then answers "done".
. "$(dirname "$0")/_smoke.sh"

t_plan 4
smoke_home
tmp=$(smoke_tmp)

# es_run SCOPE -> runs one turn with `--edit-scope SCOPE` in a fresh workspace;
# sets $ws (the workspace) and leaves stderr in $tmp/err. In SCOPE, @WS@ stands
# for the workspace's absolute path.
es_run() {
    ws=$(smoke_tmp)
    es_scope=$(printf '%s\n' "$1" | sed "s#@WS@#$ws#")
    cat > "$tmp/replies.mm" <<EOF
wire openai
rule
  count 1
  tool write_file {"path":"a.txt","content":"hello"}
rule
  text done
EOF
    mm_start "$tmp/replies.mm" "$tmp"
    write_config "$tmp/config.json" "$MM_PORT"
    (cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config.json" \
        --no-session --auto --edit-scope "$es_scope" -p "write a.txt" < /dev/null) \
        > "$tmp/out" 2> "$tmp/err"
    mm_stop
}

# ---- 1 and 2: an absolute pattern naming the workspace itself, the mistake the
# drive's review.sh made: even the workspace's own absolute path matches nothing.
es_run '@WS@/**'
if grep -q -F "warning: --edit-scope pattern '$ws/**' is absolute" "$tmp/err"; then
    t_ok "an absolute pattern is named at parse time, as absolute"
else
    t_fail "no absolute-pattern warning; stderr: $(tr '\n' ' ' < "$tmp/err")"
fi
if [ ! -f "$ws/a.txt" ]; then
    t_ok "the effect the warning predicts: the in-workspace write was refused"
else
    t_fail "a.txt was written under an absolute pattern -- the warning's claim is false"
fi

# ---- 3: control, '**'
es_run '**'
if [ -f "$ws/a.txt" ] && ! grep -q 'warning: --edit-scope' "$tmp/err"; then
    t_ok "control: '**' writes a.txt and prints no --edit-scope warning"
else
    t_fail "control: written=$([ -f "$ws/a.txt" ] && echo yes || echo no); stderr: $(tr '\n' ' ' < "$tmp/err")"
fi

# ---- 4: a pattern holding whitespace
es_run 'src/** docs/**'
if grep -q "warning: --edit-scope pattern 'src/\*\* docs/\*\*' contains whitespace" "$tmp/err"; then
    t_ok "a pattern holding whitespace is named at parse time"
else
    t_fail "no whitespace-pattern warning; stderr: $(tr '\n' ' ' < "$tmp/err")"
fi

t_done
