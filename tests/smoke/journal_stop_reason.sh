#!/bin/sh
# smoke: the journal names the stop a run really had (M732).
#
# THE DEFECT, found by reading one run of the M731 drive. bonsai 16 was stopped by
# the drive's wall-clock limit (SIGINT). Its output stream said
# `"aborted":true, "stop_reason":"interrupted"`; its journal's `end` event said
# `"stop_reason":"done"`. The end event passed JC_OK to jc_agent_stop_reason, on a
# comment's assumption that "reaching this line means the loop returned normally --
# a transport error never gets here". An interrupt reaches it, and so -- check 3
# asks -- does a transport error. The journal is the record the measurement
# scripts read (tests/measure/*.py), so interrupted runs were joining the `done`
# population with nothing to say so.
#
# THE CHECKS. One run that answers (the denominator: `done` was always right), one
# interrupted mid-call, one whose only model call fails with HTTP 500, and the
# interrupted run's two records compared -- a run must not be `interrupted` in its
# stream and `done` in its journal.
. "$(dirname "$0")/_smoke.sh"

t_plan 7
smoke_home
tmp=$(smoke_tmp)
ws=$(smoke_tmp)
JQ="$SMOKE_TOOLS/jsonq"

end_stop() {   # JOURNAL -> the end event's stop_reason
    grep '"event":"end"' "$1" 2>/dev/null | tail -1 | "$JQ" .stop_reason 2>/dev/null
}
end_outcome() {   # JOURNAL -> the end event's outcome
    grep '"event":"end"' "$1" 2>/dev/null | tail -1 | "$JQ" .outcome 2>/dev/null
}

# --- 1: a run that answers journals `done` (the case that was always right) ---
cat > "$tmp/answer.mm" <<'EOF'
wire openai
rule
  text FINE
EOF
mm_start "$tmp/answer.mm" "$tmp/cap1"
write_config "$tmp/config1.json" "$MM_PORT"
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config1.json" -q --no-session \
    --auto --journal "$tmp/done.jsonl" -p "answer" < /dev/null) > /dev/null 2>&1
mm_stop
if [ "$(end_stop "$tmp/done.jsonl")" = "done" ]; then
    t_ok "an answering run journals stop_reason done"
else
    t_fail "the denominator is broken: $(grep '"event":"end"' "$tmp/done.jsonl" 2>/dev/null | head_bytes 200)"
fi

# --- 2: SIGINT mid-call journals `interrupted` ---------------------------------
# The mock stalls mid-stream and the stall window is 60 s, so the signal lands in
# an in-flight call (the tests/smoke/signals.sh arrangement).
cat > "$tmp/stall.mm" <<'EOF'
wire openai
rule
  stall mid
EOF
mm_start "$tmp/stall.mm" "$tmp/cap2"
write_config "$tmp/config2.json" "$MM_PORT"
(cd "$ws" && exec "$BIN" --config "$tmp/config2.json" -q --no-session --auto \
    --journal "$tmp/int.jsonl" --output jsonl --timeout-stall 60 -p "hang" \
    < /dev/null > "$tmp/int.stream" 2>/dev/null) &
pid=$!
sleep 3
kill -INT "$pid" 2>/dev/null
wait "$pid"; rc=$?
mm_stop
if [ "$rc" -eq 130 ] && [ "$(end_stop "$tmp/int.jsonl")" = "interrupted" ]; then
    t_ok "an interrupted run exits 130 and journals stop_reason interrupted"
else
    t_fail "rc=$rc, journal end: $(grep '"event":"end"' "$tmp/int.jsonl" 2>/dev/null | head_bytes 200)"
fi

# --- 3: a failed model call journals `error` -----------------------------------
cat > "$tmp/fail.mm" <<'EOF'
wire openai
rule
  status 500
  body {"error":{"message":"the model server fell over"}}
EOF
mm_start "$tmp/fail.mm" "$tmp/cap3"
write_config "$tmp/config3.json" "$MM_PORT"
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config3.json" -q --no-session \
    --auto --journal "$tmp/err.jsonl" -p "fail" < /dev/null) > /dev/null 2>&1
mm_stop
if [ "$(end_stop "$tmp/err.jsonl")" = "error" ]; then
    t_ok "a run whose model call failed journals stop_reason error"
else
    t_fail "a failed model call journals: $(grep '"event":"end"' "$tmp/err.jsonl" 2>/dev/null | head_bytes 200)"
fi

# --- 4: the two records of one run agree -----------------------------------------
st_stream=$(grep '"type":"done"' "$tmp/int.stream" 2>/dev/null | tail -1 | "$JQ" .stop_reason 2>/dev/null)
if [ -n "$st_stream" ] && [ "$st_stream" = "$(end_stop "$tmp/int.jsonl")" ]; then
    t_ok "the interrupted run's stream and journal name the same stop ($st_stream)"
else
    t_fail "stream says '${st_stream:-nothing}', journal says '$(end_stop "$tmp/int.jsonl")'"
fi

# --- 5: an interrupted run's OUTCOME says so (the review of 2026-11-24, F30) ------
# The end event of an interrupted run said "outcome":"running" beside
# "stop_reason":"interrupted", because the envelope has no terminal value for
# an interrupt and its default name is "running". `jichi runs` prints the
# outcome, so it listed a run that had ended as running, for ever, while
# `jichi ps` said that no run was alive. The operator's decision of 2026-11-27:
# the word in the journal is "interrupted". The answering run of cell 1 is the
# control: its outcome must stay "ok".
# And the table a person reads: `jichi runs` over this directory's three
# journals must have exactly one row that says interrupted. The run of cell 3
# (a failed model call) is cell 6's; this cell reports the count of rows that
# say running and does not judge it.
o_int=$(end_outcome "$tmp/int.jsonl")
o_done=$(end_outcome "$tmp/done.jsonl")
"$BIN" runs "$tmp" --all < /dev/null > "$tmp/runs.txt" 2>&1
tab_int=$(grep -c ' interrupted ' "$tmp/runs.txt")
tab_run=$(grep -c ' running ' "$tmp/runs.txt")
if [ "$o_int" = "interrupted" ] && [ "$o_done" = "ok" ] && [ "$tab_int" -eq 1 ]; then
    t_ok "an interrupted run's end event says outcome interrupted (an answering run's says ok), and jichi runs lists it so: 1 row interrupted ($tab_run row(s) still say running: the failed model call of cell 3)"
else
    t_fail "the interrupted run's end event says outcome '${o_int:-nothing}' (want interrupted); the answering run's says '${o_done:-nothing}' (want ok). The runs table has $tab_int row(s) interrupted (want 1) and $tab_run running: $(tr '\n' '|' < "$tmp/runs.txt" | head_bytes 300)"
fi

# --- 6: a failed model call's OUTCOME says error (F30, the second case) ----------
# M732 named two runs that end without a terminal outcome: the interrupted one
# (cell 5) and the one whose model call failed. The operator's decision of
# 2026-11-27 for the second: the stop reason's word, "error". And with both
# decided, no row of the runs table over this directory may say running: every
# run here has ended.
o_err=$(end_outcome "$tmp/err.jsonl")
if [ "$o_err" = "error" ] && [ "$tab_run" -eq 0 ]; then
    t_ok "a run whose model call failed says outcome error in its end event, and no ended run is listed as running"
else
    t_fail "the failed model call's end event says outcome '${o_err:-nothing}' (want error). The runs table has $tab_run row(s) running (want 0): $(tr '\n' '|' < "$tmp/runs.txt" | head_bytes 300)"
fi

# --- 7: a model call that TIMES OUT is a failed model call too --------------------
# Its stop reason is "timeout", not "error", and before this cell its end event
# said "running" as well (measured on the commit before). The mock answers after
# 8 s; the request timeout is 2 s. The timeout is the thing under test here, not
# a cap on a measurement.
cat > "$tmp/slow.mm" <<'MM'
wire openai
rule
  delay 8000
  text LATE
MM
mm_start "$tmp/slow.mm" "$tmp/cap7"
cat > "$tmp/config7.json" <<CFG
{"models":[{"name":"m","provider":"openai","model":"mock",
"apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x","roles":["chat"]}],
"repoMap":false,"references":false,"lowResource":false,"snapshots":false,
"maxRetries":0,"timeouts":{"connect":2,"request":2,"stall":2}}
CFG
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config7.json" -q --no-session \
    --auto --journal "$tmp/tmo.jsonl" -p "slow" < /dev/null) > /dev/null 2>&1
mm_stop
if [ "$(end_stop "$tmp/tmo.jsonl")" = "timeout" ] && [ "$(end_outcome "$tmp/tmo.jsonl")" = "timeout" ]; then
    t_ok "a run whose model call timed out journals stop_reason timeout and outcome timeout"
else
    t_fail "a timed-out model call journals: $(grep '"event":"end"' "$tmp/tmo.jsonl" 2>/dev/null | head_bytes 200)"
fi

t_done
