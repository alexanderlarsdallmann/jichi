#!/bin/sh
# smoke: M1260 (SV:1311, card [202]) /learn tells a self-learner what it is,
# and the untrusted-project refusals say what happened.
#
# ONE driver, one mockmodel per leg, untrusted scratch projects (no
# config.json in the ws = untrusted -- the project_command_trust.sh idiom),
# headless `jichi -p ... < /dev/null`:
#
# CHECKED per cell:
#   1: untrusted cmd `read: @missing.md` -> the prompt says
#      "file not found in the workspace" (was: "file outside the workspace")
#   2: untrusted cmd `read: @.jichi` (a directory) -> "not a regular file"
#   3: untrusted cmd `read: @/etc/hostname` (outside root) -> STILL
#      "file outside the workspace" (M994 kept byte-for-byte)
#   4: untrusted cmd with TWO !` lines -> EXACTLY ONE stderr notice line
#      matching "shell line(s) not run: this project is not trusted",
#      carrying "2" and "jichi trust"; the model was still called
#   5: untrusted cmd with NO ! lines -> no notice line at all
#   6: trusted control (project config + `jichi trust`) -> the ! line DOES
#      run (sentinel file) and no notice is printed
#   7: scaffolded learn (`jichi init` in its own ws, then `jichi -p /learn`)
#      -> stderr names the saved file (.jichi/lessons.draft.md), carries
#      `jichi learn apply` and `jichi guide learner`; the file exists on
#      disk with the mock's text
#   8: `jichi init`'s .jichi/commands/learn.md description says FOR THE AGENT
#
# NOT CHECKED: the TUI path shares the same expand + notice code but is not
# driven here (no pty leg).

. "$(dirname "$0")/_smoke.sh"

t_plan 8
smoke_home
tmp="$HOME"  # smoke_home already created it
ws_root="$tmp/ws"
mkdir -p "$ws_root"

# chat_count DIR -- number of captured requests (one POST per -p run here)
chat_count() {
    _cc_dir=$1
    _cc_n=0
    if [ -d "$_cc_dir" ]; then
        _cc_n=$(find "$_cc_dir" -type f -name 'req.*' 2>/dev/null | wc -l | tr -d '[:space:]')
    fi
    printf '%s' "$_cc_n"
}

# One catch-all reply; the body is the marker cell 7 looks for on disk.
cat > "$tmp/replies.mm" <<'EOF'
wire openai
rule
  text LESSON_DRAFT_BODY
EOF

# ==========================================================================
# LEG A (cells 1-3): the untrusted @path branch, one mock for all three.
# ==========================================================================
mkdir -p "$tmp/cap1"
mm_start "$tmp/replies.mm" "$tmp/cap1"
_p=$MM_PORT
write_config "$HOME/.jichi" "$_p"
unset JC_CONFIG

# --- cell 1: the file does not exist and is INSIDE the workspace -----------
ws1="$ws_root/one"
mkdir -p "$ws1/.jichi/commands"
printf 'read: @missing.md\n' > "$ws1/.jichi/commands/read.md"
(cd "$ws1" && with_deadline 60 "$BIN" -p '/read' </dev/null) \
    > "$tmp/1.out" 2> "$tmp/1.err"
if [ "$(chat_count "$tmp/cap1")" -ne 1 ]; then
    t_fail "cell 1: expected exactly one model call, saw $(chat_count "$tmp/cap1")"
elif grep -q 'file not found in the workspace' "$tmp/cap1/req.1" 2>/dev/null \
     && ! grep -q 'file outside the workspace' "$tmp/cap1/req.1" 2>/dev/null; then
    t_ok "cell 1: a missing in-workspace file says 'file not found in the workspace'"
else
    t_fail "cell 1: the prompt lacks 'file not found in the workspace' or still says 'file outside the workspace'"
fi

# --- cell 2: the path EXISTS but is a directory -----------------------------
ws2="$ws_root/two"
mkdir -p "$ws2/.jichi/commands"
printf 'read: @.jichi\n' > "$ws2/.jichi/commands/read.md"
(cd "$ws2" && with_deadline 60 "$BIN" -p '/read' </dev/null) \
    > "$tmp/2.out" 2> "$tmp/2.err"
if [ "$(chat_count "$tmp/cap1")" -ne 2 ]; then
    t_fail "cell 2: expected a second model call, saw $(chat_count "$tmp/cap1")"
elif grep -q 'not a regular file' "$tmp/cap1/req.2" 2>/dev/null \
     && ! grep -q 'file outside the workspace' "$tmp/cap1/req.2" 2>/dev/null; then
    t_ok "cell 2: a directory says 'not a regular file'"
else
    t_fail "cell 2: the prompt lacks 'not a regular file' or still says 'file outside the workspace'"
fi

# --- cell 3 (control): OUTSIDE the root keeps the M994 text ----------------
ws3="$ws_root/three"
mkdir -p "$ws3/.jichi/commands"
printf 'read: @/etc/hostname\n' > "$ws3/.jichi/commands/read.md"
(cd "$ws3" && with_deadline 60 "$BIN" -p '/read' </dev/null) \
    > "$tmp/3.out" 2> "$tmp/3.err"
if [ "$(chat_count "$tmp/cap1")" -ne 3 ]; then
    t_fail "cell 3: expected a third model call, saw $(chat_count "$tmp/cap1")"
elif grep -q 'file outside the workspace: not read (the project is not trusted)' \
        "$tmp/cap1/req.3" 2>/dev/null; then
    t_ok "cell 3: an outside-root file still says 'file outside the workspace' (M994)"
else
    t_fail "cell 3: the outside-root refusal text changed"
fi
mm_stop

# ==========================================================================
# LEG B (cells 4-5): the refused-`!`-lines notice to the operator.
# ==========================================================================
mkdir -p "$tmp/cap2"
mm_start "$tmp/replies.mm" "$tmp/cap2"
_p=$MM_PORT
write_config "$HOME/.jichi" "$_p"
unset JC_CONFIG

# --- cell 4: TWO refused ! lines -> ONE notice line, count 2, model ran ----
ws4="$ws_root/four"
mkdir -p "$ws4/.jichi/commands"
cat > "$ws4/.jichi/commands/shell2.md" <<'EOF'
a: !`echo 1`
b: !`echo 2`
EOF
(cd "$ws4" && with_deadline 60 "$BIN" -p '/shell2' </dev/null) \
    > "$tmp/4.out" 2> "$tmp/4.err"
_n4=$(grep -c 'shell line(s) not run: this project is not trusted' \
       "$tmp/4.err" 2>/dev/null | tr -d '[:space:]')
[ -n "$_n4" ] || _n4=0
if [ "$(chat_count "$tmp/cap2")" -lt 1 ]; then
    t_fail "cell 4: the run never called the model"
elif [ "$_n4" -ne 1 ]; then
    t_fail "cell 4: expected exactly one refusal notice line on stderr, saw $_n4"
elif ! grep -qF '2 shell line(s) not run' "$tmp/4.err" \
     || ! grep -q 'jichi trust' "$tmp/4.err"; then
    t_fail "cell 4: the notice line lacks the count '2' or 'jichi trust'"
else
    t_ok "cell 4: one notice line for two refused shell lines, count + jichi trust"
fi

# --- cell 5 (control): no ! lines -> no notice line -------------------------
ws5="$ws_root/five"
mkdir -p "$ws5/.jichi/commands"
printf 'read: @missing.md\n' > "$ws5/.jichi/commands/plain.md"
(cd "$ws5" && with_deadline 60 "$BIN" -p '/plain' </dev/null) \
    > "$tmp/5.out" 2> "$tmp/5.err"
if [ "$(chat_count "$tmp/cap2")" -lt 2 ]; then
    t_fail "cell 5: the run never called the model"
elif grep -q 'shell line(s) not run' "$tmp/5.err" 2>/dev/null; then
    t_fail "cell 5: a command with no refused shell lines printed a notice"
else
    t_ok "cell 5: no notice when no shell line was refused"
fi
mm_stop

# ==========================================================================
# LEG C (cell 6): the trusted control -- the shell runs, no notice.
# ==========================================================================
mkdir -p "$tmp/cap3"
mm_start "$tmp/replies.mm" "$tmp/cap3"
_p=$MM_PORT
unset JC_CONFIG

ws6="$ws_root/six"
mkdir -p "$ws6/.jichi/commands" "$ws6/local"
cat > "$ws6/.jichi/commands/sent.md" <<'EOF'
t: !`touch sentinel.txt`
EOF
write_config "$ws6/local/config.json" "$_p"
# Trust the project config (project_command_trust.sh LEG B idiom), then run.
(cd "$ws6" && with_deadline 60 "$BIN" trust </dev/null) > "$tmp/6.trust" 2>&1
(cd "$ws6" && with_deadline 60 "$BIN" -p '/sent' </dev/null) \
    > "$tmp/6.out" 2> "$tmp/6.err"
if [ "$(chat_count "$tmp/cap3")" -lt 1 ]; then
    t_fail "cell 6: the trusted run never called the model"
elif [ ! -f "$ws6/sentinel.txt" ]; then
    t_fail "cell 6: the shell line did not run in a trusted project"
elif grep -q 'shell line(s) not run' "$tmp/6.err" 2>/dev/null; then
    t_fail "cell 6: a trusted project printed a refusal notice"
else
    t_ok "cell 6: trusted project runs the shell line and prints no notice"
fi
mm_stop

# ==========================================================================
# LEG D (cells 7-8): the scaffolded learn command tells the learner what it is.
# ==========================================================================
ws7="$ws_root/learn"
mkdir -p "$ws7"
(cd "$ws7" && with_deadline 30 "$BIN" init </dev/null) \
    > "$tmp/7.init" 2>&1

mkdir -p "$tmp/cap4"
mm_start "$tmp/replies.mm" "$tmp/cap4"
_p=$MM_PORT
write_config "$HOME/.jichi" "$_p"
unset JC_CONFIG
(cd "$ws7" && with_deadline 60 "$BIN" --auto -p '/learn' </dev/null) \
    > "$tmp/7.out" 2> "$tmp/7.err"
if [ "$(chat_count "$tmp/cap4")" -lt 1 ]; then
    t_fail "cell 7: the /learn run never called the model"
elif ! grep -q '\.jichi/lessons\.draft\.md' "$tmp/7.err" 2>/dev/null \
     || ! grep -q 'jichi learn apply' "$tmp/7.err" 2>/dev/null \
     || ! grep -q 'jichi guide learner' "$tmp/7.err" 2>/dev/null; then
    t_fail "cell 7: stderr does not name the draft file / carry both learn phrases"
elif [ ! -f "$ws7/.jichi/lessons.draft.md" ] \
     || ! grep -q 'LESSON_DRAFT_BODY' "$ws7/.jichi/lessons.draft.md"; then
    t_fail "cell 7: the draft file is missing on disk or lacks the mock's text"
else
    t_ok "cell 7: /learn names the saved draft, both phrases, file on disk"
fi
mm_stop

# --- cell 8: the scaffold's description says FOR THE AGENT -----------------
if grep -q 'FOR THE AGENT' "$ws7/.jichi/commands/learn.md" 2>/dev/null; then
    t_ok "cell 8: the scaffolded learn description says FOR THE AGENT"
else
    t_fail "cell 8: the scaffolded learn description lacks 'FOR THE AGENT'"
fi

t_done
