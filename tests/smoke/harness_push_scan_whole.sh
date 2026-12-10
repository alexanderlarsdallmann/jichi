#!/bin/sh
# smoke: the key scans of the three host pushes (`mirror push`, `push backlog`,
# `push records`) read ALL of what the push sends, or they refuse. A scan
# that reads a part and says "0 with a secret" is the worst result a scan can
# give: the secret leaves the host under a line that says it was looked for.
#
# THE RED THIS IS HELD BY (master a0578ec14, 2026-12-04, each by effect: the
# push exits 0 and the canary is in the stand-in remote afterwards):
#   - `mirror push` read the NAMES of the pushed files from the object listing.
#     The listing names each object once, and only a NEW object: a file whose
#     content the remote already has (a renamed file, a copy, a second empty
#     file) stands in it under no name. Cell 2.
#   - `mirror push` kept the pushed commits in a set that holds 48. The
#     message of the 49th and of every later commit was never read, and the
#     report line said "in 48 commit(s)" for a push of sixty. Cells 3 and 4.
#   - every read of ONE object is a capture with a cap (64 MiB; 8 MiB for the
#     records push's commits and directories), and nothing asked whether the
#     capture was cut: the scan searched the part it had. Cells 5 to 9.
#
# WHAT IS CHECKED -- 11 cells, one t_ok/t_fail each. Each cell has a fixture
# of its own (its own rehearsal, or its own clone of the records repo with
# its own origin), so that a commit one cell refuses is in no later cell's
# range, and a push that lands in one cell moves no other cell's remote.
#   `mirror push`:
#    1. a secret in the NAME of a file with new content: refused, the remote
#       unchanged, the secret not printed. (Green on a0578ec14: the pin of
#       what was there.)
#    2. a file that the remote already has is RENAMED to a name that holds
#       the secret: refused, the remote unchanged.
#    3. sixty new commits, the secret in the MESSAGE of the oldest: refused,
#       the remote unchanged.
#    4. sixty clean commits land, and the report line counts sixty.
#    5. a commit whose message is longer than the scan's read of one object,
#       the secret in its last line: refused, and the refusal says the object
#       is larger than the scan reads.
#   `push backlog`:
#    6. the same commit as one step: refused (exit 1, the `stop` line, no
#       `done`), the remote unchanged.
#   `push records`:
#    7. a file of 65 MiB, the secret in its last line: refused, the path
#       named, the refusal says larger than the scan reads.
#    8. a commit with the long message of cell 5: refused in the same words.
#    9. a commit with a message of 9 MiB, the secret in its last line:
#       refused as CONTAINING A SECRET (it is read whole).
#   10. a file of 63 MiB with the secret in its last line: refused as
#       containing a secret, the path named. The control of cell 7: under the
#       bound a file is read to its end.
#   11. a clean file of 63 MiB LANDS. The control of cells 7 and 10: a large
#       file is not refused for being large.
#
# THE SIZES are the real ones: the binary the tier built, files and messages
# as long as the caps, no lowered build. The long message is 66 MiB of text
# lines made by awk; the large files are zeros from /dev/zero and one last
# line. MEASURED on M2 (the review machine), 2026-12-04: the driver takes
# 9 s alone on a fast disk and needs about 400 MB under $SMOKE_TMP; it is in
# run.sh's 120 s list for that reason.
#
# THE FIXTURES. For the mirror push and the backlog: `init rehearsal`
# (team/, mirror.git, standin.git as the remote) from a one-commit source
# repo, the remote seeded with the base main; the backlog's push.git is a
# bare clone of the mirror with the tracking ref set, as in
# harness_push_backlog.sh. For the records push: a bare origin and a records
# repo on its orphan branch with the stored config copy beside it, as in
# harness_push_records.sh. modelKeyFile holds a random canary; gitTokenFile a
# DISTINCT fixed fake of 40 hex digits (never a real key; a leaked canary can
# be attributed to this driver by its value).
#
# Runs the tree's binary by path ($HBIN), and "$BIN" once for smoke_lint
# check 5. No timeout wrapper: the pushes are local.
. "$(dirname "$0")/_smoke.sh"

command -v git >/dev/null 2>&1 || t_skip "git not available"
command -v awk >/dev/null 2>&1 || t_skip "awk not available"

t_plan 11
smoke_home
tmp=$(smoke_tmp)

"$BIN" --version > "$tmp/binv" 2>/dev/null

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HBIN="${JC_SMOKE_HBIN:-$ROOT/jichi-harness}"

unset JICHI_HARNESS_DIR JICHI_HARNESS_MODEL_KEY_FILE JICHI_HARNESS_GIT_TOKEN_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_CLONE_PROTECTION_ACTIVE=0

PFX=drive/x-test
TOKEN_CANARY="5c1d9e7a3b0f8264ad1c7e9b3f5a0d2c8e6b4a17"
KEYCANARY=$(od -An -N20 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n'); [ -n "$KEYCANARY" ] || KEYCANARY="canarykey$$_"
LARGER="larger than the scan reads"

fixture_fail() {
    _ff_n=0
    while [ "$_ff_n" -lt 11 ]; do
        _ff_n=$((_ff_n + 1))
        t_fail "$_ff_n: fixture failed: $1"
    done
    t_done
}

if [ ! -x "$HBIN" ]; then
    fixture_fail "the harness binary $HBIN is not built (run \`make jichi-harness\` first)"
fi

printf '%s\n' "$KEYCANARY" > "$tmp/kfile"; chmod 600 "$tmp/kfile"
printf '%s\n' "$TOKEN_CANARY" > "$tmp/tokfile"; chmod 600 "$tmp/tokfile"

# The long message: a subject, 1,064,960 lines of 65 bytes (66 MiB), then the
# secret in the last line. The 9 MiB one: 147,456 lines.
longmsg() {
    awk -v n="$1" 'BEGIN { print "a long message"; print "";
        for (i = 0; i < n; i++) print "line of sixty-four characters, padded so that it is one of them.";
    }'
    printf 'secret=%s\n' "$TOKEN_CANARY"
}
longmsg 1064960 > "$tmp/msg66" || fixture_fail "the 66 MiB message"
longmsg 147456 > "$tmp/msg9" || fixture_fail "the 9 MiB message"
[ "$(wc -c < "$tmp/msg66")" -gt 67108864 ] || fixture_fail "the long message is not longer than 64 MiB"
[ "$(wc -c < "$tmp/msg9")" -gt 8388608 ] || fixture_fail "the 9 MiB message is not longer than 8 MiB"
[ "$(wc -c < "$tmp/msg9")" -lt 67108864 ] || fixture_fail "the 9 MiB message is not shorter than 64 MiB"

# said FILE... -- what a run printed, the canaries replaced, on one line.
said() {
    cat "$@" 2>/dev/null | sed -e "s/$TOKEN_CANARY/<the token canary>/g" -e "s/$KEYCANARY/<the key canary>/g" \
        | tr '\n' '|' | head_bytes 300
}
# leaked FILE... -- does any of the files hold a canary?
leaked() {
    cat "$@" 2>/dev/null | grep -q -F -e "$TOKEN_CANARY" -e "$KEYCANARY"
}

# ============================ the mirror push ================================
SRC="$tmp/src"
git init -q "$SRC" || fixture_fail "init src"
git -C "$SRC" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "source: plan base" || fixture_fail "src commit"
git -C "$SRC" branch "$PFX/plan" || fixture_fail "src plan branch"
printf '#!/bin/sh\nif [ "$1" = "--version" ] || [ "$1" = "-V" ]; then\n  echo "jichi 0.0.0-fake"\n  echo "build: deadbeef"\nfi\nexit 0\n' \
    > "$tmp/jichi" || fixture_fail "fake jichi"
chmod 755 "$tmp/jichi"

# mkreh NAME -- a rehearsal of its own: $D (team, mirror.git, standin.git),
# $CFG, $PH. The remote is seeded with the base main.
mkreh() {
    D="$tmp/$1"; PH="$tmp/$1.pushhome"; CFG="$tmp/$1.cfg.json"
    mkdir -p "$PH" || return 1
    cat > "$CFG" <<EOF
{"dir":"$D",
"modelKeyFile":"$tmp/kfile","gitTokenFile":"$tmp/tokfile",
"drive":{"branchPrefix":"$PFX","gitName":"Harness Test","gitEmail":"harness-test@example.com"},
"host":{"pushHome":"$PH","image":"jichi-drive:test"}}
EOF
    "$HBIN" init --config "$CFG" rehearsal "$D" --from "$SRC" --jichi-bin "$tmp/jichi" \
        < /dev/null > "$tmp/$1.init" 2>&1 || return 1
    git -C "$D/team" branch -q "$PFX/work/a" "$PFX/main" || return 1
    "$HBIN" mirror fetch --config "$CFG" "$D/mirror.git" < /dev/null > "$tmp/$1.fetch" 2>&1 || return 1
    git -C "$D/mirror.git" push -q "$D/standin.git" "refs/heads/$PFX/main:refs/heads/$PFX/main" \
        < /dev/null > "$tmp/$1.seed" 2>&1 || return 1
}
tci() { git -C "$D/team" -c user.name="Harness Test" -c user.email="harness-test@example.com" commit -q "$@"; }
mfetch() { "$HBIN" mirror fetch --config "$CFG" "$D/mirror.git" < /dev/null > "$tmp/mfetch.out" 2>&1; }
mpush() { "$HBIN" mirror push --config "$CFG" "$D/mirror.git" < /dev/null > "$1" 2> "$1.err"; }
rmain() { git -C "$D/standin.git" rev-parse "refs/heads/$PFX/main" 2>/dev/null; }

# refused_mirror N OUT RC BEFORE WHAT [WORDS] -- the four assertions of a
# refused mirror push: exit 1, the remote's main unchanged, no canary
# printed, and (when WORDS is given) the refusal holds WORDS.
refused_mirror() {
    _n=$1; _out=$2; _rc=$3; _before=$4; _what=$5; _words=${6:-}
    if [ "$_rc" -ne 1 ]; then
        t_fail "$_n: $_what was not refused (exit $_rc, want 1): $(said "$_out" "$_out.err")"
    elif [ "$_before" != "$(rmain)" ]; then
        t_fail "$_n: $_what: the push was refused and the remote's main MOVED all the same ($_before -> $(rmain))"
    elif leaked "$_out" "$_out.err"; then
        t_fail "$_n: $_what: the refusal PRINTED a canary"
    elif [ -n "$_words" ] && ! grep -q -F "$_words" "$_out" "$_out.err"; then
        t_fail "$_n: $_what: refused, and the refusal does not say \"$_words\": $(said "$_out" "$_out.err")"
    else
        t_ok "$_n: $_what: refused (exit 1), the remote unchanged, no canary printed${_words:+, and the refusal says \"$_words\"}"
    fi
}

# --- 1: a secret in the name of a file with new content ----------------------
mkreh m1 || fixture_fail "rehearsal m1: $(said "$tmp/m1.init" "$tmp/m1.fetch" "$tmp/m1.seed")"
printf 'new content of cell 1\n' > "$D/team/note-$TOKEN_CANARY.txt"
git -C "$D/team" add "note-$TOKEN_CANARY.txt" && tci -m "team: a file with new content" || fixture_fail "c1 commit"
mfetch || fixture_fail "c1 fetch"
b1=$(rmain); mpush "$tmp/p1"; rc=$?
refused_mirror 1 "$tmp/p1" "$rc" "$b1" "mirror push, the secret in the NAME of a file with new content" "NAME"

# --- 2: a file the remote has, renamed to a name that holds the secret --------
mkreh m2 || fixture_fail "rehearsal m2"
printf 'the content of cell 2, which the remote gets first\n' > "$D/team/notes.txt"
git -C "$D/team" add notes.txt && tci -m "team: notes" || fixture_fail "c2 commit"
mfetch || fixture_fail "c2 fetch"
mpush "$tmp/p2a"; rc=$?
[ "$rc" -eq 0 ] || fixture_fail "c2: the clean first push did not land (exit $rc): $(said "$tmp/p2a" "$tmp/p2a.err")"
git -C "$D/team" mv notes.txt "notes-$TOKEN_CANARY.txt" && tci -m "team: the notes renamed" || fixture_fail "c2 rename"
mfetch || fixture_fail "c2 fetch 2"
b2=$(rmain); mpush "$tmp/p2"; rc=$?
refused_mirror 2 "$tmp/p2" "$rc" "$b2" "mirror push, a file the remote already has RENAMED to a name that holds the secret" "NAME"

# --- 3: sixty new commits, the secret in the message of the oldest ------------
mkreh m3 || fixture_fail "rehearsal m3"
tci --allow-empty -m "team: the oldest of sixty: $TOKEN_CANARY" || fixture_fail "c3 commit"
i=1; while [ "$i" -lt 60 ]; do tci --allow-empty -m "team: empty commit $i" || fixture_fail "c3 commit $i"; i=$((i + 1)); done
mfetch || fixture_fail "c3 fetch"
b3=$(rmain)
[ "$(git -C "$D/mirror.git" rev-list --count "$b3..refs/heads/$PFX/main")" -eq 60 ] || fixture_fail "c3: the push does not add sixty commits"
mpush "$tmp/p3"; rc=$?
refused_mirror 3 "$tmp/p3" "$rc" "$b3" "mirror push, sixty new commits with the secret in the MESSAGE of the oldest" "in its message"

# --- 4: sixty clean commits land, and the report counts sixty -----------------
mkreh m4 || fixture_fail "rehearsal m4"
i=0; while [ "$i" -lt 60 ]; do tci --allow-empty -m "team: clean commit $i" || fixture_fail "c4 commit $i"; i=$((i + 1)); done
mfetch || fixture_fail "c4 fetch"
t4=$(git -C "$D/mirror.git" rev-parse "refs/heads/$PFX/main")
mpush "$tmp/p4"; rc=$?
if [ "$rc" -ne 0 ]; then
    t_fail "4: mirror push of sixty clean commits did not land (exit $rc, want 0): $(said "$tmp/p4" "$tmp/p4.err")"
elif [ "$(rmain)" != "$t4" ]; then
    t_fail "4: mirror push of sixty clean commits exited 0 and the remote's main is not the tip"
elif ! grep -q -F "in 60 commit(s) checked" "$tmp/p4" "$tmp/p4.err"; then
    t_fail "4: sixty clean commits landed, and the key scan's line does not say \"in 60 commit(s) checked\": $(said "$tmp/p4" "$tmp/p4.err")"
else
    t_ok "4: mirror push of sixty clean commits lands, and the key scan's line says \"in 60 commit(s) checked\""
fi

# --- 5: a commit longer than the scan's read of one object --------------------
mkreh m5 || fixture_fail "rehearsal m5"
tci --allow-empty -F "$tmp/msg66" || fixture_fail "c5 commit"
mfetch || fixture_fail "c5 fetch"
t5=$(git -C "$D/mirror.git" rev-parse "refs/heads/$PFX/main")
[ "$(git -C "$D/mirror.git" cat-file -s "$t5")" -gt 67108864 ] || fixture_fail "c5: the commit object is not larger than 64 MiB"
b5=$(rmain); mpush "$tmp/p5"; rc=$?
refused_mirror 5 "$tmp/p5" "$rc" "$b5" "mirror push, a commit of 66 MiB with the secret in its last line" "$LARGER"

# --- 6: the same commit as a backlog step -------------------------------------
# push.git: a bare clone of cell 5's mirror with the tracking ref at the
# remote's main (the remote is unchanged: cell 5's push does not land on a
# fixed tree, and this cell sets the remote back if it did).
git -C "$D/standin.git" update-ref "refs/heads/$PFX/main" "$b5" || fixture_fail "c6 remote"
git clone -q --bare "$D/mirror.git" "$PH/push.git.new" || fixture_fail "c6 bare clone"
rm -rf "$PH/push.git"; mv "$PH/push.git.new" "$PH/push.git" || fixture_fail "c6 swap"
git -C "$PH/push.git" update-ref "refs/remotes/origin/$PFX/main" "$b5" || fixture_fail "c6 tracking ref"
"$HBIN" push backlog --config "$CFG" "$t5" < /dev/null > "$tmp/p6" 2> "$tmp/p6.err"
rc=$?
if [ "$rc" -ne 1 ]; then
    t_fail "6: push backlog, a step that is a commit of 66 MiB with the secret in its last line, was not refused (exit $rc, want 1): $(said "$PH/push.log")"
elif [ "$b5" != "$(rmain)" ]; then
    t_fail "6: push backlog: the step was refused and the remote's main MOVED all the same"
elif ! grep -q -F "stop" "$PH/push.log" || grep -q -F "backlog: done" "$PH/push.log"; then
    t_fail "6: push backlog: exit 1 without a \`stop\` line, or with a \`done\` line: $(said "$PH/push.log")"
elif leaked "$tmp/p6" "$tmp/p6.err" "$PH/push.log"; then
    t_fail "6: push backlog: the refusal PRINTED a canary"
else
    t_ok "6: push backlog, a step that is a commit of 66 MiB with the secret in its last line: refused (exit 1, a \`stop\` line, no \`done\`), the remote unchanged, no canary printed"
fi

# ============================ the records push ===============================
R="$tmp/r"; mkdir -p "$R" || fixture_fail "records dir"
RREF="refs/heads/$PFX/records"
git init -q --bare "$R/origin.git" || fixture_fail "init origin.git"
git init -q "$R/recs" || fixture_fail "init recs"
git -C "$R/recs" checkout -q --orphan "$PFX/records" || fixture_fail "orphan branch"
printf 'records: a smoke fixture\n' > "$R/recs/README.md"
git -C "$R/recs" add README.md
git -C "$R/recs" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q -m "records: the branch" || fixture_fail "initial records commit"
git -C "$R/recs" remote add origin "$R/origin.git" || fixture_fail "recs origin"
cat > "$R/cfg.json" <<EOF
{"dir":"$R",
"modelKeyFile":"$tmp/kfile","gitTokenFile":"$tmp/tokfile",
"drive":{"branchPrefix":"$PFX","gitName":"Harness Test","gitEmail":"harness-test@example.com"},
"host":{"pushHome":"$R/pushhome","image":"jichi-drive:test","pageCommand":"$R/page.sh"}}
EOF
printf '[remote "origin"]\n\turl = %s\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n' \
    "$R/origin.git" > "$R/recs.git-config.harness-copy"
"$HBIN" push records --config "$R/cfg.json" "$R/recs" < /dev/null > "$tmp/r0" 2> "$tmp/r0.err" \
    || fixture_fail "the first records push did not land: $(said "$tmp/r0" "$tmp/r0.err")"

# mkrecs NAME -- a clone of the records repo of its own ($RC) with an origin
# of its own ($RO, a copy of the first origin) and its stored config copy
# beside it: a push that lands in one cell (on a tree without the fix) moves
# no other cell's origin.
mkrecs() {
    RC="$R/$1"; RO="$R/$1.origin.git"
    git clone -q --bare "$R/origin.git" "$RO" || return 1
    git clone -q "$R/recs" "$RC" || return 1
    printf '[remote "origin"]\n\turl = %s\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n' \
        "$RO" > "$RC.git-config.harness-copy"
    git -C "$RC" checkout -q "$PFX/records" 2>/dev/null
    git -C "$RC" config remote.origin.url "$RO"
}
rci() { git -C "$RC" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" commit -q "$@"; }
rpush() { "$HBIN" push records --config "$R/cfg.json" "$RC" < /dev/null > "$1" 2> "$1.err"; }
rtip() { git -C "$RO" rev-parse -q --verify "$RREF" 2>/dev/null; }
# bigfile MIB LASTLINE FILE -- MIB mebibytes of zeros, then one last line.
bigfile() {
    { dd if=/dev/zero bs=1048576 count="$1" 2>/dev/null; printf '\n%s\n' "$2"; } > "$3"
}

# refused_records N OUT RC BEFORE WHAT WORDS [PATH] [NOT_WORDS]
refused_records() {
    _n=$1; _out=$2; _rc=$3; _before=$4; _what=$5; _words=$6; _path=${7:-}; _notw=${8:-}
    if [ "$_rc" -ne 1 ]; then
        t_fail "$_n: $_what was not refused (exit $_rc, want 1): $(said "$_out" "$_out.err")"
    elif [ "$_before" != "$(rtip)" ]; then
        t_fail "$_n: $_what: the push was refused and the origin's records ref MOVED all the same"
    elif leaked "$_out" "$_out.err"; then
        t_fail "$_n: $_what: the refusal PRINTED a canary"
    elif ! grep -q -F "$_words" "$_out" "$_out.err"; then
        t_fail "$_n: $_what: refused, and the refusal does not say \"$_words\": $(said "$_out" "$_out.err")"
    elif [ -n "$_notw" ] && grep -q -F "$_notw" "$_out" "$_out.err"; then
        t_fail "$_n: $_what: refused with \"$_notw\", which is the other refusal: $(said "$_out" "$_out.err")"
    elif [ -n "$_path" ] && ! grep -q -F "$_path" "$_out" "$_out.err"; then
        t_fail "$_n: $_what: refused, and the refusal does not name the file ($_path): $(said "$_out" "$_out.err")"
    else
        t_ok "$_n: $_what: refused (exit 1) with \"$_words\"${_path:+, the file $_path named}, the origin unchanged, no canary printed"
    fi
}

# --- 7: a file of 65 MiB, the secret in its last line -------------------------
mkrecs r7 || fixture_fail "records clone r7"
bigfile 65 "secret=$TOKEN_CANARY" "$RC/journal.big" || fixture_fail "c7 file"
git -C "$RC" add journal.big && rci -m "records: a journal of 65 MiB" || fixture_fail "c7 commit"
b=$(rtip); rpush "$tmp/p7"; rc=$?
refused_records 7 "$tmp/p7" "$rc" "$b" "push records, a file of 65 MiB with the secret in its last line" "$LARGER" "journal.big"

# --- 8: a commit of 66 MiB, the secret in its last line -----------------------
mkrecs r8 || fixture_fail "records clone r8"
rci --allow-empty -F "$tmp/msg66" || fixture_fail "c8 commit"
b=$(rtip); rpush "$tmp/p8"; rc=$?
refused_records 8 "$tmp/p8" "$rc" "$b" "push records, a commit of 66 MiB with the secret in its last line" "$LARGER"

# --- 9: a commit of 9 MiB is read whole ---------------------------------------
mkrecs r9 || fixture_fail "records clone r9"
rci --allow-empty -F "$tmp/msg9" || fixture_fail "c9 commit"
b=$(rtip); rpush "$tmp/p9"; rc=$?
refused_records 9 "$tmp/p9" "$rc" "$b" "push records, a commit of 9 MiB with the secret in its last line" "contains a secret" "" "$LARGER"

# --- 10: a file of 63 MiB is read to its end ----------------------------------
mkrecs r10 || fixture_fail "records clone r10"
bigfile 63 "secret=$TOKEN_CANARY" "$RC/journal.63" || fixture_fail "c10 file"
git -C "$RC" add journal.63 && rci -m "records: a journal of 63 MiB" || fixture_fail "c10 commit"
b=$(rtip); rpush "$tmp/p10"; rc=$?
refused_records 10 "$tmp/p10" "$rc" "$b" "push records, a file of 63 MiB with the secret in its last line" "contains a secret" "journal.63" "$LARGER"

# --- 11: a clean file of 63 MiB lands -----------------------------------------
mkrecs r11 || fixture_fail "records clone r11"
bigfile 63 "nothing secret here" "$RC/journal.clean" || fixture_fail "c11 file"
git -C "$RC" add journal.clean && rci -m "records: a clean journal of 63 MiB" || fixture_fail "c11 commit"
t11=$(git -C "$RC" rev-parse HEAD)
rpush "$tmp/p11"; rc=$?
if [ "$rc" -ne 0 ]; then
    t_fail "11: push records of a clean file of 63 MiB was refused (exit $rc, want 0): $(said "$tmp/p11" "$tmp/p11.err")"
elif [ "$(rtip)" != "$t11" ]; then
    t_fail "11: push records of a clean file of 63 MiB exited 0 and the origin's records ref is not the tip"
else
    t_ok "11: push records of a clean file of 63 MiB lands (exit 0, the origin's records ref is the tip)"
fi

t_done
