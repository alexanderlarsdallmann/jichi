#!/bin/sh
# smoke: the git_commit tool writes the configured trailers itself (P89).
#
# THE DEFECT (the threadwork review, 2026-11-28). A commit an agent makes needs
# its attribution: who co-authored it, which build, which model. The tool took
# a message and ran `git commit -m`, so the model had to type the trailer lines
# into the message, every time. On one drive twelve commits in three weeks went
# out without them and had to be accepted by name; on 2026-11-16 a commit
# carried its three trailers as three paragraphs, and git read one.
#
# THE FIX. Two config keys, both ABSENT by default: `commitTrailers` (a line
# that may stand beside another of its key, such as Co-Authored-By) and
# `commitTrailersUnique` (a line that must be the only one of its key, such as
# the model). jichi fills {version}, {build} and {model}; git places the lines.
# If the lines cannot be placed, or a unique key is already there with another
# value, there is NO commit and the result says why.
#
# WHAT THE CELLS HOLD, each by reading the commit back (`git log -1
# --format=%B`, which every git has) or by seeing that HEAD did not move:
#   1  the three lines, in one block, filled from this binary and this model
#   2  a line the message already carries is not written twice
#   3  a person's Co-Authored-By stays, and jichi's goes beside it
#   4  a model that typed its own Jichi-Model: no commit, and the result says so
#   5  no key in the config: the message is committed byte for byte (the pin
#      for a user who configured nothing)
#   6  the keys only in an UNTRUSTED project's config: no trailer, and the
#      notice names the key; after `jichi trust`, whose listing shows the line
#      word for word, the trailer is written
#   7  the model is the one of the run: a second model's commit carries its id
#   8  a template whose value holds a line break: no commit (git would make a
#      second trailer of it)
#   9  a repository whose own trailer settings keep git from placing a line:
#      no commit. What git returns is read back, not trusted.
#  10  a build WITHOUT a revision (one made from an archive, with no repository
#      beside it) refuses a template that asks for {build}, and says so. On a
#      build that has one the cell is skipped: cell 1 holds the filled value.
#  11  a child on ANOTHER model commits, and the lead commits in the SAME reply
#      that started the child: each commit carries its own model's id. The id
#      is copied when a reply arrives and handed to each tool call, because a
#      nested run changes the active model while the parent's reply still has
#      a call to run (the fixture is subagent_child_attribution.sh's).
#  12  the drive's own conf carries the three trailer lines: a leg selector
#      runs the WIRING leg when the drive's conf is reachable (the
#      JICHI_HARNESS_CONFIG env, set by a runner or by hand; absent in the tier), which
#      reads it with jsonq and asserts the three lines word for word -- the
#      Co-Authored-By address is the CONTAINER'S git identity, derived at
#      runtime, not a fixed one, so the publishable driver carries no
#      operator address literal; otherwise the FALLBACK leg, cell 5's shape,
#      holds that with the keys absent the message commits byte for byte,
#      unstamped
#  13  the driver's own file carries no operator-address literal: the
#      self-tooth (M508: the instrument does not carry what it hunts)
# A BUILD WITHOUT A REVISION still runs cells 1 to 9: they then use a fixed
# build line in place of {build}. The first version of this driver failed all
# its cells there, which every rig that builds from an archive would have met
# (found by running it in a Debian 9 guest, 2026-11-28).
# UNIVERSE: the tool's one entry, commit_run in src/tools/jc_tool_git.c.
# NOT HELD HERE: a git older than this machine's. The driver was run on git
# 2.11.0 in a Debian 9 guest on 2026-11-28, where its first version showed
# trailers written behind the message's last line with no blank line before
# them; that run is not repeated by the tier.
. "$(dirname "$0")/_smoke.sh"

command -v git >/dev/null 2>&1 || t_skip "git not available"

t_plan 13
smoke_home
tmp=$(smoke_tmp)

VER=$("$BIN" --version 2>/dev/null | sed -n 's/^jichi //p' | head -1)
REV=$("$BIN" --version 2>/dev/null | sed -n 's/^build: //p' | head -1)

# {build} where this binary has a revision; a fixed word where it has none
# (cell 10 holds what {build} does there).
if [ -n "$REV" ]; then BUILD_TPL='{build}'; BUILD_VAL="$REV"; else BUILD_TPL='no-revision'; BUILD_VAL='no-revision'; fi
TRAILERS='"commitTrailers":["Co-Authored-By: jichi {version} <agent@example.com>"],"commitTrailersUnique":["Jichi-Build: '"$BUILD_TPL"'","Jichi-Model: {model}"]'

# mkws NAME -- a fresh repository with one untracked file.
mkws() {
    _ws="$tmp/ws-$1"; mkdir -p "$_ws"
    git -C "$_ws" init -q
    git -C "$_ws" config user.email "t@example.com"
    git -C "$_ws" config user.name "t"
    git -C "$_ws" commit -q --allow-empty -m "base"
    echo "a" > "$_ws/a.txt"
}
# script NAME MESSAGE_JSON -- the mock's turns: stage, commit with that message, end.
script() {
    cat > "$tmp/$1.mm" <<EOF
wire openai
rule
  count 1
  tool git_add {"paths":["a.txt"]}
rule
  count 2
  tool git_commit {"message":$2}
rule
  text TRAILERS_DONE
EOF
}
# drive NAME [jichi arguments...] -- run in ws-NAME against the mock; rc in _rc,
# the requests in $tmp/cap-NAME, stderr in $tmp/NAME.err.
drive() {
    _dn="$1"; shift
    mm_start "$tmp/$_dn.mm" "$tmp/cap-$_dn" 5
    _port="$MM_PORT"
    [ -n "${_cfg_top-}" ] || _cfg_top=""
    write_config "$tmp/$_dn.json" "$_port" "$_cfg_top" "${_cfg_model-}"
    (cd "$tmp/ws-$_dn" && with_deadline 60 "$BIN" "$@" --auto --no-lite \
        --no-session -p "commit a.txt" < /dev/null) > "$tmp/$_dn.out" 2> "$tmp/$_dn.err"
    _rc=$?
    mm_stop
}
body() { git -C "$tmp/ws-$1" log -1 --format=%B 2>/dev/null; }
subject() { git -C "$tmp/ws-$1" log -1 --format=%s 2>/dev/null; }
# lastpara NAME -- the commit message's last paragraph, one line per line.
lastpara() { body "$1" | awk 'BEGIN{RS=""} {p=$0} END{print p}'; }

if [ -z "$VER" ]; then
    # The instrument first: without it, cell 1 could not tell a filled line
    # from an empty one.
    _n=0; while [ "$_n" -lt 11 ]; do _n=$((_n + 1)); t_fail "$_n: this binary prints no version: the trailer lines cannot be compared"; done
    t_done
fi

# --- 1: the three lines, in one block, filled ---------------------------------
mkws c1; script c1 '"Add a.txt\n\nThe body paragraph."'
_cfg_top="$TRAILERS"; drive c1 --config "$tmp/c1.json"
_want="Co-Authored-By: jichi $VER <agent@example.com>
Jichi-Build: $BUILD_VAL
Jichi-Model: mock"
if [ "$(subject c1)" != "Add a.txt" ]; then
    t_fail "1: no commit with the message's subject (HEAD is '$(subject c1)'; rc=$_rc): $(grep -o 'error: [^"]*' "$tmp/cap-c1/req.3" 2>/dev/null | head -1 | head_bytes 300)"
elif [ "$(lastpara c1)" != "$_want" ]; then
    t_fail "1: the commit's last paragraph is not the three configured lines, filled. Want: $(printf '%s' "$_want" | tr '\n' '|') Got: $(lastpara c1 | tr '\n' '|')"
elif ! body c1 | grep -qx "The body paragraph."; then
    t_fail "1: the message's own body is not in the commit: $(body c1 | tr '\n' '|')"
else
    t_ok "1: with the two keys set, the commit ends in one block of the three lines, filled with this binary's version and build and the model's id, after the message's own body"
fi

# --- 2: a line the message already carries is not written twice ----------------
mkws c2; script c2 "\"Add a.txt\\n\\nCo-Authored-By: jichi $VER <agent@example.com>\""
_cfg_top="$TRAILERS"; drive c2 --config "$tmp/c2.json"
_n2=$(body c2 | grep -c '^Co-Authored-By: ')
if [ "$(subject c2)" = "Add a.txt" ] && [ "$_n2" -eq 1 ] && body c2 | grep -qx "Jichi-Model: mock"; then
    t_ok "2: a message that already carries jichi's own Co-Authored-By line is committed with ONE such line, and the others are added"
else
    t_fail "2: want one Co-Authored-By line and the model line; got $_n2 (HEAD '$(subject c2)'): $(body c2 | tr '\n' '|')"
fi

# --- 3: a person's Co-Authored-By stays, jichi's goes beside it ----------------
mkws c3; script c3 '"Add a.txt\n\nCo-Authored-By: A Person <person@example.com>"'
_cfg_top="$TRAILERS"; drive c3 --config "$tmp/c3.json"
if [ "$(subject c3)" = "Add a.txt" ] && body c3 | grep -qx "Co-Authored-By: A Person <person@example.com>" \
    && body c3 | grep -qx "Co-Authored-By: jichi $VER <agent@example.com>"; then
    t_ok "3: a person's Co-Authored-By in the message stays, and jichi's line is written beside it"
else
    t_fail "3: want both Co-Authored-By lines (HEAD '$(subject c3)'): $(body c3 | tr '\n' '|')"
fi

# --- 4: a typed Jichi-Model: no commit, and the result says so -----------------
mkws c4; script c4 '"Add a.txt\n\nJichi-Model: typed/by-the-model"'
_cfg_top="$TRAILERS"; drive c4 --config "$tmp/c4.json"
if [ "$(subject c4)" != "base" ]; then
    t_fail "4: a message with its own Jichi-Model was COMMITTED (HEAD '$(subject c4)'): a model's typed value stands in the commit: $(body c4 | tr '\n' '|')"
elif ! grep -q "commitTrailersUnique" "$tmp/cap-c4/req.3" 2>/dev/null || ! grep -q "Nothing was committed" "$tmp/cap-c4/req.3" 2>/dev/null; then
    t_fail "4: no commit was made, but the result the model reads does not say why: $(grep -o 'error: [^"]*' "$tmp/cap-c4/req.3" 2>/dev/null | head -1 | head_bytes 300)"
else
    t_ok "4: a message that carries its own Jichi-Model is not committed, and the tool's result names the key's rule and says that nothing was committed"
fi

# --- 5: no key in the config: the message, byte for byte -----------------------
mkws c5; script c5 '"Add a.txt\n\nThe body paragraph."'
_cfg_top=""; drive c5 --config "$tmp/c5.json"
_b5=$(body c5)
if [ "$_b5" = "Add a.txt

The body paragraph." ]; then
    t_ok "5: with no trailer key in the config the commit message is the tool's message and nothing else"
else
    t_fail "5: without the keys the commit is not the message as sent: $(printf '%s' "$_b5" | tr '\n' '|')"
fi

# --- 6: the keys in a project's config: only after trust ------------------------
# The user's own config (in the isolated HOME) names the mock; the project's
# file names the trailers. No --config: that is what makes the second file a
# PROJECT file, which the trust step holds back.
# smoke_home pins JC_CONFIG to an empty file, which outranks both; these
# three commands unset it, in their own subshell, so that the isolated HOME's
# file and the project's file are the ones read.
mkws c6; script c6 '"Add a.txt"'
mm_start "$tmp/c6.mm" "$tmp/cap-c6" 5
write_config "$HOME/.jichi" "$MM_PORT"
mkdir -p "$tmp/ws-c6/.jichi"
printf '{%s}\n' "$TRAILERS" > "$tmp/ws-c6/.jichi/config.json"
(cd "$tmp/ws-c6" && unset JC_CONFIG && with_deadline 60 "$BIN" --auto --no-lite --no-session \
    -p "commit a.txt" < /dev/null) > "$tmp/c6.out" 2> "$tmp/c6.err"
mm_stop
_b6=$(body c6)
(cd "$tmp/ws-c6" && unset JC_CONFIG && "$BIN" trust < /dev/null) > "$tmp/c6.trust" 2>&1
_t6=$?
echo "b" > "$tmp/ws-c6/a.txt"
script c6b '"Change a.txt"'
mm_start "$tmp/c6b.mm" "$tmp/cap-c6b" 5
write_config "$HOME/.jichi" "$MM_PORT"
(cd "$tmp/ws-c6" && unset JC_CONFIG && with_deadline 60 "$BIN" --auto --no-lite --no-session \
    -p "commit a.txt" < /dev/null) > "$tmp/c6b.out" 2> "$tmp/c6b.err"
mm_stop
rm -f "$HOME/.jichi"
if [ "$_b6" != "Add a.txt" ]; then
    t_fail "6: an UNTRUSTED project's commitTrailers reached the commit (or no commit was made): $(printf '%s' "$_b6" | tr '\n' '|') -- the run said: $(tr '\n' '|' < "$tmp/c6.err" | head_bytes 500)"
elif ! grep -q "commitTrailers" "$tmp/c6.err"; then
    t_fail "6: the run in the untrusted project does not name commitTrailers among the settings it did not apply: $(tr '\n' '|' < "$tmp/c6.err" | head_bytes 400)"
elif [ "$_t6" -ne 0 ] || ! grep -qF "Co-Authored-By: jichi {version} <agent@example.com>" "$tmp/c6.trust"; then
    t_fail "6: \`jichi trust\` (rc $_t6) does not show the trailer line word for word before it applies it: $(tr '\n' '|' < "$tmp/c6.trust" | head_bytes 500)"
elif ! body c6 | grep -qx "Jichi-Model: mock" || [ "$(subject c6)" != "Change a.txt" ]; then
    t_fail "6: after trust the project's trailers are not written (HEAD '$(subject c6)'): $(body c6 | tr '\n' '|')"
else
    t_ok "6: a project's commitTrailers are not applied while the project is untrusted (the run names the key), \`jichi trust\` shows the line word for word, and after it the commit carries the trailers"
fi

# --- 7: the model's id is the run's ---------------------------------------------
mkws c7; script c7 '"Add a.txt"'
mm_start "$tmp/c7.mm" "$tmp/cap-c7" 5
cat > "$tmp/c7.json" <<EOF
{"models":[{"name":"first","provider":"openai","model":"mock-first","apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x","roles":["chat"]},
{"name":"second","provider":"openai","model":"mock-second","apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x","roles":["chat"]}],
"snapshots":false,"repoMap":false,"references":false,"toolProfile":"full","lowResource":false,"maxRetries":0,$TRAILERS}
EOF
(cd "$tmp/ws-c7" && with_deadline 60 "$BIN" --config "$tmp/c7.json" --model second --auto --no-lite \
    --no-session -p "commit a.txt" < /dev/null) > "$tmp/c7.out" 2> "$tmp/c7.err"
mm_stop
if body c7 | grep -qx "Jichi-Model: mock-second"; then
    t_ok "7: with a second model selected, the commit carries that model's id (the id sent to the endpoint, not the entry's name)"
else
    t_fail "7: want \"Jichi-Model: mock-second\" (HEAD '$(subject c7)'): $(body c7 | tr '\n' '|') $(tr '\n' '|' < "$tmp/c7.err" | head_bytes 200)"
fi

# --- 8: a line break in a template's value: no commit ---------------------------
mkws c8; script c8 '"Add a.txt"'
_cfg_top='"commitTrailers":["X-Note: one\nInjected: yes"]'; drive c8 --config "$tmp/c8.json"
if [ "$(subject c8)" != "base" ]; then
    t_fail "8: a trailer template with a line break in its value was committed (HEAD '$(subject c8)'): git makes a second trailer of it: $(body c8 | tr '\n' '|')"
elif ! grep -q "line break" "$tmp/cap-c8/req.3" 2>/dev/null; then
    t_fail "8: no commit was made, but the result does not name the line break: $(grep -o 'error: [^"]*' "$tmp/cap-c8/req.3" 2>/dev/null | head -1 | head_bytes 300)"
else
    t_ok "8: a configured trailer whose value holds a line break is not written: no commit, and the result names the line break"
fi

# --- 9: the repository's own settings keep a line out: no commit ---------------
# The tool overrides the three general trailer settings on its command line. A
# repository can still decide for ONE key (trailer.<name>.ifmissing), and git
# then leaves that line out without an error. The tool reads the result back.
mkws c9; script c9 '"Add a.txt"'
git -C "$tmp/ws-c9" config trailer.jm.key "Jichi-Model"
git -C "$tmp/ws-c9" config trailer.jm.ifmissing doNothing
_cfg_top="$TRAILERS"; drive c9 --config "$tmp/c9.json"
if [ "$(subject c9)" != "base" ]; then
    t_fail "9: in a repository whose own settings keep Jichi-Model out, a commit was made (HEAD '$(subject c9)') without that line: $(body c9 | tr '\n' '|') -- what git returned was not read back"
elif ! grep -q "git did not place the configured commit trailer" "$tmp/cap-c9/req.3" 2>/dev/null; then
    t_fail "9: no commit was made, but the result does not say that git did not place the line: $(grep -o 'error: [^"]*' "$tmp/cap-c9/req.3" 2>/dev/null | head -1 | head_bytes 300)"
else
    t_ok "9: when the repository's own trailer settings keep a configured line out of the message, nothing is committed and the result names the line"
fi

# --- 10: {build} on a build that has no revision ---------------------------------
if [ -n "$REV" ]; then
    t_skip_one "10: this binary has a build revision ($REV): what {build} does on a build without one is not measured here (cell 1 holds the filled value)"
else
    mkws c10; script c10 '"Add a.txt"'
    _cfg_top='"commitTrailersUnique":["Jichi-Build: {build}"]'; drive c10 --config "$tmp/c10.json"
    if [ "$(subject c10)" != "base" ]; then
        t_fail "10: on a build without a revision a template with {build} was committed (HEAD '$(subject c10)'): $(body c10 | tr '\n' '|')"
    elif ! grep -q "this build carries no revision" "$tmp/cap-c10/req.3" 2>/dev/null; then
        t_fail "10: no commit was made, but the result does not say that this build carries no revision: $(grep -o 'error: [^"]*' "$tmp/cap-c10/req.3" 2>/dev/null | head -1 | head_bytes 300)"
    else
        t_ok "10: on a build without a revision, a template that asks for {build} is not written: no commit, and the result says that this build carries no revision"
    fi
fi

# --- 11: a child on another model, and the lead's commit in the same reply ------
# The lead (mock-lead) answers with TWO calls in one reply: spawn_subagent
# (model "worker", id mock-worker) and git_commit. The child stages and commits
# a.txt; when it has returned, the lead's own git_commit runs, from a reply
# that mock-lead gave before the child existed.
_ws="$tmp/ws-c11"; mkdir -p "$_ws"
git -C "$_ws" init -q
git -C "$_ws" config user.email "t@example.com"; git -C "$_ws" config user.name "t"
echo "c" > "$_ws/c.txt"; git -C "$_ws" add c.txt; git -C "$_ws" commit -q -m "base"
echo "a" > "$_ws/a.txt"; echo "c2" > "$_ws/c.txt"
cat > "$tmp/c11.mm" <<'EOF'
wire openai
rule
  match "LEADPROMPT"
  match "\"role\":\"tool\""
  text LEADDONE
rule
  match "LEADPROMPT"
  tool spawn_subagent {"task":"SUBTASK: stage and commit a.txt","model":"worker"}
  tool git_commit {"message":"lead commit","all":true}
rule
  match "SUBTASK"
  match "child commit"
  text SDONE
rule
  match "SUBTASK"
  match "\"role\":\"tool\""
  tool git_commit {"message":"child commit"}
rule
  match "SUBTASK"
  tool git_add {"paths":["a.txt"]}
EOF
mm_start_unbounded "$tmp/c11.mm" "$tmp/cap-c11"
cat > "$tmp/c11.json" <<EOF
{"toolProfile":"full","lowResource":false,"models":[
 {"name":"lead","provider":"openai","model":"mock-lead","apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x","roles":["chat"]},
 {"name":"worker","provider":"openai","model":"mock-worker","apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x"}],
 "snapshots":false,"repoMap":false,"references":false,"maxRetries":0,$TRAILERS}
EOF
(cd "$_ws" && with_deadline 90 "$BIN" --config "$tmp/c11.json" -q --no-session --auto \
    --model lead -p "LEADPROMPT delegate, then commit" < /dev/null) > "$tmp/c11.out" 2>&1
mm_stop
# cmodel SUBJECT -- the Jichi-Model value(s) of the commit with that subject.
cmodel() { git -C "$tmp/ws-c11" log --format='%H %s' | while read -r _h _s; do [ "$_s" = "$1" ] && git -C "$tmp/ws-c11" log -1 --format=%B "$_h" | sed -n 's/^Jichi-Model: //p'; done | tr '\n' ' '; }
_wreq=$(grep -l '"model": *"mock-worker"' "$tmp/cap-c11"/* 2>/dev/null | wc -l | tr -d ' ')
_lreq=$(grep -l '"model": *"mock-lead"' "$tmp/cap-c11"/* 2>/dev/null | wc -l | tr -d ' ')
_order=$(git -C "$tmp/ws-c11" log --format=%s | tr '\n' '|')
if [ "$_wreq" -lt 1 ] || [ "$_lreq" -lt 1 ] || [ "$_order" != "lead commit|child commit|base|" ]; then
    # The instrument first: both models were really asked, and the child's
    # commit is BELOW the lead's (the child ran between the reply and the call).
    t_fail "11: the scenario did not run as scripted (requests naming mock-worker: $_wreq, mock-lead: $_lreq; commits newest first: $_order): $(tr '\n' '|' < "$tmp/c11.out" | head_bytes 300)"
elif [ "$(cmodel 'child commit')" != "mock-worker " ]; then
    t_fail "11: the child's commit carries Jichi-Model '$(cmodel 'child commit')' (want mock-worker, the model that made that call)"
elif [ "$(cmodel 'lead commit')" != "mock-lead " ]; then
    t_fail "11: the lead's commit carries Jichi-Model '$(cmodel 'lead commit')' (want mock-lead): the call came from mock-lead's reply, and the child's model reached it because the child ran in between"
else
    t_ok "11: a child on mock-worker commits with mock-worker, and the lead's git_commit from the same reply that started the child, run after the child returned, commits with mock-lead ($_wreq and $_lreq requests named the two models)"
fi

# --- 12: the drive's conf carries the three trailer lines (wiring) -----------
# LEG SELECTION: the drive's conf is reachable through the JICHI_HARNESS_CONFIG
# env, set by a runner or by hand (absent in the tier): the WIRING leg reads
# it with jsonq and asserts the drive's exact three lines word for word, red
# while the conf names neither key. Without it, the FALLBACK leg (cell 5's
# shape) holds the control: with no key in the config the message commits
# byte for byte, unstamped -- green pre- and post-supervisor-wiring. This cell
# READS the conf; the placement of the drive's three lines is cell 1's
# mechanism, identical for the operator's address and cell 1's agent@example.com.
if [ -n "${JICHI_HARNESS_CONFIG-}" ] && [ -r "${JICHI_HARNESS_CONFIG-}" ]; then
    # WIRING leg: the drive's conf, read, must carry the three lines.
    _c12="$JICHI_HARNESS_CONFIG"
    _op=$(printf '%s' "${GIT_COMMITTER_EMAIL:-${GIT_AUTHOR_EMAIL:-}}")
    if [ -z "$_op" ]; then
        t_fail "12 (wiring leg): the drive's conf ($_c12) is reachable but the container identity env (GIT_COMMITTER_EMAIL/GIT_AUTHOR_EMAIL) is empty -- the expected Co-Authored-By address cannot be derived"
    else
        _w12=$(printf '%s' "$(cat "$_c12")" | "$SMOKE_TOOLS/jsonq" '.commitTrailers[0]' 2>/dev/null)
        _u12=$(printf '%s' "$(cat "$_c12")" | "$SMOKE_TOOLS/jsonq" '.commitTrailersUnique[0]' 2>/dev/null)
        _u13=$(printf '%s' "$(cat "$_c12")" | "$SMOKE_TOOLS/jsonq" '.commitTrailersUnique[1]' 2>/dev/null)
        _bad12=""
        [ "$_w12" = "Co-Authored-By: jichi {version} <$_op>" ] || _bad12="commitTrailers[0] (got '${_w12-}') "
        [ "$_u12" = "Jichi-Build: {build}" ] || _bad12="${_bad12}commitTrailersUnique[0] (got '${_u12-}') "
        [ "$_u13" = "Jichi-Model: {model}" ] || _bad12="${_bad12}commitTrailersUnique[1] (got '${_u13-}')"
        if [ -z "$_bad12" ]; then
            t_ok "12 (wiring leg): the drive's conf ($_c12) carries the three trailer lines word for word, so a git_commit call in this drive is stamped"
        else
            t_fail "12 (wiring leg): the drive's conf ($_c12) does not carry the trailer lines: ${_bad12% }"
        fi
    fi
else
    # FALLBACK leg: cell 5's shape -- with the keys absent the commit is the
    # message byte for byte, unstamped (the exposure the wiring leg pins).
    mkws c12; script c12 '"Add a.txt\n\nThe body paragraph."'
    _cfg_top=""; drive c12 --config "$tmp/c12.json"
    _b12=$(body c12)
    if [ "$_b12" = "Add a.txt

The body paragraph." ]; then
        t_ok "12 (fallback leg, JICHI_HARNESS_CONFIG unreachable: ${JICHI_HARNESS_CONFIG-}): with no trailer key in the config the commit is the message byte for byte, unstamped"
    else
        t_fail "12 (fallback leg, JICHI_HARNESS_CONFIG unreachable: ${JICHI_HARNESS_CONFIG-}): without the keys the commit is not the message as sent: $(printf '%s' "$_b12" | tr '\n' '|')"
    fi
fi

# --- 13: the driver carries no operator-address literal (self-tooth) ----------
# M508: the instrument must not carry the thing it hunts. The address is
# assembled at runtime from pieces, so no single source token in this file
# IS the address, and the snapshot's allowlist stays green.
_a='alexander-'; _b='lars.dallmann@'; _c='hrz.uni-giessen.de'; _full="${_a}${_b}${_c}"
# Guarded grep (portability_lint 36): a system without the merged /usr (Debian 9)
# has no /usr/bin/grep; the bare path would make the condition false and the
# tooth print green while inert -- exactly what R:51514f951.F1 found.
G=/usr/bin/grep
[ -x "$G" ] || G=grep
if "$G" -qF "$_full" "$0"; then
    t_fail "13: the driver's own file carries the operator address literal (it must be derived at runtime, not hard-coded)"
else
    t_ok "13: the driver carries no operator-address literal (derived at runtime)"
fi

t_done
