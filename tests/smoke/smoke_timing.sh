#!/bin/sh
# smoke: the runner times its drivers (M1262, SV:0033, card [205]).
#
# run.sh must print ONE `smoke-time: <driver> <seconds>` line per driver it
# runs (after the driver's rc branch, so a failed driver is timed too), and
# at the tier's end, AFTER the existing verdict line, the ten slowest (fewer
# when the population is under ten) descending by seconds. The prefix is
# `smoke-time:` on purpose: the host gate's red note is built from `^smoke:`
# lines, and a line beginning `smoke-time:` does NOT match that pattern (the
# colon must follow `smoke` directly), so the timing lines are invisible to
# every host parser while still greppable in the log. Checks 4, 5 and 6
# assert exactly that.
#
# Teeth: a THROWAWAY copy of the real run.sh in a scratch root (the
# smoke_identity shape), with a fake jichi and THREE fake drivers of
# DIFFERENT known durations (slow 3 s > mid 1 s > fast 0.2 s). The copy's
# tier loops are rewritten so the scratch tier runs exactly fast, mid,
# slow, once each.
#
# RED FIRST: at this driver's own commit the copy is the UNFIXED run.sh, so
# checks 2, 3 and 8 are red (no timing lines exist yet); checks 1, 4, 5, 6
# and 7 are green controls.
#
# Budget: the 60 s tier list entry (run.sh). Two scratch-tier runs -- the
# green run (the three fakes once) and the red run (the fakes plus the one
# standalone retry the failing one owes): ~15 s.
. "$(dirname "$0")/_smoke.sh"

t_plan 8
# The absolute path, where there is one: in an agent session bare `grep` can be a
# shell function (CLAUDE.md). But guarded -- Debian 9 predates the merged /usr and
# has only /bin/grep, and a driver died there of "not found" (V2f, 2026-09-24).
G=/usr/bin/grep
[ -x "$G" ] || G=grep
tmp=$(smoke_tmp)

# The guard: a red here must be about the RUNNER, not about a missing build.
# (Also what lint check 5's $BIN rule asks of a non-lint driver.)
if [ ! -x "$BIN" ]; then
    t_fail "the tier binary is missing -- build jichi first (a red here is not evidence about the runner)"
else
    t_ok "the tier binary is present ($BIN)"
fi

# --- the throwaway root ------------------------------------------------------
root="$tmp/root"
here_d="$root/tests/smoke"
mkdir -p "$root/tests/tools" "$here_d"

# The fake binary: a trivial shell script (the fakes never run it; it only
# satisfies run.sh's presence probe and the identity re-check).
printf '#!/bin/sh\nprintf fakejichi\\n\n' > "$root/jichi"
chmod 755 "$root/jichi"

# The tools run.sh probes for at start (stubs: the fakes never run them).
for t in mockmodel "pty""drive" jsonq sockq sigdfl; do
    printf '#!/bin/sh\nexit 0\n' > "$root/tests/tools/$t"
    chmod 755 "$root/tests/tools/$t"
done
# sigdfl alone is not a no-op stub: the copied run.sh starts every driver
# THROUGH it (start_driver runs `sigdfl sh DRIVER.sh`), so the stub must pass
# its arguments on, or no fake driver would ever run and every cell below
# would fail over nothing (P132 added it as the fifth probed tool).
printf '#!/bin/sh\nexec "$@"\n' > "$root/tests/tools/sigdfl"
chmod 755 "$root/tests/tools/sigdfl"

# The REAL runner, copied, so its here=/root= derivation lands on the
# scratch root. The tier loops are then rewritten so the scratch tier runs
# EXACTLY fast, mid, slow, once each: the 60 s loop (header begins with its
# first driver, smoke_lint) gets its driver list replaced by the three
# fakes (its body -- echo, run_driver, done -- stays), and the 120 s loop
# (header begins with `setup`) and the 600 s loop are dropped HEADER AND
# BODY. Anchoring on the header's first driver keeps this working when the
# fix grows run.sh. The subset branch (no args here) and the tools-probe
# loop (a ONE-line `; do` header) are left alone.
cp "$SMOKE_DIR/run.sh" "$here_d/run.sh"
awk '
{
    line = $0
    if (mode == "list") { if (line ~ /; do$/) mode = ""; next }
    if (mode == "loop") { if (line ~ /^done$/)   mode = ""; next }
    if (line ~ /^SLOW_600=/)                     next
    else if (line ~ /^for t in \$SLOW_600;/)     { mode = "loop"; next }
    else if (line ~ /^for t in setup /)          { mode = "loop"; next }
    else if (line ~ /^for t in smoke_lint /)     { print "for t in fast mid slow; do"; mode = "list"; next }
    print
}' "$here_d/run.sh" > "$here_d/run.sh.new" && mv "$here_d/run.sh.new" "$here_d/run.sh"
chmod 755 "$here_d/run.sh"

# The fake drivers: three different known durations. TAP plan 0: the runner
# counts the plan and the ok lines, and 0 = 0 is a valid driver, so the
# scratch verdict is `smoke: OK (3 drivers, 0 checks)` -- the shape the
# byte-identical cell (check 5) pins.
printf '#!/bin/sh\nsleep 3\necho 1..0\nexit 0\n'   > "$here_d/slow.sh"
printf '#!/bin/sh\nsleep 1\necho 1..0\nexit 0\n'   > "$here_d/mid.sh"
printf '#!/bin/sh\nsleep 0.2\necho 1..0\nexit 0\n' > "$here_d/fast.sh"
for t in slow mid fast; do chmod 755 "$here_d/$t.sh"; done

# --- the green run: all three fakes pass -------------------------------------
# The inner run resolves the scratch $root/jichi, never the outer tier's
# binary: unset the inherited binary-name variables (the smoke_identity
# idiom), and keep the real HOME (the fakes touch nothing).
log="$tmp/out"
( unset JC_SMOKE_BIN JC_SMOKE_EXTRA; export JC_SMOKE_KEEP_HOME=1; \
  exec sh "$here_d/run.sh" ) > "$log" 2>&1
rc=$?

# --- the red run: the slowest fake fails (keep-going) -------------------------
# KEEP_GOING=1 so the tier completes: the FAILED line names the fake, the rc is
# non-zero, the green line is absent, and the ten-slowest section still prints
# (a failing driver is timed too, B1/B4).
printf '#!/bin/sh\nsleep 3\necho 1..0\necho "not ok 1 - deliberate fake failure"\nexit 1\n' \
    > "$here_d/slow.sh"
chmod 755 "$here_d/slow.sh"
log_f="$tmp/out_f"
( unset JC_SMOKE_BIN JC_SMOKE_EXTRA; export JC_SMOKE_KEEP_HOME=1; export JC_SMOKE_KEEP_GOING=1; \
  exec sh "$here_d/run.sh" ) > "$log_f" 2>&1
rc_f=$?

# 2: one `smoke-time: <driver> <seconds>` line per fake driver, naming it,
#    with a non-negative integer of wall seconds.
if [ "$rc" -eq 0 ]; then
    _miss=""
    for _d in slow mid fast; do
        "$G" -q "^smoke-time: $_d [0-9][0-9]*$" "$log" || _miss="$_miss $_d"
    done
    if [ -z "$_miss" ]; then
        t_ok "one smoke-time line per fake driver, each naming it with an integer"
    else
        t_fail "expected one 'smoke-time: <driver> <seconds>' line per fake driver; missing:$_miss (rc=$rc): $(head_bytes 400 "$log" | tr '\n' '; ')"
    fi
else
    t_fail "the green scratch run did not reach its verdict (rc=$rc): $(head_bytes 400 "$log" | tr '\n' '; ')"
fi

# 3: the ten-slowest section (population under ten -> all of them) lists the
#    fakes DESCENDING by the seconds it prints: all three present, the slow
#    fake ranked first (it sleeps strictly longer than the others, so no
#    integer-second rounding can tie it), and the seconds non-increasing.
if [ "$rc" -eq 0 ]; then
    n_rank=$( "$G" -c '^smoke-time: [0-9]*/[0-9]* ' "$log" 2>/dev/null || true )
    [ -z "$n_rank" ] && n_rank=0
    ranks=$("$G" '^smoke-time: [0-9]*/[0-9]* ' "$log")
    rank_first=$(printf '%s\n' "$ranks" | sed -n '1p')
    secs=$(printf '%s\n' "$ranks" | sed 's/.* [a-z]* //' | sed -n '1,3p')
    _s1=$(printf '%s\n' "$secs" | sed -n '1p')
    _s2=$(printf '%s\n' "$secs" | sed -n '2p')
    _s3=$(printf '%s\n' "$secs" | sed -n '3p')
    _names=$(printf '%s\n' "$ranks" | sed 's/.*[0-9]\/[0-9]* //; s/ [0-9][0-9]*$//' | sort | tr '\n' ' ')
    if [ "$n_rank" -eq 3 ] && [ "$_names" = "fast mid slow " ] \
       && printf '%s' "$rank_first" | grep -q ' slow ' \
       && [ "$_s1" -ge "$_s2" ] && [ "$_s2" -ge "$_s3" ]; then
        t_ok "the ten-slowest section ranks all three fakes descending (slow first, $_s1/$_s2/$_s3 s)"
    else
        t_fail "ten-slowest section wrong (ranks=$n_rank, first='${rank_first:-none}', secs=$_s1/$_s2/$_s3, names='${_names:-none}') -- want all three, slow first, descending"
    fi
else
    t_fail "the green scratch run did not reach its verdict (rc=$rc), cannot check the ten-slowest section"
fi

# 4: NO timing line matches the host parsers' pattern: "$G" -c
#    'smoke:' over the copy's smoke-time lines = 0 (the colon must follow
#    `smoke` directly, and a `smoke-time:` line has `-time` in between).
#    Green control both ways: before the fix the set is empty, after it is
#    every driver's line.
_time_lines=$( "$G" '^smoke-time' "$log" 2>/dev/null || true )
n_host=$(printf '%s\n' "$_time_lines" | "$G" -c 'smoke:' 2>/dev/null || true )
[ -z "$n_host" ] && n_host=0
if [ "$n_host" -eq 0 ]; then
    t_ok "no timing line matches the host parsers' pattern (grep -c 'smoke:' over the smoke-time lines = 0)"
else
    t_fail "$n_host timing line(s) match 'smoke:' -- the red-note universe changed: $(printf '%s\n' "$_time_lines" | "$G" 'smoke:' | head -3 | tr '\n' '; ')"
fi

# 5: the final verdict line is byte-identical in shape to run.sh's
#    summarise: three passing fakes, zero checks.
verdict_line=$("$G" '^smoke: OK ' "$log" | sed -n '$p')
if [ "$rc" -eq 0 ] && [ "$verdict_line" = "smoke: OK (3 drivers, 0 checks)" ]; then
    t_ok "the final verdict line is byte-identical ($verdict_line)"
else
    t_fail "the final verdict line is not 'smoke: OK (3 drivers, 0 checks)' (rc=$rc, got: '${verdict_line:-none}')"
fi

# 6: the timing adds NOTHING to the host's red-note universe: the `^smoke:`
#    lines of the green scratch run are exactly the two the current run.sh
#    already prints (the start identity line and the verdict) -- no more.
n_smoke=$( "$G" -c '^smoke:' "$log" 2>/dev/null || true )
[ -z "$n_smoke" ] && n_smoke=0
n_id=$( "$G" -c '^smoke: binary identity: ' "$log" 2>/dev/null || true )
[ -z "$n_id" ] && n_id=0
n_verdict=$( "$G" -c '^smoke: OK (3 drivers, 0 checks)$' "$log" 2>/dev/null || true )
[ -z "$n_verdict" ] && n_verdict=0
if [ "$n_smoke" -eq 2 ] && [ "$n_id" -eq 1 ] && [ "$n_verdict" -eq 1 ]; then
    t_ok "the red-note universe is unchanged (^smoke: lines: identity + verdict, nothing new)"
else
    t_fail "the ^smoke: universe changed (lines=$n_smoke, identity=$n_id, verdict=$n_verdict): $("$G" '^smoke:' "$log" | head -5 | tr '\n' '; ')"
fi

# 7: a failing driver is still NAMED and the tier is still RED: the FAILED
#    line names the fake, the rc is non-zero, and the green line is absent.
#    Green control: the fix must not touch the FAILED/verdict accounting.
failed_line=$( "$G" '^smoke: FAILED -- ' "$log_f" | sed -n '$p')
if [ "$rc_f" -ne 0 ] && [ -n "$failed_line" ] && printf '%s' "$failed_line" | grep -q 'slow' \
   && ! "$G" -q '^smoke: OK ' "$log_f"; then
    t_ok "a failing driver is still named and the tier is still red ($failed_line, rc=$rc_f)"
else
    t_fail "the failing driver did not turn the tier red the usual way (rc=$rc_f, FAILED='${failed_line:-none}'): $(head_bytes 400 "$log_f" | tr '\n' '; ')"
fi

# 8: AND the failing driver is TIMED too: its smoke-time line is present and
#    it tops the ten-slowest ranking (it is the slowest fake, even failing).
if "$G" -q '^smoke-time: slow [0-9][0-9]*$' "$log_f" \
   && "$G" '^smoke-time: [0-9]*/[0-9]* ' "$log_f" | sed -n '1p' | grep -q ' slow '; then
    t_ok "the failing driver is timed and ranks first in the ten-slowest section"
else
    t_fail "the failing driver was not timed or did not rank first in the ten-slowest section: $(head_bytes 400 "$log_f" | tr '\n' '; ')"
fi

t_done
