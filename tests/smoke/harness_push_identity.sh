#!/bin/sh
# smoke: what the push's identity check finds reaches the lead (P88, part three).
#
# THE DEFECT (the threadwork review and the drive's supervisor, 2026-11-28). The
# push's identity check names the commits that do not carry the operator's
# identity or the trailers, on the push's own output. With `host.pushIdentity`
# on refuse, main then stays on the host. The push tick's page was one fixed
# sentence, run through a command that tells the OPERATOR; nothing told the
# LEAD. So the lead would go on committing on a main that never leaves the
# host, and nobody would say which commit to amend until a person read a log.
#
# THE FIX. After the team push the tick asks the push what its identity check
# found and delivers it through the path the gate's verdicts use: a note in
# the drive's inbox and an inject into the live run. Once per NEW set of
# commits, not every tick. The page says that main was held back, how many
# commits, and the first one's line.
#
# WHAT THE CELLS HOLD, each by what is on disk after the tick:
#   1  main refused: the tick fails; the remote's main does not move; ONE note
#      <stamp>-push-<sha8>.md is in the inbox, "Host push", with the commit,
#      the ledger's reasons and the amend command; the live run got the note
#      as an inject; the PAGE line and the page command carry "main held back:
#      1 commit(s); first: <sha8> ..."; no gate digest was written.
#   2  the same set again: no second note, no second inject, no second page.
#   3  one more bad commit: a second note that names both, and a page although
#      it is failure #3 (neither the first nor a sixth).
#   4  the set is gone (the dial off: the push lands): the state is forgotten;
#      a later bad commit is told again.
#   5  warn: the tick succeeds, main lands, the note is marked a WARNING, and
#      there is no page.
#   6  the gate's own notify is as it was: -gate- in the name, "Host gate", a
#      digest line (the source word did not change the verdict's delivery).
#   7  a note that cannot be written (the inbox is not a directory) does not
#      change the tick's exit code, says so, and is delivered by the next tick.
#   8  a push note never replaces a file: when <stamp>-push-<sha8>.md exists
#      (two sets of one minute that begin with the same commit), the note is
#      written as <stamp>-push-<sha8>-2.md and the first one is untouched. A
#      note the lead has not read must not be lost.
#   9  the gate's ledger-accept, at the push: a commit whose only faults are
#      missing trailers and which is listed in host.ledgerAccept is waved
#      through (the tick exits 0, main lands, no held-back page, and the note
#      that is written -- if any -- never names it as a bad commit; the
#      judge's line for it, where the ledger prints one, reads
#      "<sha8> accepted: ... (ledger-accept: ...)", the gate's bytes: one
#      rule, two callers).
#  10  (F54) the STEPWISE push is judged too. `push backlog` moves the same
#      ref as the tick, <prefix>/main on the remote, in steps a person
#      names. It had the key scan and the size check on every step and no
#      identity check: with the dial on refuse the tick held a commit back,
#      and `push backlog <that commit>` with the same config pushed it and
#      logged `done` (measured 2026-12-04 on this fixture). Assert: rc 1,
#      the remote's main does not move, the commit is named with the
#      ledger's reasons on stderr, and push.log has the step's `stop` line.
#  11  the stepwise push under warn: the commit is named and pushed.
#  12  the stepwise push honours host.ledgerAccept as the tick does: a
#      commit the tick's dial refuses without the list goes through with it
#      (one rule, three callers), so refuse does not refuse everything.
# UNIVERSE: tick_identity_deliver in src/harness/jc_hp_tick.c, notify_deliver's
# push arm in src/harness/jc_harness_notify.c, the report the push verb
# keeps (jc_harness_push_identity_last), and, for cells 10 to 12, the step
# loop of src/harness/jc_hp_backlog.c.
. "$(dirname "$0")/_smoke.sh"

command -v git >/dev/null 2>&1 || t_skip "git not available"

t_plan 12
tmp=$(smoke_tmp)

# smoke_lint check 5: the fixture git children are neutralised, but $BIN must
# be exercised so the lint sees the driver validate the just-built tree.
"$BIN" --version > "$tmp/binv" 2>/dev/null

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HBIN="${JC_SMOKE_HBIN:-$ROOT/jichi-harness}"
SOCKBIND="$ROOT/tests/tools/sockbind"

unset JICHI_HARNESS_DIR JICHI_HARNESS_MODEL_KEY_FILE JICHI_HARNESS_GIT_TOKEN_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_CLONE_PROTECTION_ACTIVE=0

PFX=drive/x-test
IDADDR="ops@example.com"
TOKEN_CANARY="a94f2c8e6d1b3f5a7c9e2d4b6f8a1c3e5d7b9a2f"
KEYCANARY=$(od -An -N20 -tx1 /dev/urandom | tr -d ' \n'); [ -n "$KEYCANARY" ] || KEYCANARY="canarykey$$_"

fixture_fail() {
    _ff_n=0
    while [ "$_ff_n" -lt 8 ]; do
        _ff_n=$((_ff_n + 1))
        t_fail "$_ff_n: fixture failed: $1"
    done
    t_done
}
[ -x "$HBIN" ] || fixture_fail "the harness binary $HBIN is not built (run make jichi-harness first)"
[ -x "$SOCKBIND" ] || fixture_fail "the sockbind tool $SOCKBIND is not built (run make smoke-tools first)"

# --- the fixture: harness_push_tick's rehearsal, with a live run ---------------
SRC="$tmp/src"
git init -q "$SRC" || fixture_fail "init src"
git -C "$SRC" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "source: plan base" || fixture_fail "src commit"
git -C "$SRC" branch "$PFX/plan" || fixture_fail "src plan branch"

# The PINNED jichi of the rehearsal: it answers --version (init asks), and it
# records a `control <sock> inject <body>` call, one argument per line, which
# is what the inject of a note is.
printf '#!/bin/sh\nif [ "$1" = "--version" ] || [ "$1" = "-V" ]; then\n  echo "jichi 0.0.0-fake"\n  echo "build: deadbeef"\n  exit 0\nfi\nif [ "$1" = "control" ]; then\n  for _a in "$@"; do printf %%s\\\\n "$_a" >> %s/inject-args; done\n  echo "{\\"ok\\":true}"\nfi\nexit 0\n' \
    "$tmp" > "$tmp/jichi" || fixture_fail "fake jichi"
chmod 755 "$tmp/jichi"
: > "$tmp/inject-args"

printf '%s\n' "$KEYCANARY" > "$tmp/kfile"; chmod 600 "$tmp/kfile"
printf '%s\n' "$TOKEN_CANARY" > "$tmp/tokfile"; chmod 600 "$tmp/tokfile"
PH="$tmp/pushhome"; mkdir -p "$PH" || fixture_fail "pushHome"
printf '#!/bin/sh\nfor _a in "$@"; do printf %%s\\n "$_a" >> %s/page-args; done\nexit 0\n' \
    "$tmp" > "$tmp/page.sh" || fixture_fail "page stub"
chmod 755 "$tmp/page.sh"
: > "$tmp/page-args"

# mkcfg NAME HOST_EXTRA -- the config; HOST_EXTRA is a JSON fragment for the dials.
mkcfg() {
    cat > "$tmp/$1.json" <<EOF
{"dir":"$tmp/dir",
"modelKeyFile":"$tmp/kfile","gitTokenFile":"$tmp/tokfile",
"drive":{"branchPrefix":"$PFX","gitName":"Harness Test","gitEmail":"harness-test@example.com"},
"host":{"pushHome":"$PH","image":"jichi-drive:test","pageCommand":"$tmp/page.sh"$2}}
EOF
}
mkcfg cfgoff ''
mkcfg cfgrefuse ',"ledgerAddress":"'"$IDADDR"'","ledgerModels":["jlu/"],"pushIdentity":"refuse","pushIdentityWork":"warn"'
mkcfg cfgwarn ',"ledgerAddress":"'"$IDADDR"'","ledgerModels":["jlu/"],"pushIdentity":"warn","pushIdentityWork":"off"'

"$HBIN" init --config "$tmp/cfgoff.json" rehearsal "$tmp/dir" \
    --from "$SRC" --jichi-bin "$tmp/jichi" \
    < /dev/null > "$tmp/i" 2> "$tmp/i.err" || \
    fixture_fail "init rehearsal failed: $(tr '\n' ' ' < "$tmp/i.err" | head_bytes 200)"
git -C "$tmp/dir/team" branch -q "$PFX/work/a" "$PFX/main" || fixture_fail "team work branch"
hfetch() {
    "$HBIN" mirror fetch --config "$tmp/cfgoff.json" "$tmp/dir/mirror.git" \
        < /dev/null > "$tmp/f" 2> "$tmp/f.err"
}
hfetch || fixture_fail "mirror fetch failed: $(tr '\n' ' ' < "$tmp/f.err" | head_bytes 200)"
cp "$tmp/dir/recs/.git/config" "$tmp/dir/recs.git-config.harness-copy" || fixture_fail "recs stored copy"
git -C "$tmp/dir/standin.git" update-ref refs/heads/master \
    "$(git -C "$tmp/dir/standin.git" rev-parse "refs/heads/$PFX/plan")" || fixture_fail "standin master"

# A LIVE run: the newest runs/<n> with a real ctl/lead.sock and a meta.txt
# without an end= line. The socket is bound at a short path and linked (a deep
# TMPDIR exceeds sun_path; harness_notify's fixture has the measurement).
mkdir -p "$tmp/dir/runs/0003/ctl" "$tmp/dir/inbox" || fixture_fail "runs dir"
printf 'rc=0\n' > "$tmp/dir/runs/0003/meta.txt"
_bs_err=$("$SOCKBIND" "$tmp/l3.sock" 2>&1) || fixture_fail "sockbind: $_bs_err"
ln -s "$tmp/l3.sock" "$tmp/dir/runs/0003/ctl/lead.sock" || fixture_fail "socket link"

tick() { # tick CFG TAG -- one push tick; rc in _trc
    "$HBIN" push tick --config "$tmp/$1.json" < /dev/null > "$tmp/$2.out" 2> "$tmp/$2.err"
    _trc=$?
}
tbad() { # one commit on team's main without the identity and without trailers
    git -C "$tmp/dir/team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
        commit -q --allow-empty -m "$1" || fixture_fail "team commit"
    hfetch || fixture_fail "mirror fetch after a commit"
}
sref() { git -C "$tmp/dir/standin.git" rev-parse -q --verify "refs/heads/$PFX/main" 2>/dev/null; }
mref() { git -C "$tmp/dir/mirror.git" rev-parse -q --verify "refs/heads/$PFX/main" 2>/dev/null; }
nnotes() { ls "$tmp/dir/inbox" 2>/dev/null | grep -c -- '-push-'; }
npages() { grep -c '^.*PAGE: ' "$PH/push-tick.out" 2>/dev/null; }
ninject() { grep -cx 'inject' "$tmp/inject-args" 2>/dev/null; }
# note_for SHA8 -- the push note named for that commit. Not "the newest by
# name": two notes of one minute sort by the commit id, not by time.
note_for() { ls "$tmp/dir/inbox"/*-push-"$1".md 2>/dev/null | tail -1; }

# The warm-up: with no dial the push lands whatever main holds (the push as it
# was), so the remote HAS a main and the cells below judge against it.
tick cfgoff t0
[ "$_trc" -eq 0 ] || fixture_fail "the warm-up tick (no dial) exited $_trc: $(tr '\n' ' ' < "$tmp/t0.err" | head_bytes 240)"
_base=$(sref)
[ -n "$_base" ] && [ "$_base" = "$(mref)" ] || fixture_fail "the warm-up did not land main"
[ "$(nnotes)" -eq 0 ] || fixture_fail "a push note exists before any identity check ran"

# --- 1: main refused: the lead is told, the page says what happened ----------
tbad "team: main, a commit without trailers"
_c1=$(mref); _c1_8=$(printf '%.8s' "$_c1")
tick cfgrefuse t1
_n1=$(note_for "$_c1_8")
if [ "$_trc" -ne 1 ] || [ "$(sref)" != "$_base" ]; then
    t_fail "1: a tick with a bad commit on main and pushIdentity=refuse exited $_trc with the remote's main at '$(sref)' (want 1 and still '$_base'): $(tr '\n' '|' < "$tmp/t1.err" | head_bytes 300)"
elif [ "$(nnotes)" -ne 1 ] || [ -z "$_n1" ]; then
    t_fail "1: the inbox holds $(nnotes) push note(s) (want 1): nothing told the lead which commit holds main back: $(ls "$tmp/dir/inbox" 2>/dev/null | tr '\n' ' ')"
elif ! printf '%s' "$_n1" | grep -q -- "-push-$_c1_8\.md$"; then
    t_fail "1: the note is not named <stamp>-push-$_c1_8.md: $(basename "$_n1")"
elif ! grep -q "Host push (automatic, " "$_n1" || grep -q "Host gate" "$_n1"; then
    t_fail "1: the note does not say \"Host push\" (or says \"Host gate\": a push's refusal is not a verdict of the gate): $(head -3 "$_n1" | tr '\n' '|' | head_bytes 300)"
elif ! grep -qF "main: $_c1_8 " "$_n1" || ! grep -q "no-Co-Authored-By" "$_n1" || ! grep -qF -- "--amend --trailer" "$_n1" || ! grep -q "PUSH HELD BACK" "$_n1"; then
    t_fail "1: the note does not name the commit $_c1_8 with the ledger's reasons and what to do: $(tr '\n' '|' < "$_n1" | head_bytes 600)"
elif [ "$(ninject)" -ne 1 ] || ! grep -q "^Host push (automatic, " "$tmp/inject-args" || ! grep -qxF "$tmp/dir/runs/0003/ctl/lead.sock" "$tmp/inject-args"; then
    t_fail "1: the live run did not get the note as ONE inject through its control socket ($(ninject) inject call(s)): $(tr '\n' '|' < "$tmp/inject-args" | head_bytes 300)"
elif ! grep -q "PAGE: jichi drive: main held back: 1 commit(s); first: $_c1_8 " "$PH/push-tick.out" || ! grep -q "main held back: 1 commit(s); first: $_c1_8 " "$tmp/page-args"; then
    t_fail "1: the PAGE line and the page command do not say that main was held back, how many commits, and the first one's line: $(grep PAGE "$PH/push-tick.out" | tail -1 | head_bytes 300) | $(tr '\n' '|' < "$tmp/page-args" | head_bytes 200)"
elif [ -e "$tmp/dir/gate/digest.md" ]; then
    t_fail "1: a push's note wrote the gate's digest ($tmp/dir/gate/digest.md): that file is the gate's record of verdicts"
else
    t_ok "1: main refused: the tick exits 1 and the remote's main does not move; one note <stamp>-push-<sha8>.md says \"Host push\", names the commit with the ledger's reasons and the amend command; the live run got it as one inject; the page says \"main held back: 1 commit(s); first: <sha8> ...\"; no gate digest"
fi
_p1=$(npages)

# --- 2: the same set again: told once -----------------------------------------
tick cfgrefuse t2
if [ "$_trc" -ne 1 ]; then
    t_fail "2: the second tick with the same refused commit exited $_trc (want 1)"
elif [ "$(nnotes)" -ne 1 ] || [ "$(ninject)" -ne 1 ]; then
    t_fail "2: the same refused set was told again: $(nnotes) note(s) and $(ninject) inject(s) after two ticks (want 1 and 1): a note every tick buries the inbox"
elif [ "$(npages)" -ne "$_p1" ]; then
    t_fail "2: a second page for the same set at failure #2 ($(npages) PAGE lines, was $_p1)"
else
    t_ok "2: the same refused set at the next tick: the tick still fails, and there is no second note, no second inject and no second page"
fi

# --- 3: a NEW set: told again, and paged although it is failure #3 ------------
tbad "team: main, a second commit without trailers"
_c3=$(mref); _c3_8=$(printf '%.8s' "$_c3")
tick cfgrefuse t3
_n3=$(note_for "$_c3_8")
if [ "$(nnotes)" -ne 2 ] || [ "$(ninject)" -ne 2 ]; then
    t_fail "3: after one more bad commit there are $(nnotes) note(s) and $(ninject) inject(s) (want 2 and 2): a new set must be told"
elif ! grep -qF "main: $_c3_8 " "$_n3" || ! grep -qF "main: $_c1_8 " "$_n3"; then
    t_fail "3: the second note does not name BOTH commits ($_c3_8 and $_c1_8): $(tr '\n' '|' < "$_n3" | head_bytes 500)"
elif [ "$(npages)" -ne $((_p1 + 1)) ] || ! grep -q "main held back: 2 commit(s); first: $_c3_8 " "$PH/push-tick.out"; then
    t_fail "3: a new set at failure #3 did not page with the new count ($(npages) PAGE lines, was $_p1): $(grep PAGE "$PH/push-tick.out" | tail -1 | head_bytes 300)"
else
    t_ok "3: one more bad commit is a new set: a second note names both commits, the live run gets a second inject, and the page fires with \"2 commit(s)\" although it is failure #3"
fi

# --- 4: the set is gone: forgotten, and a later fault is told again ------------
tick cfgoff t4
_st4=$(cat "$PH/push-identity.state" 2>/dev/null)
tbad "team: main, a third commit without trailers"
_c4=$(mref); _c4_8=$(printf '%.8s' "$_c4")
tick cfgrefuse t4b
_n4=$(note_for "$_c4_8")
if [ -n "$_st4" ]; then
    t_fail "4: after a tick whose identity check found nothing, push-identity.state still holds '$(printf '%s' "$_st4" | head_bytes 120)' (want empty: the set is gone)"
elif [ "$(nnotes)" -ne 3 ] || [ -z "$_n4" ]; then
    t_fail "4: a bad commit after the state was cleared is not told ($(nnotes) notes, want 3, one of them named for $_c4_8)"
elif ! grep -qF "main: $_c4_8 " "$_n4" || grep -qF "main: $_c1_8 " "$_n4"; then
    t_fail "4: the third note should name only the new commit $_c4_8 (the earlier two are on the remote's main since the tick without a dial): $(tr '\n' '|' < "$_n4" | head_bytes 500)"
else
    t_ok "4: a tick whose identity check finds nothing empties push-identity.state, and a later bad commit is told again, alone"
fi

# --- 5: warn: pushed, told as a warning, not paged -----------------------------
_p5=$(npages)
tick cfgwarn t5
if [ "$_trc" -ne 0 ] || [ "$(sref)" != "$_c4" ]; then
    t_fail "5: with pushIdentity=warn the tick exited $_trc and the remote's main is '$(sref)' (want 0 and '$_c4'): $(tr '\n' '|' < "$tmp/t5.err" | head_bytes 300)"
elif [ "$(nnotes)" -ne 3 ]; then
    # The set (main:<c4>) is the one cell 4 already told: warn names the same commit.
    t_fail "5: warn told the commit that the refusal had told already ($(nnotes) notes, want 3)"
elif [ "$(npages)" -ne "$_p5" ]; then
    t_fail "5: a tick that succeeded paged ($(npages) PAGE lines, was $_p5)"
else
    tbad "team: main, a fourth commit without trailers"
    _c5=$(mref); _c5_8=$(printf '%.8s' "$_c5")
    tick cfgwarn t5b
    _n5=$(note_for "$_c5_8")
    if [ "$_trc" -ne 0 ] || [ "$(sref)" != "$_c5" ]; then
        t_fail "5: with pushIdentity=warn and a new bad commit the tick exited $_trc, remote main '$(sref)' (want 0 and '$_c5')"
    elif [ "$(nnotes)" -ne 4 ] || [ -z "$_n5" ] || ! grep -q "WARNING (the commits were pushed)" "$_n5" || ! grep -qF "main: $_c5_8 " "$_n5" || grep -q "PUSH HELD BACK" "$_n5"; then
        t_fail "5: the warned commit $_c5_8 is not told to the lead as a warning ($(nnotes) notes): $(tr '\n' '|' < "$_n5" | head_bytes 400)"
    elif [ "$(npages)" -ne "$_p5" ]; then
        t_fail "5: a warning paged ($(npages) PAGE lines, was $_p5): the push succeeded"
    else
        t_ok "5: with pushIdentity=warn the tick succeeds and main lands; a commit already told is not told again; a new one reaches the lead as a note marked WARNING, and there is no page"
    fi
fi

# --- 6: the gate's own notify is as it was -------------------------------------
mkcfg cfggate ',"gateHome":"'"$tmp/gh"'"'
"$HBIN" notify --config "$tmp/cfggate.json" 11111111 "GREEN: the gate's verdict" \
    < /dev/null > "$tmp/c6.out" 2> "$tmp/c6.err"
_c6=$?
_g6=$(ls "$tmp/dir/inbox"/*-gate-11111111.md 2>/dev/null | tail -1)
if [ "$_c6" -ne 0 ] || [ -z "$_g6" ]; then
    t_fail "6: a gate verdict's notify exited $_c6 and left no <stamp>-gate-11111111.md: $(tr '\n' '|' < "$tmp/c6.err" | head_bytes 300)"
elif ! grep -q "^# Host gate: 11111111$" "$_g6" || ! grep -q "Host gate (automatic, " "$_g6" || grep -q "Host push" "$_g6"; then
    t_fail "6: the gate's note does not say \"Host gate\" as before: $(head -3 "$_g6" | tr '\n' '|' | head_bytes 300)"
elif ! grep -q " gate 11111111: GREEN: the gate's verdict$" "$tmp/gh/digest.md" 2>/dev/null; then
    t_fail "6: the gate's verdict wrote no digest line: $(tr '\n' '|' < "$tmp/gh/digest.md" 2>/dev/null | head_bytes 200)"
elif ! grep -q " gate 11111111: note " "$tmp/c6.out"; then
    t_fail "6: the gate's notify printed another watch line: $(head_bytes 200 "$tmp/c6.out")"
else
    t_ok "6: a gate verdict's notify is as it was: <stamp>-gate-<sha8>.md, \"Host gate\", a digest line and the gate's watch line"
fi

# --- 7: a note that cannot be delivered: not fatal, and tried again ------------
# The tick's job is the push. With warn the push succeeds, so the tick must
# exit 0 whether or not the note could be written; and a set that was not told
# must not be recorded as told.
tbad "team: main, a fifth commit without trailers"
_c7=$(mref); _c7_8=$(printf '%.8s' "$_c7")
_before7=$(nnotes)
mv "$tmp/dir/inbox" "$tmp/dir/inbox.aside" && : > "$tmp/dir/inbox" || fixture_fail "inbox aside"
tick cfgwarn t7
_rc7=$_trc
_st7=$(cat "$PH/push-identity.state" 2>/dev/null)
rm -f "$tmp/dir/inbox"; mv "$tmp/dir/inbox.aside" "$tmp/dir/inbox" || fixture_fail "inbox back"
tick cfgwarn t7b
_n7=$(note_for "$_c7_8")
if [ "$_rc7" -ne 0 ] || [ "$(sref)" != "$_c7" ]; then
    t_fail "7: with the inbox unwritable the tick exited $_rc7 and the remote's main is '$(sref)' (want 0 and '$_c7'): a note that cannot be written must not fail a push that succeeded: $(tr '\n' '|' < "$tmp/t7.err" | head_bytes 300)"
elif ! grep -q "could not be delivered" "$tmp/t7.err"; then
    t_fail "7: the tick does not say that the note could not be delivered: $(tr '\n' '|' < "$tmp/t7.err" | head_bytes 300)"
elif printf '%s' "$_st7" | grep -q "$_c7_8"; then
    t_fail "7: push-identity.state records $_c7_8 as told although no note was written: the lead would never hear of it"
elif [ "$(nnotes)" -ne $((_before7 + 1)) ] || [ -z "$_n7" ]; then
    t_fail "7: the next tick did not deliver the note that had failed ($(nnotes) notes, was $_before7; none named for $_c7_8)"
else
    t_ok "7: with the inbox unwritable the tick still exits 0 and main lands, the tick says that the note could not be delivered, the set is not recorded as told, and the next tick delivers it"
fi

# --- 8: a push note never replaces a file --------------------------------------
# The stamp is to the minute, as every name in the inbox is. A file with the
# name the next note would take is planted for THIS minute; the tick must write
# beside it. If the minute turned between the planting and the tick the note
# took another name and nothing was measured, so the cell plants again (three
# tries; a tick takes a second or two).
tbad "team: main, a sixth commit without trailers"
_c8=$(mref); _c8_8=$(printf '%.8s' "$_c8")
_try8=0; _res8="not-measured"
while [ "$_try8" -lt 3 ] && [ "$_res8" = "not-measured" ]; do
    _try8=$((_try8 + 1))
    : > "$PH/push-identity.state"; rm -f "$PH/push-identity.pending"
    rm -f "$tmp/dir/inbox"/*-push-"$_c8_8"*.md
    _stamp8=$(date '+%Y%m%d-%H%M')
    _plant8="$tmp/dir/inbox/$_stamp8-push-$_c8_8.md"
    printf 'PLANTED: an unread note of this minute\n' > "$_plant8"
    tick cfgwarn t8
    _second8="$tmp/dir/inbox/$_stamp8-push-$_c8_8-2.md"
    if [ "$(cat "$_plant8" 2>/dev/null)" != "PLANTED: an unread note of this minute" ]; then
        _res8="replaced"
    elif [ -f "$_second8" ] && grep -qF "main: $_c8_8 " "$_second8"; then
        _res8="beside"
    elif [ "$(ls "$tmp/dir/inbox"/*-push-"$_c8_8"*.md 2>/dev/null | grep -c .)" -ge 2 ]; then
        _res8="not-measured"   # the note took the next minute's name
    else
        _res8="missing"
    fi
done
case $_res8 in
    beside) t_ok "8: with <stamp>-push-<sha8>.md already in the inbox, the note is written as <stamp>-push-<sha8>-2.md and the first file is untouched" ;;
    replaced) t_fail "8: the push note REPLACED the file that was in the inbox under its name ($(head_bytes 120 "$_plant8")): an unread note is lost" ;;
    missing) t_fail "8: no second note beside the planted one: $(ls "$tmp/dir/inbox" | grep -- "-push-$_c8_8" | tr '\n' ' ') -- $(tr '\n' '|' < "$tmp/t8.err" | head_bytes 240)" ;;
    *) t_fail "8: three tries, and each time the minute turned between the planting and the tick: nothing was measured" ;;
esac

# --- 9: the gate's ledger-accept, at the push (M1243: one rule) ----------------
# A commit whose ONLY faults are missing trailers, listed in host.ledgerAccept
# with a reason, is waved through at the push exactly as the gate's ledger
# stage waves it through. The dial is refuse, so pre-fix the commit is HELD
# (the red line: the tick exits 1 and main does not move); post-fix it lands.
mkcfg cfgaccept ',"ledgerAddress":"'"$IDADDR"'","ledgerModels":["jlu/"],"ledgerAccept":"'"$tmp"'/accept9","pushIdentity":"refuse","pushIdentityWork":"off"'
# The commit's author AND committer are $IDADDR (the config's ledgerAddress).
# The GIT_AUTHOR/COMMITTER_* env vars are set beside the -c flags, as the
# gate's driver sets them (card 23: a host environment that exports them
# would otherwise override the -c, and the commit would carry the HOST's
# identity).
GIT_AUTHOR_NAME="Ledger" GIT_AUTHOR_EMAIL="$IDADDR" \
GIT_COMMITTER_NAME="Ledger" GIT_COMMITTER_EMAIL="$IDADDR" \
git -C "$tmp/dir/team" -c user.name="Ledger" -c user.email="$IDADDR" \
    commit -q --allow-empty -m "team: main, accepted: right identity, no trailers" \
    --trailer "Co-Authored-By: jichi 0.13.0 <$IDADDR>" || fixture_fail "cell 9 commit"
hfetch || fixture_fail "mirror fetch after cell 9 commit"
_c9=$(mref); _c9_8=$(printf '%.8s' "$_c9")
[ -n "$_c9" ] || fixture_fail "cell 9: the mirror has no new main"
# The accept file: the commit's FULL 40-hex id (a short id is not an accept),
# one line, in the host's ledger-accept shape. Written before the tick: the
# push reads it in the identity check, and the commit's id does not depend on
# it.
printf '%s 2026-12-01 the M1243 fixture\n' "$_c9" > "$tmp/accept9"
_p9=$(npages)
tick cfgaccept t9
_n9=$(note_for "$_c9_8")
if [ "$_trc" -ne 0 ] || [ "$(sref)" != "$_c9" ]; then
    t_fail "9: a commit listed in host.ledgerAccept with missing trailers only is HELD at the push: the tick exited $_trc (want 0) and the remote's main is '$(sref)' (want '$_c9'): the gate's ledger stage accepts it, the push's identity check must (one rule): $(tr '\n' '|' < "$tmp/t9.err" | head_bytes 300)"
elif [ "$(npages)" -ne "$_p9" ] || grep -q "main held back: 1 commit(s); first: $_c9_8 " "$PH/push-tick.out"; then
    t_fail "9: the accepted commit paged as held back ($(npages) PAGE lines, was $_p9): $(grep "PAGE" "$PH/push-tick.out" | tail -1 | head_bytes 300)"
elif [ -n "$_n9" ] && ! grep -qF "main: $_c9_8 accepted: no-Jichi-Build no-Jichi-Model (ledger-accept: 2026-12-01 the M1243 fixture)" "$_n9"; then
    t_fail "9: the note names the commit without the GATE's accepted line (it must read \"$_c9_8 accepted: ... (ledger-accept: ...)\", the gate's bytes; B4): $(tr '\n' '|' < "$_n9" | head_bytes 600)"
elif [ -z "$_n9" ] && grep -q "no-Jichi-Build" "$tmp/t9.err" && grep -qF -- "$_c9_8" "$tmp/t9.err" && grep -q -- "--amend --trailer" "$tmp/t9.err"; then
    t_fail "9: the push judged the accepted commit BAD (its missing-trailer line and the amend command are on the push's output) although the gate's ledger stage accepts it (one rule): $(tr '\n' '|' < "$tmp/t9.err" | head_bytes 600)"
else
    t_ok "9: a commit whose only faults are missing trailers and which is listed in host.ledgerAccept is waved through at the push: the tick exits 0 and the commit lands on the remote's main, there is no held-back page, and the ledger's line for it, where it is printed, reads \"<sha8> accepted: ... (ledger-accept: ...)\" (the gate's bytes -- one rule, two callers)"
fi

# --- 10: the stepwise push is judged too (F54) ---------------------------------
# backlog CFG TIP TAG -- one `push backlog`; rc in _brc
backlog() {
    "$HBIN" push backlog --config "$tmp/$1.json" "$2" < /dev/null > "$tmp/$3.out" 2> "$tmp/$3.err"
    _brc=$?
}
_r10=$(sref)
tbad "team: main, a commit without trailers, for the stepwise push"
_c10=$(mref); _c10_8=$(printf '%.8s' "$_c10")
# One refused tick first: it is what brings the commit into the host's
# push.git, where the stepwise push reads it, and it shows the tick's verdict
# on the very commit.
tick cfgrefuse t10
_tick10=$_trc
[ "$(git -C "$PH/push.git" rev-parse -q --verify "refs/heads/$PFX/main" 2>/dev/null)" = "$_c10" ] || fixture_fail "cell 10: push.git does not hold the new commit"
backlog cfgrefuse "$_c10" b10
if [ "$_tick10" -ne 1 ]; then
    t_fail "10: the fixture's own tick did not refuse the commit (rc $_tick10, want 1): nothing can be said about the stepwise push"
elif [ "$_brc" -ne 1 ] || [ "$(sref)" != "$_r10" ]; then
    t_fail "10: with pushIdentity=refuse the tick held $_c10_8 back, and \`push backlog $_c10_8\` with the same config exited $_brc (want 1) with the remote's main at '$(sref)' (want still '$_r10'): the stepwise push moves the same ref unjudged -- $(tail -n 2 "$PH/push.log" | tr '\n' '|' | head_bytes 200)"
elif ! grep -q "identity (main): $_c10_8 " "$tmp/b10.err"; then
    t_fail "10: the stepwise push refused, and its output does not name the commit with the ledger's reasons (want a line \"identity (main): $_c10_8 ...\"): $(tr '\n' '|' < "$tmp/b10.err" | head_bytes 300)"
elif ! tail -n 3 "$PH/push.log" | grep -q "backlog: the identity check refused .*stop"; then
    t_fail "10: push.log has no \`backlog: the identity check refused ...: stop\` line for the step: $(tail -n 3 "$PH/push.log" | tr '\n' '|' | head_bytes 300)"
else
    t_ok "10: the stepwise push is judged: with pushIdentity=refuse \`push backlog\` does not push a commit without the trailers (rc 1, the remote's main unmoved, the commit named with the ledger's reasons, a stop line in push.log)"
fi

# --- 11: the stepwise push under warn: named and pushed ------------------------
backlog cfgwarn "$_c10" b11
if [ "$_brc" -eq 0 ] && [ "$(sref)" = "$_c10" ] && grep -q "identity (main): $_c10_8 " "$tmp/b11.err" && grep -q "(warn)" "$tmp/b11.err"; then
    t_ok "11: with pushIdentity=warn the stepwise push names the commit as a warning and pushes it"
else
    t_fail "11: with pushIdentity=warn \`push backlog $_c10_8\` exited $_brc (want 0), the remote's main is '$(sref)' (want '$_c10'), and its output $(grep -c "identity (main): $_c10_8 " "$tmp/b11.err") time(s) names the commit (want 1) with $(grep -c '(warn)' "$tmp/b11.err") warn line(s): $(tr '\n' '|' < "$tmp/b11.err" | head_bytes 300)"
fi

# --- 12: the stepwise push honours host.ledgerAccept ---------------------------
GIT_AUTHOR_NAME="Ledger" GIT_AUTHOR_EMAIL="$IDADDR" \
GIT_COMMITTER_NAME="Ledger" GIT_COMMITTER_EMAIL="$IDADDR" \
git -C "$tmp/dir/team" -c user.name="Ledger" -c user.email="$IDADDR" \
    commit -q --allow-empty -m "team: main, accepted for the stepwise push: right identity, no trailers" \
    --trailer "Co-Authored-By: jichi 0.13.0 <$IDADDR>" || fixture_fail "cell 12 commit"
hfetch || fixture_fail "mirror fetch after cell 12 commit"
_c12=$(mref); _c12_8=$(printf '%.8s' "$_c12")
tick cfgrefuse t12
_tick12=$_trc
backlog cfgrefuse "$_c12" b12a
_b12a=$_brc; _s12a=$(sref)
printf '%s 2026-12-04 the F54 fixture\n' "$_c12" > "$tmp/accept9"
backlog cfgaccept "$_c12" b12b
if [ "$_tick12" -eq 1 ] && [ "$_b12a" -eq 1 ] && [ "$_s12a" = "$_c10" ] && [ "$_brc" -eq 0 ] && [ "$(sref)" = "$_c12" ]; then
    t_ok "12: the stepwise push honours host.ledgerAccept as the tick does: without the list the commit is refused (the tick and the stepwise push alike), with it the stepwise push lands it"
else
    t_fail "12: a commit with the right identity and missing trailers: the tick without the accept list exited $_tick12 (want 1); \`push backlog\` without it exited $_b12a (want 1) with the remote's main at '$_s12a' (want '$_c10'); with the commit listed in host.ledgerAccept it exited $_brc (want 0) with the remote's main at '$(sref)' (want '$_c12'): $(tr '\n' '|' < "$tmp/b12b.err" | head_bytes 240)"
fi

t_done
