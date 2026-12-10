#!/bin/sh
# smoke: the run end names the background jobs it ends (M1259, SV:0248 C5).
# A four-step mockmodel turn per leg, the bg.sh shape:
#   Leg A -- start a detached command (sentinel + sleep 100), read it, and
#            END THE TURN WITHOUT kill_background: the run-end free path must
#            print one '[bg] ended id=1 ...' line naming the job and its
#            command, with a non-negative elapsed (B6/B7/B8).
#   Leg B -- the run that DID kill_background prints a line too: the killed
#            job is ended by the run end as well, and both end paths must
#            name their jobs (state KILLED or the reaped EXITED).
#   Leg C (M1263 part (b), card [207]) -- the OTHER side of the gate: a job
#            that is ADOPTED-RUNNING in the registry at run end must print NO
#            '[bg] ended' line and must NOT be killed. The held-foreground
#            shape (harness_cmd_shellexit cell 1: the model's command
#            backgrounds a sleep and the shell exits; the sibling configures
#            runTimeout 20, Leg C its own runTimeout 10) makes the watched
#            path return when the shell exits and B1-adopt hand the
#            still-running job to the bg registry. Three checks: CHECK 7 greps
#            the run's stderr and finds NO '[bg] ended' line at all (this
#            fresh $HOME has only the one adopted job, so absence of ANY such
#            line IS absence of the adopted job's line; the print gate at
#            jc_bg.c fires only on EXITED/KILLED, and the kill-loop guard
#            'JC_BG_RUNNING && !p->adopted' is why the job survives), CHECK
#            7b counts the bg-*.out spool files of this fresh $HOME (the
#            sibling cell-1 idiom) and wants >= 1 -- the proof of ADOPTION
#            itself: on a B1-min fallback the output is discarded and the job
#            keeps running un-adopted, which neither the silence nor the
#            liveness check could tell, and CHECK 8 pgrep-scans for
#            'sleep 12.<RUNPID>' to show the job is still alive after the run
#            (t_skip_one on a rig without pgrep), then pkills it so the 12 s
#            job does not leak past the driver. The pair pins the gate from
#            both sides: Leg A's NON-adopted ended job DOES print a
#            '[bg] ended id=1' line, Leg C's adopted job does not.
# The sentinel from bg.sh is kept: the job really ran. The lines carry into
# the run's stderr, which the harness's run records take into the next
# session's handoff.
# M1259-d (the keep-going's path-depth finding): the [bg] ended line
# truncates cmd to 80 chars (jc_bg.c cmd80 -- an intentional operator-surface
# bound, not a defect; the DISPLAYED truncation is correct). The original job
# command "echo started > '<sentinel>'; sleep 100" embedded an ABSOLUTE
# sentinel path: with a deep tmpdir root the path fills the first 80 chars
# and the rest of the command is CUT OFF the line (a shallow tmpdir fits,
# which is why the first review missed it); the M1259-d fix grepped the
# sentinel path instead, which only survives when the root is <= 39 chars --
# a macOS /private/var/folders/.../T root (54-63 chars) still breaks it.
# M1259-d-b (the review's WEAK row): the command now uses the RELATIVE form
# "echo started > bg_ran; sleep 100" (32 chars): the run executes it with
# cwd = the leg's workspace, so the whole command -- including 'sleep 100' --
# fits the 80-char display bound under ANY tmpdir root; root length is out
# of the equation entirely. Cells 3 and 6 grep the FULL COMMAND STRING
# 'echo started > bg_ran; sleep 100': it is a fixed, unique substring of the
# displayed cmd and independent of the tmpdir, while sentA/sentB stay
# ABSOLUTE driver-side variables for the sentinel-existence checks on disk
# (same file -- the command writes it relative from the cwd).
. "$(dirname "$0")/_smoke.sh"

t_plan 9
smoke_home
tmp=$(smoke_tmp)

# --- Leg A: the turn ends without killing the job ----------------------------
wsA=$(smoke_tmp)
sentA="$wsA/bg_ran"
cat > "$tmp/replies_a.mm" <<EOF
wire openai
rule
  count 1
  tool run_terminal_command {"command":"echo started > bg_ran; sleep 100","run_in_background":true}
rule
  count 2
  delay 800
  tool read_background_output {"id":1}
rule
  text A_DONE
EOF
mm_start "$tmp/replies_a.mm" "$tmp"
write_config "$tmp/configA.json" "$MM_PORT"
errA="$tmp/errA.log"
outA=$(cd "$wsA" && with_deadline 60 "$BIN" --config "$tmp/configA.json" \
      -q --no-session --auto -p "run it in the background" < /dev/null \
      2> "$errA")
rcA=$?
mm_stop
case "$outA" in
    *A_DONE*) t_ok "Leg A: the turn ended without killing the job" ;;
    *) t_fail "Leg A: turn incomplete (rc=$rcA): $(printf '%s' "$outA" | head_bytes 120)" ;;
esac
i=0
while [ ! -f "$sentA" ] && [ $i -lt 5 ]; do
    i=$((i + 1)); sleep 1
done
if [ -f "$sentA" ]; then
    t_ok "Leg A: the background command really ran (sentinel written)"
else
    t_fail "Leg A: no sentinel -- the detached command never ran"
fi
endA=$(grep -F '[bg] ended id=1 ' "$errA" | head -1)
if [ -n "$endA" ] && printf '%s\n' "$endA" | grep -qF 'echo started > bg_ran; sleep 100'; then
    t_ok "Leg A: the run end names the job it ends ($endA)"
else
    t_fail "Leg A: no '[bg] ended id=1' line naming the command on the run's stderr (rc=$rcA): $(head_bytes 200 "$errA" | tr '\n' ' ')"
fi
if printf '%s\n' "$endA" | grep -qE 'elapsed=[0-9]+ '; then
    t_ok "Leg A: the line carries a non-negative elapsed ($(printf '%s\n' "$endA" | grep -oE 'elapsed=[0-9]+'))"
else
    t_fail "Leg A: the ended line has no non-negative elapsed: ${endA:-<no line>}"
fi

# --- Leg B: the run that DID kill_background names its job too ---------------
wsB=$(smoke_tmp)
sentB="$wsB/bg_ran"
cat > "$tmp/replies_b.mm" <<EOF
wire openai
rule
  count 1
  tool run_terminal_command {"command":"echo started > bg_ran; sleep 100","run_in_background":true}
rule
  count 2
  delay 800
  tool read_background_output {"id":1}
rule
  count 3
  tool kill_background {"id":1}
rule
  text B_DONE
EOF
mm_start "$tmp/replies_b.mm" "$tmp"
write_config "$tmp/configB.json" "$MM_PORT"
errB="$tmp/errB.log"
outB=$(cd "$wsB" && with_deadline 60 "$BIN" --config "$tmp/configB.json" \
      -q --no-session --auto -p "run it and stop it" < /dev/null \
      2> "$errB")
rcB=$?
mm_stop
case "$outB" in
    *B_DONE*) t_ok "Leg B: the kill/answer sequence completed" ;;
    *) t_fail "Leg B: turn incomplete (rc=$rcB): $(printf '%s' "$outB" | head_bytes 120)" ;;
esac
endB=$(grep -F '[bg] ended id=1 ' "$errB" | head -1)
if [ -n "$endB" ] && printf '%s\n' "$endB" | grep -qF 'echo started > bg_ran; sleep 100'; then
    t_ok "Leg B: the killed job is named at the run end too ($endB)"
else
    t_fail "Leg B: no '[bg] ended id=1' line for the killed job (rc=$rcB): $(head_bytes 200 "$errB" | tr '\n' ' ')"
fi

# --- Leg C: the adopted-RUNNING job is silent and survives (M1263-b) ---------
# A fresh smoke_home right before the leg: $HOME/.jichi.d/bgspool starts EMPTY,
# so this run's only bg entry is the adopted job and the adopted-entry count is
# measured against nothing (Leg A/B's $HOME is not reused). RUNPID=$$ is the
# per-run-unique marker (the sibling harness_cmd_shellexit.sh cell 1's idiom):
# the sleep's duration carries it, so a /proc or pgrep scan for
# 'sleep 12.<RUNPID>' matches only this run's job. The held-foreground command
# (NOT run_in_background:true) is the cell-1 shape: the subshell backgrounds
# the 12 s sleep -- which outlives the run -- and the shell exits, so the
# watched path (runTimeout 10, no cap: with_deadline 30 is the DRIVER's own
# fence only) returns when the shell exits and B1-adopt hands the still-running
# job to the bg registry as ADOPTED-RUNNING. The gate under test (jc_bg.c
# jc_bg_mgr_free): the kill loop guards on 'JC_BG_RUNNING && !p->adopted' and
# the print loop fires only on 'JC_BG_EXITED || JC_BG_KILLED', so this entry
# must print nothing and be killed by nothing. The positive control is Leg A:
# its NON-adopted ended job DOES print a '[bg] ended id=1' line, so the pair
# pins the gate from both sides.
smoke_home
wsC=$(smoke_tmp)
RUNPID=$$
cat > "$tmp/replies_c.mm" <<EOF
wire openai
rule
  count 1
  tool run_terminal_command {"command":"( sleep 12.${RUNPID} > adoptout.${RUNPID} 2>&1; echo adoptmark_${RUNPID} >> adoptout.${RUNPID} ) & echo started"}
rule
  match "\"role\":\"tool\""
  text C_DONE
EOF
mm_start "$tmp/replies_c.mm" "$tmp/capC"
write_config "$tmp/configC.json" "$MM_PORT" "\"runTimeout\":10"
errC="$tmp/errC.log"
outCfile="$tmp/outC.log"
# The run's stdout goes to a FILE, never a pipe: the holder of the run's
# stdout pipe is the run's DRAINER child (jc_bg_adopt, a fork-without-exec
# that closes only fds >= 3 and keeps fd 1 until the command pipe's write
# end fully closes -- when the 12 s sleep dies), and a $( ... ) substitution
# would hold open the pipe's read end until then -- the run would 'take'
# 13 s and CHECK 8 would scan after the job ended. The sibling driver
# (harness_cmd_shellexit cell 1) redirects its run's stdout to /dev/null for
# exactly this reason; a file is the same shape with C_DONE kept.
(cd "$wsC" && with_deadline 30 "$BIN" --config "$tmp/configC.json" \
      --auto --no-session -q -p "run it" < /dev/null \
      > "$outCfile" 2> "$errC")
rcC=$?
mm_stop
# CHECK 7 (the silence): the run's stderr carries NO '[bg] ended' line at all.
# This fresh $HOME has only the one adopted job, so absence of ANY '[bg] ended'
# line IS absence of the adopted job's line; naming it via 'adoptout' or
# 'sleep 12' would be the stronger form, but there is nothing else to hide
# behind. (The run reaching C_DONE and exiting 0 rides in the message, not as
# a third check: a broken run shows up here as a missing C_DONE and below as
# a missing job.)
if [ "$rcC" -eq 0 ] && grep -qF 'C_DONE' "$outCfile" \
   && ! grep -qF '[bg] ended' "$errC"; then
    t_ok "Leg C: the adopted-RUNNING job printed NO '[bg] ended' line at run end (grep -qF '[bg] ended' on the run's stderr: rc=1; the print gate skipped the adopted entry)"
else
    t_fail "Leg C: the run's stderr carries a '[bg] ended' line for the adopted job, or the run did not complete (rc=$rcC, C_DONE present=$(grep -cF 'C_DONE' "$outCfile" 2>/dev/null)): $(grep -F '[bg] ended' "$errC" 2>/dev/null | head -1; head_bytes 200 "$errC" | tr '\n' ' ')"
fi
# CHECK 7b (adoption itself): this fresh $HOME's bgspool started empty (the
# smoke_home above), so any bg-*.out spool file in it is THIS run's adoption.
# Counting them (the sibling cell-1 idiom) is what proves the job was
# ADOPTED rather than the B1-min fallback: on the fallback the output is
# discarded and the job keeps running un-adopted, so CHECK 7 (the silence)
# and CHECK 8 (the liveness) would both pass -- only this count can tell.
# Measured right after the run, before the liveness scan.
spC=$(ls "$HOME/.jichi.d/bgspool"/bg-*.out 2>/dev/null | wc -l); spC=${spC:-0}
if [ "$spC" -ge 1 ]; then
    t_ok "Leg C: B1-adopt spooled the adopted job (bg-*.out under $HOME/.jichi.d/bgspool = $spC, want >= 1: adoption itself, not the B1-min fallback that discards the output)"
else
    t_fail "Leg C: no bg-*.out spool under $HOME/.jichi.d/bgspool (count=$spC, want >= 1) -- the job was never adopted (B1-min fallback: output discarded, job running un-adopted); the silence check passes either way, so this count is the only proof of adoption"
fi
# CHECK 8 (not killed): the adopted job is STILL ALIVE after the run. The
# 12 s sleep (and the subshell wrapping it -- both carry 'sleep 12.<RUNPID>'
# in their cmdline) survive the run's exit. Sleep ~1 s first (the sibling
# waits for hygiene), scan, then CLEAN UP so the 12 s job does not leak past
# the driver. The scan is pgrep -f with stderr swallowed: on a tool-less rig
# it would return EMPTY and this check would false-red 'killed (or never
# adopted)', so it is guarded by `command -v pgrep` (the sibling's
# /proc-precondition + t_skip idiom, applied here to the single check: a
# t_skip_one with a named message) -- CHECK 7 (the silence) needs no pgrep
# and has already run.
if command -v pgrep >/dev/null 2>&1; then
    sleep 1
    pidsC=$(pgrep -f "sleep 12.${RUNPID}" 2>/dev/null)
    pidsC=${pidsC:-}
    if [ -n "$pidsC" ]; then
        t_ok "Leg C: the adopted job is NOT killed at run end (live pids carrying 'sleep 12.${RUNPID}': $pidsC)"
    else
        t_fail "Leg C: no pid carrying 'sleep 12.${RUNPID}' after the run -- the adopted RUNNING job was killed (or never adopted)"
    fi
    # CLEAN UP, kept robust on a tool-less rig: guarded by `command -v pkill`
    # AND the || true, so a rig without procps neither errors nor hangs --
    # the 12 s job simply dies on its own.
    if command -v pkill >/dev/null 2>&1; then
        pkill -f "sleep 12.${RUNPID}" 2>/dev/null || true
    fi
else
    t_skip_one "Leg C: no pgrep on this rig -- the liveness check (the pgrep -f scan for 'sleep 12.${RUNPID}') is skipped; the job is not reaped by the driver and dies on its own within 12 s; CHECK 7 (the silence) and CHECK 7b (the spool count) still ran"
fi

t_done
