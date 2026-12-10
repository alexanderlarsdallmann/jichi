#!/bin/sh
# smoke: an `inject` that a run never applied is reported when the run ends.
#
# THE DEFECT (the threadwork review's F38; the operator's decision of
# 2026-11-28). `inject` answered "applied at next model call". A run whose
# current model call is its last makes no next call: the note stayed in the
# queue, the run ended with rc 0, and the note was in no request, not on
# stdout, not on stderr and not in the telemetry log. `status` shows the queue
# while the run lives (M1045); after the end there is no socket to ask.
#
# UNIVERSE: one headless run per cell, the mock model, the control socket.
#   A  a note sent while the run's ONLY model call is in flight. The channel
#      is not served during a model call, so the note is answered when the
#      run is over -> REFUSED ("the run has ended"), where it used to be
#      answered "applied at next model call" and dropped
#   B  a note sent before a tool boundary, and a request follows -> applied
#   C  a note folded at a boundary after which the run stops at its tool-call
#      limit -> not applied (folded is not applied)
#
# WHAT IS AND IS NOT CHECKED:
#   checked      -- A: the refusal and its words, that the refused note is on
#                   record all the same (a sender whose client gave up after
#                   its wait never sees the refusal), and the exit code. B: the
#                   words of the reply to an accepted note, and that an applied
#                   note is reported nowhere. C: the line on stderr, the
#                   telemetry event with its counts, the reader's sentence and
#                   the control journal's line.
#   checked      -- each cell's INSTRUMENT: the note was accepted, and how many
#                   of the run's requests carry it.
#   NOT checked  -- a note still in the QUEUE when the run ends (accepted
#                   between two tool calls of a round that never reaches its
#                   boundary). The count has a unit test (tests/test_control.c);
#                   no cell reaches that ending.
#   NOT checked  -- an interactive session. There the queue outlives the turn
#                   and the next turn's first request carries the note.
#
# ORDER, NOT SLEEP: the mock captures a request when it arrives and then holds
# its reply; the driver waits for the capture and sends the note while the
# reply is held. A missed window fails the instrument cell in its own words.
. "$(dirname "$0")/_smoke.sh"

t_plan 12
smoke_home
tmp=$(smoke_tmp)
SOCKQ="$SMOKE_TOOLS/sockq"
WORDS='queued; it is applied at the next model call, if the run makes one'
GONE='the run has ended; the note was not queued'
LINE='operator note was not applied: the run ended before its next model call'

# start_run <mm-file> <sock> [extra CLI words] -> WS CAP OUT ERR TEL RPID
start_run() {
    WS=$(smoke_tmp); printf 'seed\n' > "$WS/seed.txt"
    CAP=$(smoke_tmp)
    cp "$1" "$CAP/r.mm"
    mm_start_unbounded "$CAP/r.mm" "$CAP/cap"
    cat > "$CAP/cfg.json" <<EOF
{"toolProfile":"full","lowResource":false,"models":[{"name":"m","provider":"openai",
 "model":"mock","apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x","roles":["chat"]}],
 "snapshots":false,"repoMap":false,"references":false,"maxRetries":0}
EOF
    OUT="$CAP/out"; ERR="$CAP/err"; TEL="$CAP/tel.jsonl"
    rm -f "$2"
    # shellcheck disable=SC2086
    ( cd "$WS" && with_deadline 90 "$BIN" --config "$CAP/cfg.json" --control "$2" \
        --auto --no-session --budget-tokens 100k --log "$TEL" --log-level full ${3:-} \
        -p "RUNX do the task" < /dev/null > "$OUT" 2> "$ERR" ) &
    RPID=$!
}
# wait_req <n>: the mock has captured the run's n-th request
wait_req() {
    _i=0
    while [ ! -f "$CAP/cap/req.$1" ] && [ "$_i" -lt 600 ]; do
        sleep 0.1 2>/dev/null || sleep 1; _i=$((_i + 1))
    done
    [ -f "$CAP/cap/req.$1" ]
}
wait_sock() {
    _i=0
    while [ ! -S "$1" ] && [ "$_i" -lt 120 ]; do sleep 0.5; _i=$((_i + 1)); done
    [ -S "$1" ]
}
inject() { printf '%s\n' "{\"v\":1,\"type\":\"inject\",\"text\":\"$2\"}" | "$SOCKQ" --deadline 30 "$1" > "$tmp/reply" 2>&1; }
nreq() { ls "$CAP/cap" 2>/dev/null | grep -c '^req\.'; }
with_mark() { grep -l "$1" "$CAP"/cap/req.* 2>/dev/null | wc -l | tr -d ' '; }
events() { grep -c '"event": *"inject_unapplied"' "$TEL" 2>/dev/null; }
journal() { cat "$HOME"/.jichi.d/runs/*.jsonl 2>/dev/null | grep -c '"cmd": *"inject-unapplied"'; }

# --- A: the note arrives during the run's only model call ------------------------
cat > "$tmp/a.mm" <<'EOF'
wire openai
rule
  delay 5000
  text RUN-FINAL-ANSWER
EOF
# The same run without a note, for the exit code.
start_run "$tmp/a.mm" "$tmp/a0.sock"
wait "$RPID"; RC_PLAIN=$?
mm_stop
J0=$(journal)

start_run "$tmp/a.mm" "$tmp/a.sock"
if ! wait_sock "$tmp/a.sock" || ! wait_req 1; then
    wait "$RPID"; mm_stop
    for n in 1 2 3 4; do t_fail "A: the run never sent its request ($n)"; done
else
    inject "$tmp/a.sock" "NOTE-A-MARK"
    cp "$tmp/reply" "$tmp/a.reply"
    wait "$RPID"; RC_A=$?
    mm_stop
    if [ "$(nreq)" = 1 ] && [ "$(with_mark NOTE-A-MARK)" = 0 ] && [ -s "$tmp/a.reply" ]; then
        t_ok "A instrument: the note was sent during the run's only request, it was answered, and no request carries it"
    else
        t_fail "A instrument: reply=[$(head_bytes 120 < "$tmp/a.reply")] requests=$(nreq) (want 1) with the note=$(with_mark NOTE-A-MARK) (want 0) -- the window was missed and the cells below measure nothing"
    fi
    if grep -q '"ok": *false' "$tmp/a.reply" && grep -q "$GONE" "$tmp/a.reply"; then
        t_ok "A: a note that can no longer be applied is REFUSED, and the reply says the run has ended"
    else
        t_fail "A: the run made no further model call, and the note was answered: $(head_bytes 160 < "$tmp/a.reply") (want a refusal: $GONE)"
    fi
    EV=$(grep '"event": *"inject_unapplied"' "$TEL" 2>/dev/null | head -1)
    if grep -q "1 $LINE (1 arrived during or after its last model call and was refused)" "$ERR" \
       && [ "$(events)" = 1 ] && printf '%s\n' "$EV" | grep -q '"count": *1[,}]' \
       && printf '%s\n' "$EV" | grep -q '"refused": *1[,}]' && [ "$(journal)" -eq $((J0 + 1)) ]; then
        t_ok "A: the refused note is on record for a sender that gave up waiting (the line on stderr, one event with count 1 and refused 1, one journal line)"
    else
        t_fail "A: the note was refused, and the record is: stderr=[$(grep 'operator note' "$ERR" | head -1)] events=$(events) [$(printf '%s' "$EV" | head_bytes 160)] journal lines=$(( $(journal) - J0 )) (want the line with its refused part, 1 event with count 1 and refused 1, 1 journal line)"
    fi
    if [ "$RC_A" = "$RC_PLAIN" ]; then
        t_ok "A: the exit code is the one the same run has without a note ($RC_A)"
    else
        t_fail "A: exit code $RC_A with the note, $RC_PLAIN without -- the refusal must not change it"
    fi
fi

# --- B: CONTROL -- a note that a later request carries is not reported -----------
cat > "$tmp/b.mm" <<'EOF'
wire openai
rule
  match "\"role\":\"tool\""
  text RUN-FINAL-ANSWER
rule
  delay 2500
  tool read_file {"path":"seed.txt"}
EOF
JB0=$(journal)
start_run "$tmp/b.mm" "$tmp/b.sock"
if ! wait_sock "$tmp/b.sock" || ! wait_req 1; then
    wait "$RPID"; mm_stop
    for n in 1 2 3; do t_fail "B: the run never sent its request ($n)"; done
else
    inject "$tmp/b.sock" "NOTE-B-MARK"
    cp "$tmp/reply" "$tmp/b.reply"
    wait "$RPID"
    mm_stop
    if grep -q '"ok": *true' "$tmp/b.reply" && [ "$(with_mark NOTE-B-MARK)" -ge 1 ]; then
        t_ok "B instrument: the note was accepted and a later request carries it"
    else
        t_fail "B instrument: reply=$(head_bytes 120 < "$tmp/b.reply") requests with the note=$(with_mark NOTE-B-MARK) of $(nreq) (want >= 1)"
    fi
    if grep -q "$WORDS" "$tmp/b.reply"; then
        t_ok "B: the reply to an accepted note says what the server knows (queued; applied if the run makes another model call)"
    else
        t_fail "B: the reply's words: $(head_bytes 160 < "$tmp/b.reply") (want: $WORDS)"
    fi
    if ! grep -q 'operator note' "$ERR" && [ "$(events)" = 0 ] && [ "$(journal)" = "$JB0" ]; then
        t_ok "B: an applied note is reported nowhere (no line, no event, no journal line)"
    else
        t_fail "B: the note WAS applied, and: stderr=[$(grep 'operator note' "$ERR" | head -1)] events=$(events) journal lines=$(( $(journal) - JB0 ))"
    fi
fi

# --- C: folded is not applied ----------------------------------------------------
# The run may make ONE tool call. The note arrives while its first request is
# in flight; the boundary after the tool call folds it into the history; the
# limit stops the run there and no request is built from that history.
cat > "$tmp/c.mm" <<'EOF'
wire openai
rule
  delay 2500
  tool read_file {"path":"seed.txt"}
EOF
JC0=$(journal)
start_run "$tmp/c.mm" "$tmp/c.sock" "--max-tool-calls 1"
if ! wait_sock "$tmp/c.sock" || ! wait_req 1; then
    wait "$RPID"; mm_stop
    for n in 1 2 3 4 5; do t_fail "C: the run never sent its request ($n)"; done
else
    inject "$tmp/c.sock" "NOTE-C-MARK"
    cp "$tmp/reply" "$tmp/c.reply"
    wait "$RPID"
    mm_stop
    if grep -q '"ok": *true' "$tmp/c.reply" && [ "$(with_mark NOTE-C-MARK)" = 0 ]; then
        t_ok "C instrument: the note was accepted and no request of the run carries it ($(nreq) request(s))"
    else
        t_fail "C instrument: reply=$(head_bytes 120 < "$tmp/c.reply") requests with the note=$(with_mark NOTE-C-MARK) of $(nreq) (want 0) -- the run was not stopped at its limit and the cells below measure nothing"
    fi
    if grep -q "1 $LINE" "$ERR"; then
        t_ok "C: a note folded after the run's last request is reported as not applied"
    else
        t_fail "C: stderr says of the note: [$(grep -i 'operator note' "$ERR" | head -1)] (want: 1 $LINE)"
    fi
    EV=$(grep '"event": *"inject_unapplied"' "$TEL" 2>/dev/null | head -1)
    if [ "$(events)" = 1 ] && printf '%s\n' "$EV" | grep -q '"count": *1[,}]' \
       && printf '%s\n' "$EV" | grep -q '"queued": *0[,}]' \
       && printf '%s\n' "$EV" | grep -q '"refused": *0[,}]'; then
        t_ok "C: the event says count 1, queued 0 and refused 0 (the note was accepted, left the queue and reached no request)"
    else
        t_fail "C: the telemetry log holds $(events) inject_unapplied event(s): $(printf '%s' "$EV" | head_bytes 200) (want 1, count 1, queued 0, refused 0)"
    fi
    RD=$("$BIN" telemetry "$TEL" < /dev/null 2>&1)
    if printf '%s\n' "$RD" | grep -q 'Operator notes not applied: 1, in 1 run'; then
        t_ok "C: \`jichi telemetry\` reads the event and says how many notes in how many runs"
    else
        t_fail "C: \`jichi telemetry\` says of it: [$(printf '%s\n' "$RD" | grep -i 'operator note' | head -1)]"
    fi
    if [ "$(journal)" -eq $((JC0 + 1)) ]; then
        t_ok "C: the control journal has one inject-unapplied line for the run"
    else
        t_fail "C: the control journal has $(( $(journal) - JC0 )) inject-unapplied line(s) for the run (want 1)"
    fi
fi

t_done
