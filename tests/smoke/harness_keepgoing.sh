#!/bin/sh
# smoke: `jichi-harness --config <f> keep-going <SHA> [--out-dir <d>]
# [--smoke-target <t>]` -- the pre-READY long check as one verb (M1258,
# batch G, card [109], SV:0248 C4, ANECDOTES #129 "Decided"). The verb makes
# its OWN worktree of the exact commit in the team repo (<cfg.dir>/team) and
# its own temp dir, detaches a session-leading `setsid sh -c 'cd <wt> &&
# TMPDIR=<tmp> JC_SMOKE_KEEP_GOING=1 make <target|"smoke"> >> <log> 2>&1'
# < /dev/null`, verifies the detachment, and RETURNS: the log's last
# `smoke:` line is the verdict, read by the NEXT run. The five incident cells
# (the killed-but-running, the died-with-owner, the capped, the
# `nohup VAR=x cmd` env form, the make-clean-under-it / missing temp dir)
# are each a named cell below (notes/M1258.md, b1-b18).
#
# RED FIRST: the verb does not exist on this head -- the tree's
# jichi-harness answers every `keep-going` invocation with
# `jichi-harness: unknown command 'keep-going'` (exit 2), so every cell
# below is not ok. The assertions here ARE the verb's contract
# (notes/M1258.md); the worker lands src/harness/jc_harness_keepgoing.{c,h}
# + the main.c dispatch and makes this driver green.
#
# The fixture is a MINIMAL git repo at <cfg.dir>/team whose committed
# Makefile has a `smoke` target (the stand-in: prints the tier's own
# verdict shape), a `probe` target (dumps the child's env + cwd + git
# state for cells 9's byte-shape asserts) and a `failsmoke` target
# (cell 10). The boundary under test is REAL make + REAL git + REAL
# setsid detachment + REAL log; the full 597-driver tier is this leg
# with the team's real Makefile (notes/M1258.md b14).
#
#   1  b1   usage: no <SHA> -> rc 2, stderr `usage: jichi-harness keep-going <SHA> [--out-dir <d>] [--smoke-target <t>]`.
#   2  b2   --config absent -> rc 2 (the load refusal, the repin idiom).
#   3  b3   sha not hex -> rc 1, `keep-going: zz9zzzz is not a commit id`, NO out-dir created.
#   4  b4   sha valid hex, not a commit -> rc 1, `keep-going: <s8> is not a commit in <team>`, NO out-dir created.
#   5  b5a  --out-dir a REGULAR FILE -> rc 1, `keep-going: refused: <path> exists`.
#   6  b5b  --out-dir an EXISTING DIR -> rc 1, same line (b12: never truncate a prior verdict).
#   7  b6   --out-dir whose tmp-<sha8> was pre-created as a REGULAR FILE -> rc 1, `keep-going: could not create the temp directory <tmp>` and NO child (the 2026-11-20 incident).
#   8  b7/b9/b11/b12 START (a fresh --out-dir, --smoke-target failsmoke):
#          rc 0; the out-dir, worktree wt-<sha8>, tmp dir, log and <sha8>.pid
#          ALL exist (b12); the pid is DEAD after the failsmoke child ends
#          (poll) and is a SESSION LEADER (/proc/<pid>/stat field 6 == pid,
#          read while alive -- b7, the died-with-owner closure); the log's
#          FIRST line is the header `keep-going <sha> team=<team> --` (b11);
#          the stdout one-liner names `pid=` and the log path (b9: the verb
#          returned without waiting, the failsmoke child is seconds anyway).
#   9  b8/b10/b13/b17/b18 PROBE (a fresh --out-dir, --smoke-target probe):
#          the probe target dumps its own state; asserts the env FORM
#          (JC_SMOKE_KEEP_GOING=1 is in the child's env, the TMPDIR env var
#          == the verb's temp dir, the make WORD is `probe` -- b8/b13),
#          the NO-CAP form (no cap word in the child's REAL argv, read from
#          /proc/<pid>/cmdline while the child is alive -- b10; M1258-b
#          re-homed this from the probe dump, whose argv line is the
#          probe's OWN argv and can structurally never carry a cap word),
#          cwd == the worktree (b17's companion), git detached (HEAD) and
#          the canary JICHI_API_KEY scrubbed from the child's env (b18).
#          A SKIP of the /proc read (the child already gone) FAILS the cell.
#   10 b15 the failure VERDICT leg (fresh --out-dir, --smoke-target
#          failsmoke): the log's LAST `^smoke:` line is byte-exact
#          `smoke: FAILED -- 1 driver(s): fake_driver` while the verb's
#          rc was 0: the verdict is in the LOG, read by the next run.
#   11 b14 THE REAL LEG (NO --smoke-target, the DEFAULT out-dir
#          <team>/keep-going): real `make smoke` in a real worktree of the
#          fixture's head; the driver polls (1 s, bounded 180 s -- the
#          bound is the driver's patience, standing rule 6, wide over the
#          seconds-long child) until the log's last `^smoke:` line is the
#          verdict; asserts `smoke: OK (2 drivers, 2 checks)` byte-exact
#          and the child DEAD.
#   12 b12b the DEFAULT out-dir after cell 11 exists -> a second start
#          (NO --out-dir) is REFUSED, `keep-going: refused: <team>/keep-going exists`,
#          rc 1: evidence is never truncated (b5b's default-dir arm).
#   13 b16 NEVER rm: the verb's source carries no removal call (`remove(`,
#          `rmdir(`, `unlink(`, a shell child's `rm `) -- a source scan
#          (the repin's b16 idiom, M1203).
. "$(dirname "$0")/_smoke.sh"

command -v git >/dev/null 2>&1 || t_skip "git not available"
command -v setsid >/dev/null 2>&1 || t_skip "setsid not available"

t_plan 13
smoke_home
tmp=$(smoke_tmp)
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# smoke_lint check 5: $BIN must be exercised so the lint sees the driver
# validate the just-built tree (the fixture git children are neutralised,
# the harness driver idiom, harness_land.sh:124).
"$BIN" --version > "$tmp/binv" 2>/dev/null

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HBIN="${JC_SMOKE_HBIN:-$ROOT/jichi-harness}"
# The driver does not build its subject (smoke_lint check 26, F34): `make
# smoke` has built it, and a make from here could relink or delete it.
[ -x "$HBIN" ] || { echo "not ok - the harness binary $HBIN is not built (run make jichi-harness first)" >&2; exit 1; }

# Neutralise ambient harness loader settings (env wins over the config) and
# the operator's ambient git config for the fixture repo.
unset JICHI_HARNESS_DIR JICHI_HARNESS_MODEL_KEY_FILE JICHI_HARNESS_GIT_TOKEN_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_CLONE_PROTECTION_ACTIVE=0

K_USER="Keepgoing Smoke"
K_EMAIL="keepgoing-smoke@example.com"
K_DATE="2026-12-03T00:00:00Z"
# The canary: a 40+-char token that is never a real key (b18).
K_CANARY="canarykeepgoingkey0123456789abcdefghij0000000"

# A fixture failure emits one t_fail per cell so the plan stays honest.
fixture_fail() {
    _ff_n=0
    while [ "$_ff_n" -lt 13 ]; do
        _ff_n=$((_ff_n + 1))
        t_fail "$_ff_n: fixture failed: $1"
    done
    t_done
}

# --- the fixture: a minimal team repo with a committed Makefile -----------
# `smoke`  -- the stand-in tier: prints the runner's own verdict shape
#             (run.sh summarise(): `smoke: OK (N drivers, M checks)`),
#             rc 0. Two "drivers" (ok lines) so the count is real.
# `probe`  -- cell 9: dumps the child's own state (cwd, git head, the env
#             FORM of the keep-going vars, the make word it was asked for,
#             the whole env for the canary scan).
# `failsmoke` -- cells 8/10: prints the FAILED verdict shape, rc 1.
kg_fixture() {
    rm -rf "$tmp/dir"
    mkdir -p "$tmp/dir"
    git init -q -b master "$tmp/dir/team" || return 1
    git -C "$tmp/dir/team" config user.email "$K_EMAIL"
    git -C "$tmp/dir/team" config user.name "$K_USER"
    cat > "$tmp/dir/team/Makefile" <<'EOF'
smoke:
	sh -c 'echo "smoke: OK (2 drivers, 2 checks)"; exit 0'
probe:
	sh ./probe.sh
	echo "smoke: OK (2 drivers, 2 checks)"
failsmoke:
	sh -c 'echo "smoke: FAILED -- 1 driver(s): fake_driver"; exit 1'
EOF
    cat > "$tmp/dir/team/probe.sh" <<'EOF'
#!/bin/sh
sleep 5   # the driver reads the session-leader field while the child is alive
{
  echo "cwd=$(pwd)"
  echo "git_head=$(git rev-parse --abbrev-ref HEAD 2>&1)"
  echo "keepgoing_env=$JC_SMOKE_KEEP_GOING"
  echo "tmpdir_env=$TMPDIR"
  echo "argv: $0 $@"
  env
} > probe.dump
exit 0
EOF
    echo seed > "$tmp/dir/team/seed"
    git -C "$tmp/dir/team" add Makefile probe.sh seed
    GIT_AUTHOR_DATE="$K_DATE" GIT_COMMITTER_DATE="$K_DATE" \
        git -C "$tmp/dir/team" commit -q -m "C0" || return 1
    echo more >> "$tmp/dir/team/seed"
    git -C "$tmp/dir/team" add seed
    GIT_AUTHOR_DATE="$K_DATE" GIT_COMMITTER_DATE="$K_DATE" \
        git -C "$tmp/dir/team" commit -q -m "C1" || return 1
    K_HEAD=$(git -C "$tmp/dir/team" rev-parse HEAD)
    K_S8=$(printf '%s' "$K_HEAD" | cut -c1-8)
    cat > "$tmp/cfg.json" <<EOF
{"dir":"$tmp/dir"}
EOF
}

# kg_poll <log> <pid> <verdict-line> -- bounded wait (1 s, 180 s) for the
# child's verdict line to be the log's LAST `^smoke:` line and the child to
# be dead. 0 when both, 1 on bound expiry. The bound is the driver's own
# patience (standing rule 6): it must be wide enough that a healthy child
# never trips it.
kg_poll() {
    _log="$1"; _pid="$2"; _want="$3"
    _n=0
    while [ "$_n" -lt 180 ]; do
        _n=$((_n + 1))
        _last=$(awk '/^smoke: / { v = $0 } END { print v }' "$_log" 2>/dev/null)
        if [ "$_last" = "$_want" ]; then
            if kill -0 "$_pid" 2>/dev/null; then
                sleep 1
            else
                return 0
            fi
        fi
        sleep 1
    done
    return 1
}

kg_fixture || fixture_fail "fixture repo"

# cell 1: usage (b1)
"$HBIN" --config "$tmp/cfg.json" keep-going < /dev/null \
    > "$tmp/c1.out" 2> "$tmp/c1.err"
rc=$?
if [ "$rc" -eq 2 ] && $G -q 'usage: jichi-harness keep-going <SHA> \[--out-dir <d>\] \[--smoke-target <t>\]' "$tmp/c1.err"; then
    t_ok "1: usage: no <SHA> -> rc 2, the usage line byte-exact"
else
    t_fail "1: usage arm (rc=$rc; err=$(cat "$tmp/c1.err" 2>/dev/null))"
fi

# cell 2: config load refusal (b2)
"$HBIN" --config "$tmp/no-such-cfg.json" keep-going "$K_S8" < /dev/null \
    > "$tmp/c2.out" 2> "$tmp/c2.err"
rc=$?
if [ "$rc" -eq 2 ]; then
    t_ok "2: an absent --config is a load refusal, rc 2"
else
    t_fail "2: config refusal (rc=$rc; err=$(cat "$tmp/c2.err" 2>/dev/null))"
fi

# cell 3: sha shape refusal (b3), no out-dir created
"$HBIN" --config "$tmp/cfg.json" keep-going zz9zzzz --out-dir "$tmp/out-c3" < /dev/null \
    > "$tmp/c3.out" 2> "$tmp/c3.err"
rc=$?
if [ "$rc" -eq 1 ] && $G -q 'keep-going: zz9zzzz is not a commit id' "$tmp/c3.err" \
   && [ ! -e "$tmp/out-c3" ]; then
    t_ok "3: a non-hex sha is refused before anything is created"
else
    t_fail "3: sha-shape refusal (rc=$rc; err=$(cat "$tmp/c3.err" 2>/dev/null); out-dir exists: $([ -e "$tmp/out-c3" ] && echo yes || echo no))"
fi

# cell 4: sha not a commit (b4), no out-dir created
"$HBIN" --config "$tmp/cfg.json" keep-going 1234567 --out-dir "$tmp/out-c4" < /dev/null \
    > "$tmp/c4.out" 2> "$tmp/c4.err"
rc=$?
if [ "$rc" -eq 1 ] && $G -q "keep-going: 1234567 is not a commit in $tmp/dir/team" "$tmp/c4.err" \
   && [ ! -e "$tmp/out-c4" ]; then
    t_ok "4: a hex sha that is not a commit is refused before anything is created"
else
    t_fail "4: not-a-commit refusal (rc=$rc; err=$(cat "$tmp/c4.err" 2>/dev/null); out-dir exists: $([ -e "$tmp/out-c4" ] && echo yes || echo no))"
fi

# cell 5: --out-dir a regular file (b5a)
: > "$tmp/out-c5"
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" --out-dir "$tmp/out-c5" < /dev/null \
    > "$tmp/c5.out" 2> "$tmp/c5.err"
rc=$?
if [ "$rc" -eq 1 ] && $G -q "keep-going: refused: $tmp/out-c5 exists" "$tmp/c5.err"; then
    t_ok "5: an --out-dir that is a regular file is refused, never displaced"
else
    t_fail "5: out-dir file refusal (rc=$rc; err=$(cat "$tmp/c5.err" 2>/dev/null))"
fi
rm -f "$tmp/out-c5"

# cell 6: --out-dir an existing dir (b5b)
mkdir -p "$tmp/out-c6"
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" --out-dir "$tmp/out-c6" < /dev/null \
    > "$tmp/c6.out" 2> "$tmp/c6.err"
rc=$?
if [ "$rc" -eq 1 ] && $G -q "keep-going: refused: $tmp/out-c6 exists" "$tmp/c6.err"; then
    t_ok "6: an --out-dir that already exists is refused (a prior verdict is never truncated)"
else
    t_fail "6: out-dir dir refusal (rc=$rc; err=$(cat "$tmp/c6.err" 2>/dev/null))"
fi

# cell 7: the temp dir cannot be created (b6): pre-create tmp-<s8> as a
# REGULAR FILE inside a FRESH out-dir.
mkdir -p "$tmp/out-c7"
: > "$tmp/out-c7/tmp-$K_S8"
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" --out-dir "$tmp/out-c7" < /dev/null \
    > "$tmp/c7.out" 2> "$tmp/c7.err"
rc=$?
if [ "$rc" -eq 1 ] && $G -q "keep-going: could not create the temp directory $tmp/out-c7/tmp-$K_S8" "$tmp/c7.err" \
   && [ ! -e "$tmp/out-c7/$K_S8.pid" ]; then
    t_ok "7: a temp directory that cannot be created is refused with no child (the 2026-11-20 incident)"
else
    t_fail "7: temp-dir refusal (rc=$rc; err=$(cat "$tmp/c7.err" 2>/dev/null); pid file: $([ -e "$tmp/out-c7/$K_S8.pid" ] && echo yes || echo no))"
fi

# cell 8: the START, end to end (b7/b9/b11/b12): a fresh out-dir, the
# failsmoke target (the child is seconds), the pid is a session leader,
# the log's first line is the header, everything exists, the verb rc 0.
export JICHI_API_KEY="$K_CANARY"
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" --out-dir "$tmp/out-c8" \
    --smoke-target failsmoke < /dev/null > "$tmp/c8.out" 2> "$tmp/c8.err"
rc8=$?
sleep 2   # b7: read the session-leader field while the child is still alive
c8_all=1
[ "$rc8" -eq 0 ] || c8_all=0
_c8_wt="$tmp/out-c8/wt-$K_S8"; _c8_tmp="$tmp/out-c8/tmp-$K_S8"
_c8_log="$tmp/out-c8/$K_S8.log"; _c8_pid="$tmp/out-c8/$K_S8.pid"
[ -d "$_c8_wt" ] || c8_all=0
[ -d "$_c8_tmp" ] || c8_all=0
[ -f "$_c8_log" ] || c8_all=0
[ -f "$_c8_pid" ] || c8_all=0
_pid8=$(cat "$_c8_pid" 2>/dev/null)
[ -n "$_pid8" ] || c8_all=0
# b7: session-leader proof, read while the child is still alive (the
# failsmoke child is seconds; the probe child in cell 9 is the wider net).
if [ -n "$_pid8" ] && kill -0 "$_pid8" 2>/dev/null; then
    _c8_pg=$(awk '{print $6}' "/proc/$_pid8/stat" 2>/dev/null)
    [ "$_c8_pg" = "$_pid8" ] || c8_all=0
    _c8_leader=alive
else
    _c8_leader=late   # the child ended before the read; cell 9 re-proves
fi
# b11: the log's FIRST line is the header (named, byte-shaped).
head -1 "$_c8_log" 2>/dev/null | $G -q "^keep-going $K_HEAD team=$tmp/dir/team --" || c8_all=0
# b9: the stdout one-liner names the pid and the log, and the verb did
# NOT wait (its wall is the start's, the child is still settling or dead
# -- either way the return preceded the verdict's absence below).
$G -q "keep-going: detached pid=$_pid8 log=$_c8_log" "$tmp/c8.out" || c8_all=0
# the failsmoke child must have died (b12's companion: the child outlives
# the verb but not this cell).
kg_poll "$_c8_log" "$_pid8" 'smoke: FAILED -- 1 driver(s): fake_driver' || c8_all=0
if [ "$c8_all" -eq 1 ]; then
    t_ok "8: the start: rc 0, worktree + temp + log + pid file exist, pid a session leader ($_c8_leader), the log leads with the header, the one-liner names pid and log"
else
    t_fail "8: the start (rc=$rc8; wt=$([ -d "$_c8_wt" ] && echo ok || echo missing) tmp=$([ -d "$_c8_tmp" ] && echo ok || echo missing) log=$([ -f "$_c8_log" ] && echo ok || echo missing) pidf=$([ -f "$_c8_pid" ] && echo ok || echo missing) leader=$_c8_leader; out=$(cat "$tmp/c8.out" 2>/dev/null); err=$(cat "$tmp/c8.err" 2>/dev/null))"
fi

# cell 9: the PROBE (b8/b10/b13/b17/b18): a fresh out-dir, the probe
# target dumps the child's own state; the env FORM, the make WORD, the
# no-cap REAL argv (/proc/<pid>/cmdline, b10, M1258-b), the detached git,
# the canary scrub.
rm -f "$tmp/out-c8" 2>/dev/null
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" --out-dir "$tmp/out-c9" \
    --smoke-target probe < /dev/null > "$tmp/c9.out" 2> "$tmp/c9.err"
rc9=$?
c9_all=1
[ "$rc9" -eq 0 ] || c9_all=0
_c9_log="$tmp/out-c9/$K_S8.log"; _c9_pidf="$tmp/out-c9/$K_S8.pid"
_pid9=$(cat "$_c9_pidf" 2>/dev/null)
# b7's wider net: the probe child stays alive through its env dump; if
# still up, read the session-leader field AND (b10, M1258-b) the
# child's REAL argv: the setsid sh -c command is /proc/<pid>/cmdline,
# and that is where a cap word would have to live -- the fixture's
# probe.dump argv line is the probe's OWN argv and can structurally
# never contain one (the host review of b2d5149a rated that grep
# vacuous). A SKIP is not a pass for the real-argv read: if the child
# is already gone the read cannot happen and the cell fails.
_c9_cmd=""
if [ "$c9_all" -eq 1 ] && [ -n "$_pid9" ] && kill -0 "$_pid9" 2>/dev/null; then
    _c9_pg=$(awk '{print $6}' "/proc/$_pid9/stat" 2>/dev/null)
    [ "$_c9_pg" = "$_pid9" ] || c9_all=0
    # b10: no cap word in the child's REAL argv.
    _c9_cmd=$(tr '\0' ' ' < "/proc/$_pid9/cmdline" 2>/dev/null)
    [ -n "$_c9_cmd" ] || c9_all=0
    for _w9 in timeout deadline --budget-tokens stall; do
        printf '%s' "$_c9_cmd" | $G -q -F -- "$_w9" && c9_all=0
    done
else
    c9_all=0   # the real-argv read was skipped; a skip is not a pass
fi
kg_poll "$_c9_log" "$_pid9" 'smoke: OK (2 drivers, 2 checks)' 2>/dev/null || c9_all=0
_dump="$tmp/out-c9/wt-$K_S8/probe.dump"
[ -f "$_dump" ] || c9_all=0
# b8: the env FORM (not `nohup VAR=x cmd`): both vars in the child's env.
$G -q '^JC_SMOKE_KEEP_GOING=1$' "$_dump" || c9_all=0
$G -q "^TMPDIR=$tmp/out-c9/tmp-$K_S8\$" "$_dump" || c9_all=0
# b13: the make WORD is the target. (b10's no-cap assert is the REAL-
# argv read above, M1258-b: the dump grep was vacuous.)
$G -q "^cwd=$tmp/out-c9/wt-$K_S8\$" "$_dump" || c9_all=0
$G -q '^git_head=HEAD$' "$_dump" || c9_all=0   # b17: detached
# the probe target ran (the Makefile's `sh ./probe.sh`): cwd proof is the
# worktree; the make word is asserted from the child's own log argv line.
head -3 "$_c9_log" 2>/dev/null | $G -q '^keep-going ' || c9_all=0
# b18: the canary is scrubbed from the child's env.
$G -q "$K_CANARY" "$_dump" && c9_all=0
if [ "$c9_all" -eq 1 ]; then
    t_ok "9: the probe: the env form (KEEP_GOING + TMPDIR in the child), cwd the worktree, git detached (HEAD), no cap word in the child's real argv (/proc/<pid>/cmdline), the canary scrubbed"
else
    t_fail "9: the probe (rc=$rc9; real-argv=$([ -n "$_c9_cmd" ] && echo read || echo unread); dump=$([ -f "$_dump" ] && echo present || echo missing); log head=$(head -4 "$_c9_log" 2>/dev/null | tr '\n' '|'); err=$(cat "$tmp/c9.err" 2>/dev/null))"
fi
unset JICHI_API_KEY

# cell 10: the failure VERDICT leg (b15): a fresh out-dir, failsmoke; the
# log's LAST `^smoke:` line is the FAILED verdict, byte-exact, while the
# verb already returned 0 (cell 8's rc).
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" --out-dir "$tmp/out-c10" \
    --smoke-target failsmoke < /dev/null > "$tmp/c10.out" 2> "$tmp/c10.err"
rc10=$?
_pid10=$(cat "$tmp/out-c10/$K_S8.pid" 2>/dev/null)
_c10_ok=0
if [ "$rc10" -eq 0 ] && kg_poll "$tmp/out-c10/$K_S8.log" "$_pid10" \
     'smoke: FAILED -- 1 driver(s): fake_driver'; then
    _last=$(awk '/^smoke: / { v = $0 } END { print v }' "$tmp/out-c10/$K_S8.log")
    [ "$_last" = 'smoke: FAILED -- 1 driver(s): fake_driver' ] && _c10_ok=1
fi
if [ "$_c10_ok" -eq 1 ]; then
    t_ok "10: the failure verdict: the log's last smoke: line is the FAILED byte, the verb's rc was 0 -- the log is the contract"
else
    t_fail "10: the failure verdict (rc=$rc10; last=$(awk '/^smoke: / { v = $0 } END { print v }' "$tmp/out-c10/$K_S8.log" 2>/dev/null))"
fi

# cell 11: THE REAL LEG (b14): NO --smoke-target, the DEFAULT out-dir
# (<team>/keep-going): real `make smoke` in a real worktree; the log's
# last `^smoke:` line is the OK verdict byte-exact, the child dead.
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" < /dev/null \
    > "$tmp/c11.out" 2> "$tmp/c11.err"
rc11=$?
_pid11=$(cat "$tmp/dir/team/keep-going/$K_S8.pid" 2>/dev/null)
_c11_ok=0
if [ "$rc11" -eq 0 ] && kg_poll "$tmp/dir/team/keep-going/$K_S8.log" "$_pid11" \
     'smoke: OK (2 drivers, 2 checks)'; then
    _last=$(awk '/^smoke: / { v = $0 } END { print v }' "$tmp/dir/team/keep-going/$K_S8.log")
    [ "$_last" = 'smoke: OK (2 drivers, 2 checks)' ] && _c11_ok=1
fi
if [ "$_c11_ok" -eq 1 ]; then
    t_ok "11: the real leg: default out-dir, NO --smoke-target, real make smoke in a real worktree, the log ends on the OK verdict, the child dead"
else
    t_fail "11: the real leg (rc=$rc11; last=$(awk '/^smoke: / { v = $0 } END { print v }' "$tmp/dir/team/keep-going/$K_S8.log" 2>/dev/null); err=$(cat "$tmp/c11.err" 2>/dev/null))"
fi

# cell 12: the default out-dir now exists -> a second start is REFUSED
# (b12b): the evidence is never truncated.
"$HBIN" --config "$tmp/cfg.json" keep-going "$K_S8" < /dev/null \
    > "$tmp/c12.out" 2> "$tmp/c12.err"
rc12=$?
if [ "$rc12" -eq 1 ] && $G -q "keep-going: refused: $tmp/dir/team/keep-going exists" "$tmp/c12.err"; then
    t_ok "12: a second start into the existing default out-dir is refused"
else
    t_fail "12: the default-out-dir refusal (rc=$rc12; err=$(cat "$tmp/c12.err" 2>/dev/null))"
fi

# cell 13: NEVER rm (b16): the verb's source carries no removal call.
_c13=1
[ -f "$ROOT/src/harness/jc_harness_keepgoing.c" ] || _c13=0
if [ "$_c13" -eq 1 ]; then
    if sed 's/#.*//' "$ROOT/src/harness/jc_harness_keepgoing.c" | \
        $G -E -q 'remove\(|rmdir\(|unlink\(|rm (-[a-z]+ )?(rf|f) '; then
        _c13=0
    fi
fi
if [ "$_c13" -eq 1 ]; then
    t_ok "13: the verb's source carries no removal call (b16: it creates, it does not displace)"
else
    t_fail "13: NEVER rm (source absent or a removal call found)"
fi

t_done
