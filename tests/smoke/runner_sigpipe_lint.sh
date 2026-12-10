#!/bin/sh
# smoke lint: a driver sees SIGPIPE at its default, wherever the tier was started.
#
# WHY. A process that ignores SIGPIPE hands that on to all it starts, and no
# shell can take it back (POSIX: a signal ignored on entry to a non-interactive
# shell cannot be trapped or reset). A tier started from such a parent -- a
# systemd unit without IgnoreSIGPIPE=no was the case, 2026-11-29 -- runs every
# pipeline of every driver differently: a writer whose reader has left is not
# ended; its write fails and it says so, or goes on. docs/SIGPIPE_TUTORIAL.md
# tells the case and measures it. The class has one root, so the repair is in
# one place: the runner starts each driver through tests/tools/sigdfl, which
# sets the signal to its default and then becomes the driver's shell.
#
# UNIVERSE: the two places in tests/smoke/run.sh that start a driver (the run
# in the suite and the standalone retry after a failure). Both are exercised
# here for real: a copy of the runner is put into a scratch tree beside one
# planted driver, and that runner is started from a parent that ignores
# SIGPIPE. The planted driver records what it finds, two ways: what sigdfl -p
# reads, and what a pipeline does whose reader leaves first.
#
# CHECKED
#   1  the instrument, at the tool: under an ignoring parent sigdfl -p says
#      "ignored" (so this shell hands the ignore down and the reading can say
#      so), and a command started through sigdfl says "default"
#   2  the instrument, at a driver: the planted driver started directly from
#      the ignoring parent finds the signal ignored AND its writer reports a
#      failed write (so checks 3 and 4 can fail)
#   3  through the runner, from the same ignoring parent: the planted driver
#      finds the default, its writer reports nothing, and the runner counts it
#   4  the retry after a failure goes the same way: a planted driver that
#      fails is run twice, and both runs find the default
#   5  sigdfl becomes the command (same pid): the runner's deadline signals
#      the pid it started, and a program in between would absorb the signal
#   6  sigdfl's contract: the command's status is passed on; 127 and a line
#      that names the command when it is not found; 2 for a usage error
#   7  the way out for a measurement: with JC_SMOKE_KEEP_SIGPIPE=1 the runner
#      leaves the signal as it found it (the tutorial's measurement of the
#      tier under an ignoring parent stays repeatable)
#   8  a tier without the tool does not run: the runner refuses before the
#      first driver and says what to build. A runner that went on without it
#      would be the old runner again, and nothing would say so
# NOT CHECKED -- a driver started alone (sh tests/smoke/NAME.sh) and the
# drivers `make smoke-faults` starts one by one: they do not pass through the
# runner and see what their caller has. Only SIGPIPE is set back; SIGINT and
# SIGQUIT in a background job and SIGHUP under nohup stay as someone asked.
. "$(dirname "$0")/_smoke.sh"
t_plan 8
tmp=$(smoke_tmp)
TOOL="$SMOKE_TOOLS/sigdfl"

# ign CMD ARGS -- run CMD from a parent that ignores SIGPIPE. Nothing stands
# between the shell that sets the ignore and CMD: a wrapper there (nice, nohup,
# stdbuf of one implementation) can set the signal back and void the check.
ign() { sh -c 'trap "" PIPE; exec "$@"' sh "$@"; }

# The scratch tier: the runner as it is in the tree, the tools it asks for, one driver.
T="$tmp/tier"
mkdir -p "$T/tests/smoke" "$T/tests/tools"
cp "$SMOKE_DIR/run.sh" "$T/tests/smoke/run.sh"
for _t in mockmodel ptydrive jsonq sockq sigdfl; do
    [ -x "$SMOKE_TOOLS/$_t" ] && cp "$SMOKE_TOOLS/$_t" "$T/tests/tools/$_t"
done
cat > "$T/tests/smoke/planted.sh" <<'EOF'
#!/bin/sh
# planted by runner_sigpipe_lint: record how SIGPIPE stands in a driver.
st=$("$JC_RSP_TOOL" -p 2>&1)
we=$( { sh -c 'i=0; while [ "$i" -lt 2000000 ]; do
                   echo x || { echo WRITE-ERROR >&2; exit 9; }
                   i=$((i + 1))
               done' | sed 1q > /dev/null; } 2>&1 | grep -c WRITE-ERROR )
echo "$st writer-errors=$we" >> "$JC_RSP_OUT"
echo "1..1"
if [ "${JC_RSP_FAIL:-0}" = 1 ]; then
    echo "not ok 1 - planted failure"
    exit 1
fi
echo "ok 1 - planted"
EOF

# tier OUT FAIL KEEP -- start the scratch tier's runner from an ignoring parent.
tier() {
    (
        JC_RSP_TOOL="$TOOL"; JC_RSP_OUT="$1"; JC_RSP_FAIL="$2"
        JC_SMOKE_BIN="$BIN"; JC_SMOKE_KEEP_GOING=1
        export JC_RSP_TOOL JC_RSP_OUT JC_RSP_FAIL JC_SMOKE_BIN JC_SMOKE_KEEP_GOING
        if [ "$3" = 1 ]; then
            JC_SMOKE_KEEP_SIGPIPE=1; export JC_SMOKE_KEEP_SIGPIPE
        else
            unset JC_SMOKE_KEEP_SIGPIPE
        fi
        ign sh "$T/tests/smoke/run.sh" planted < /dev/null
    )
}
WANT="SIGPIPE=default writer-errors=0"

# --- 1 ---------------------------------------------------------------------------
a=$(ign "$TOOL" -p 2>&1)
b=$(ign "$TOOL" "$TOOL" -p 2>&1)
if [ "$a" = "SIGPIPE=ignored" ] && [ "$b" = "SIGPIPE=default" ]; then
    t_ok "the instrument, at the tool: under an ignoring parent sigdfl -p reads $a, and through sigdfl it reads $b"
else
    t_fail "the instrument does not fire: under an ignoring parent sigdfl -p printed [$a] (want SIGPIPE=ignored) and through sigdfl [$b] (want SIGPIPE=default) -- is tests/tools/sigdfl built (make smoke-tools)?"
fi

# --- 2 ---------------------------------------------------------------------------
( JC_RSP_TOOL="$TOOL"; JC_RSP_OUT="$tmp/o2"; export JC_RSP_TOOL JC_RSP_OUT
  ign sh "$T/tests/smoke/planted.sh" < /dev/null ) > "$tmp/r2" 2>&1
o2=$(cat "$tmp/o2" 2>/dev/null)
if [ "$o2" = "SIGPIPE=ignored writer-errors=1" ]; then
    t_ok "the instrument, at a driver: started directly from the ignoring parent the planted driver finds [$o2]"
else
    t_fail "the planted driver, started directly from an ignoring parent, recorded [$o2] (want SIGPIPE=ignored writer-errors=1) -- the condition does not reach a driver here, so checks 3 and 4 would be green over nothing: $(tr '\n' '|' < "$tmp/r2" | cut -c1-200)"
fi

# --- 3 ---------------------------------------------------------------------------
tier "$tmp/o3" 0 0 > "$tmp/r3" 2>&1; rc3=$?
o3=$(cat "$tmp/o3" 2>/dev/null)
if [ "$rc3" -eq 0 ] && [ "$o3" = "$WANT" ] && grep -q '^smoke: OK (1 drivers, 1 checks)$' "$tmp/r3"; then
    t_ok "through the runner, from an ignoring parent, the planted driver finds [$o3] and is counted (1 driver, 1 check)"
else
    t_fail "the runner was started from a parent that ignores SIGPIPE; its driver recorded [$o3] (want $WANT), runner rc=$rc3 -- every pipeline in a driver then depends on where the tier was started: $(grep '^smoke: ' "$tmp/r3" | tr '\n' '|' | cut -c1-200)"
fi

# --- 4 ---------------------------------------------------------------------------
tier "$tmp/o4" 1 0 > "$tmp/r4" 2>&1; rc4=$?
n4=$(grep -c . "$tmp/o4" 2>/dev/null)
bad4=$(grep -c -v -x "$WANT" "$tmp/o4" 2>/dev/null)
if [ "$rc4" -ne 0 ] && [ "$n4" = 2 ] && [ "$bad4" = 0 ] && grep -q 'retrying planted standalone' "$tmp/r4"; then
    t_ok "the retry after a failure goes the same way: the failing planted driver ran $n4 times and found the default both times"
else
    t_fail "a failing planted driver under an ignoring parent: $n4 run(s) recorded (want 2: in the suite and the standalone retry), $bad4 of them not [$WANT], runner rc=$rc4 (want non-zero): $(tr '\n' '|' < "$tmp/o4" 2>/dev/null | cut -c1-160)"
fi

# --- 5 ---------------------------------------------------------------------------
"$TOOL" sh -c 'echo $$ > "$1"' sh "$tmp/pid" < /dev/null &
p5=$!
wait "$p5"
s5=$(cat "$tmp/pid" 2>/dev/null)
if [ -n "$s5" ] && [ "$s5" = "$p5" ]; then
    t_ok "sigdfl becomes the command: the pid the caller started is the pid the command has"
else
    t_fail "sigdfl was started as pid $p5 and its command ran as pid [$s5] -- a program standing between the runner's deadline and the driver absorbs the signal that should end the driver (run.sh, M623)"
fi

# --- 6 ---------------------------------------------------------------------------
"$TOOL" sh -c 'exit 7' < /dev/null > /dev/null 2>&1; c6a=$?
"$TOOL" "$tmp/no-such-command" < /dev/null > "$tmp/e6" 2>&1; c6b=$?
"$TOOL" < /dev/null > /dev/null 2>&1; c6c=$?
"$TOOL" -p extra < /dev/null > /dev/null 2>&1; c6d=$?
if [ "$c6a" -eq 7 ] && [ "$c6b" -eq 127 ] && grep -q 'no-such-command' "$tmp/e6" \
   && [ "$c6c" -eq 2 ] && [ "$c6d" -eq 2 ]; then
    t_ok "sigdfl's contract: a command's status is passed on (7), a missing command is 127 and named, a usage error is 2"
else
    t_fail "sigdfl's contract: status of 'exit 7' = $c6a (want 7); a missing command = $c6b (want 127) with [$(cut -c1-120 "$tmp/e6" | tr '\n' '|')]; no argument = $c6c, -p with an argument = $c6d (want 2 and 2)"
fi

# --- 7 ---------------------------------------------------------------------------
tier "$tmp/o7" 0 1 > "$tmp/r7" 2>&1; rc7=$?
o7=$(cat "$tmp/o7" 2>/dev/null)
if [ "$rc7" -eq 0 ] && [ "$o7" = "SIGPIPE=ignored writer-errors=1" ]; then
    t_ok "the way out for a measurement: with JC_SMOKE_KEEP_SIGPIPE=1 the runner leaves the signal as it found it [$o7]"
else
    t_fail "with JC_SMOKE_KEEP_SIGPIPE=1, from an ignoring parent, the planted driver recorded [$o7] (want SIGPIPE=ignored writer-errors=1), runner rc=$rc7 -- the tier under an ignored SIGPIPE can no longer be measured (docs/SIGPIPE_TUTORIAL.md section 7)"
fi

# --- 8 ---------------------------------------------------------------------------
mv "$T/tests/tools/sigdfl" "$T/tests/tools/sigdfl.away" 2>/dev/null
tier "$tmp/o8" 0 0 > "$tmp/r8" 2>&1; rc8=$?
mv "$T/tests/tools/sigdfl.away" "$T/tests/tools/sigdfl" 2>/dev/null
if [ "$rc8" -ne 0 ] && [ ! -s "$tmp/o8" ] && grep -q 'missing tests/tools/sigdfl' "$tmp/r8"; then
    t_ok "a tier without the tool does not run: the runner refuses before the first driver and names tests/tools/sigdfl"
else
    t_fail "the scratch tier's sigdfl was taken away; the runner ended with rc=$rc8 (want non-zero), its driver recorded [$(cat "$tmp/o8" 2>/dev/null)] (want nothing), and its output $(grep -c 'missing tests/tools/sigdfl' "$tmp/r8") time(s) names the missing tool (want 1) -- a runner that goes on without the tool is the old runner, silently"
fi
t_done
