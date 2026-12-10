#!/bin/sh
# smoke: which of a supervisor's notes did a parallel worker read?
#
# THE DEFECT. `inject-task` puts a note into one worker's pipe and answers at
# once. The worker reads its pipe only at a tool boundary. A worker whose next
# reply is its last has no further boundary: the note stays in the pipe, the
# worker ends, and nobody is told. The reply no longer promises delivery (cell
# 17 of parallel_abnormal_endings); this driver holds the second half: the
# loss is REPORTED. The child counts the lines it folded that a model request
# then carried and sends the count with its result; the parent knows what it
# accepted, and subtracts.
#
# UNIVERSE: one batch of one worker per cell, the mock model, the control
# socket. Four endings of a note:
#   A  sent before the worker's tool boundary     -> read; no line, 1 and 1
#   B  sent after the worker's LAST tool boundary -> "was not delivered", 1 and 0
#   C  accepted, then the worker is stopped       -> "could not be confirmed",
#                                                    1 and no count
#   D  no operator note; the parent's own wrap-up -> no line, 0 (the parent's
#      lines travel the same pipe and are not notes)
#   E  D, and a note sent after the wrap-up was read -> "was not delivered":
#      the two lines the worker did read were the parent's, not the note
#   F  folded at a boundary after which the worker makes no request (its
#      iteration limit) -> "was not delivered": folded is not read
# Cell A's note has two lines. It is ONE note, accepted once and read once.
#
# WHAT IS AND IS NOT CHECKED:
#   checked      -- the batch result the lead model reads, the worker_outcome
#                   event, and `status` while the batch is live, for each ending.
#   checked      -- each cell's INSTRUMENT: that the note was accepted, and
#                   whether the worker's requests carried it. A cell whose note
#                   was refused, or arrived on the other side of the boundary
#                   than the cell means, says so and fails.
#   NOT checked  -- that the model acted on a note. "Read" means: in a request
#                   the model received.
#   NOT checked  -- a note of which only a part reached the pipe.
#
# ORDER, NOT SLEEP. Cell B must send its note after the worker's last boundary.
# The mock captures a request when it arrives and then holds its reply (a
# `delay`); the driver waits for that capture -- the request that follows the
# boundary -- and sends the note while the reply is held. The delay is the
# width of the window, not a measurement of the machine: if the window is
# missed the note is refused (the task is done) and the instrument says so.
. "$(dirname "$0")/_smoke.sh"

t_plan 15
smoke_home
tmp=$(smoke_tmp)

JQ="$SMOKE_TOOLS/jsonq"
SOCKQ="$SMOKE_TOOLS/sockq"

# The control-socket idiom of parallel_supervise: replies go to a FILE, never
# through a command substitution around the client.
cs() { printf '%s\n' "$2" | "$SOCKQ" --deadline 30 "$1" > "$tmp/reply" 2>&1; }
ctl_wait_batch() {
    _wl_i=0
    while [ "$_wl_i" -lt 60 ]; do
        cs "$1" '{"v":1,"type":"status"}'
        [ "$("$JQ" .last_tool < "$tmp/reply" 2>/dev/null)" = "spawn_parallel" ] && return 0
        _wl_i=$((_wl_i + 1)); sleep 0.5
    done
    return 1
}
wait_sock() {
    _ws_i=0
    while [ ! -S "$1" ] && [ "$_ws_i" -lt 120 ]; do sleep 0.5; _ws_i=$((_ws_i + 1)); done
    [ -S "$1" ]
}
# start_lead <mm-file> <sock> [extra top-level JSON, with a leading comma] [maxSubagentIters]
# -> WS, CAP, OUT, LPID, TEL
start_lead() {
    WS=$(smoke_tmp); printf 'seed\n' > "$WS/seed.txt"
    CAP=$(smoke_tmp)
    cp "$1" "$CAP/r.mm"
    mm_start_unbounded "$CAP/r.mm" "$CAP/cap"
    cat > "$CAP/cfg.json" <<EOF
{"toolProfile":"full","lowResource":false,"models":[{"name":"m","provider":"openai",
 "model":"mock","apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKey":"x","roles":["chat"]}],
 "snapshots":true,"repoMap":false,"references":false,"maxRetries":0,"shellFence":false,
 "maxSubagentIters":${4:-40}${3:-}}
EOF
    OUT="$CAP/out"; TEL="$CAP/tel.jsonl"
    rm -f "$2"
    ( cd "$WS" && with_deadline 120 "$BIN" --config "$CAP/cfg.json" --control "$2" \
        -q --auto --log "$TEL" --log-level full \
        -p "LEADX run the batch" < /dev/null > "$OUT" 2>&1 ) &
    LPID=$!
}
finish_lead() { wait "$LPID" 2>/dev/null; mm_stop; }
# The request in which the lead model reads the batch's result.
lead_result() { grep -l '## Parallel agents' "$CAP"/cap/req.* 2>/dev/null | head -1; }
# in_child_reqs <child-word> <marker> -> how many of that child's requests carry the marker
in_child_reqs() {
    _n=0
    for _f in "$CAP"/cap/req.*; do
        [ -f "$_f" ] || continue
        grep -q "$1" "$_f" 2>/dev/null || continue
        grep -q '## Parallel agents' "$_f" 2>/dev/null && continue
        grep -q "$2" "$_f" 2>/dev/null && _n=$((_n + 1))
    done
    echo "$_n"
}
# outcome <member> -> that member of task 1's worker_outcome event, or "absent"
outcome() {
    _l=$(grep '"event": *"worker_outcome"' "$TEL" 2>/dev/null | grep '"task": *1[,}]' | head -1)
    _v=$(printf '%s\n' "$_l" | grep -o "\"$1\": *[0-9-]*" | head -1 | sed 's/.*: *//')
    echo "${_v:-absent}"
}
result_notes() { grep -o -E '[0-9]+ operator note[^"\\]*' "$1" 2>/dev/null | head -3 | tr '\n' '|'; }
# said <result-file-or-empty> -> a phrase for a failure line
said() {
    if [ -n "$1" ]; then printf 'says of notes: [%s]' "$(result_notes "$1")"
    else printf 'was never sent to the lead model'; fi
}

# --- A: a note sent BEFORE the worker's tool boundary is read --------------------
cat > "$tmp/a.mm" <<'EOF'
wire openai
rule
  match "LEADX"
  match "## Parallel agents"
  text LEAD-DONE
rule
  match "LEADX"
  tool spawn_parallel {"tasks":[{"task":"CHILDA read one file","max_tool_calls":8}]}
rule
  match "CHILDA"
  match "\"role\":\"tool\""
  text CHILDA-ANSWER
rule
  match "CHILDA"
  delay 2500
  tool read_file {"path":"seed.txt"}
EOF
start_lead "$tmp/a.mm" "$tmp/a.sock"
if ! wait_sock "$tmp/a.sock" || ! ctl_wait_batch "$tmp/a.sock"; then
    finish_lead
    t_fail "A: the batch never became live"
    t_fail "A: (not reached) status"
    t_fail "A: (not reached) the result"
    t_fail "A: (not reached) the event"
else
    cs "$tmp/a.sock" '{"v":1,"type":"inject-task","task":0,"text":"NOTE-A-MARK\nits second line"}'
    cp "$tmp/reply" "$tmp/a.reply"
    cs "$tmp/a.sock" '{"v":1,"type":"status"}'
    A_ST=$("$JQ" '.batch.tasks[0].notes_accepted' < "$tmp/reply" 2>/dev/null)
    A_SR=$("$JQ" '.batch.tasks[0].notes_read' < "$tmp/reply" 2>/dev/null)
    finish_lead
    A_IN=$(in_child_reqs CHILDA NOTE-A-MARK)
    if grep -q '"ok": *true' "$tmp/a.reply" && [ "$A_IN" -ge 1 ]; then
        t_ok "A instrument: the note was accepted and the worker's next request carried it"
    else
        t_fail "A instrument: accepted=$(head_bytes 120 < "$tmp/a.reply") in the worker's requests=$A_IN (want >= 1) -- the cell did not send its note before the boundary"
    fi
    if [ "$A_ST" = "1" ] && [ -z "$A_SR" -o "$A_SR" = "null" ]; then
        t_ok "A: status of a live task shows notes_accepted 1 and no notes_read yet"
    else
        t_fail "A: status of the live task: notes_accepted=[${A_ST:-absent}] notes_read=[${A_SR:-absent}] (want 1, and none while the task runs)"
    fi
    R=$(lead_result)
    if [ -n "$R" ] && ! grep -q 'operator note' "$R"; then
        t_ok "A: a note that was read adds no line to the batch result"
    else
        t_fail "A: the batch result $(said "$R")"
    fi
    if [ "$(outcome notes_accepted)" = 1 ] && [ "$(outcome notes_read)" = 1 ]; then
        t_ok "A: worker_outcome carries notes_accepted 1 and notes_read 1"
    else
        t_fail "A: worker_outcome notes_accepted=$(outcome notes_accepted) notes_read=$(outcome notes_read) (want 1 and 1)"
    fi
fi

# --- B: a note sent AFTER the worker's last tool boundary is reported lost ------
cat > "$tmp/b.mm" <<'EOF'
wire openai
rule
  match "LEADX"
  match "## Parallel agents"
  text LEAD-DONE
rule
  match "LEADX"
  tool spawn_parallel {"tasks":[{"task":"CHILDB read one file","max_tool_calls":8}]}
rule
  match "CHILDB"
  match "\"role\":\"tool\""
  delay 6000
  text CHILDB-ANSWER
rule
  match "CHILDB"
  tool read_file {"path":"seed.txt"}
EOF
start_lead "$tmp/b.mm" "$tmp/b.sock"
if ! wait_sock "$tmp/b.sock"; then
    finish_lead
    t_fail "B: the control socket never appeared"
    t_fail "B: (not reached) the result"
    t_fail "B: (not reached) the event"
else
    # The worker's request AFTER its tool call has arrived at the mock: the
    # boundary is behind it, and the reply is held for the delay.
    i=0; B_SEEN=0
    while [ "$i" -lt 600 ]; do
        for f in "$CAP"/cap/req.*; do
            [ -f "$f" ] || continue
            if grep -q 'CHILDB' "$f" 2>/dev/null && grep -q '"role":"tool"' "$f" 2>/dev/null \
               && ! grep -q '## Parallel agents' "$f" 2>/dev/null; then B_SEEN=1; fi
        done
        [ "$B_SEEN" = 1 ] && break
        i=$((i + 1)); sleep 0.1 2>/dev/null || sleep 1
    done
    cs "$tmp/b.sock" '{"v":1,"type":"inject-task","task":0,"text":"NOTE-B-MARK"}'
    cp "$tmp/reply" "$tmp/b.reply"
    finish_lead
    B_IN=$(in_child_reqs CHILDB NOTE-B-MARK)
    if [ "$B_SEEN" = 1 ] && grep -q '"ok": *true' "$tmp/b.reply" && [ "$B_IN" -eq 0 ]; then
        t_ok "B instrument: the note was accepted after the worker's last boundary and no request carried it"
    else
        t_fail "B instrument: last request seen=$B_SEEN accepted=$(head_bytes 120 < "$tmp/b.reply") in the worker's requests=$B_IN (want 1, ok, 0) -- the window was missed and the cells below measure nothing"
    fi
    R=$(lead_result)
    if [ -n "$R" ] && grep -q '1 operator note was not delivered to task 1' "$R"; then
        t_ok "B: the batch result tells the lead model that 1 operator note was not delivered to task 1"
    else
        t_fail "B: an accepted note was lost and the batch result $(said "$R") (want: 1 operator note was not delivered to task 1)"
    fi
    if [ "$(outcome notes_accepted)" = 1 ] && [ "$(outcome notes_read)" = 0 ]; then
        t_ok "B: worker_outcome carries notes_accepted 1 and notes_read 0"
    else
        t_fail "B: worker_outcome notes_accepted=$(outcome notes_accepted) notes_read=$(outcome notes_read) (want 1 and 0)"
    fi
fi

# --- C: unknown is not zero ------------------------------------------------------
# The worker is stopped after its note was accepted. It sends no result, so the
# parent cannot know what it read, and must say so.
cat > "$tmp/c.mm" <<'EOF'
wire openai
rule
  match "LEADX"
  match "## Parallel agents"
  text LEAD-DONE
rule
  match "LEADX"
  tool spawn_parallel {"tasks":[{"task":"CHILDC read one file","max_tool_calls":8}]}
rule
  match "CHILDC"
  match "\"role\":\"tool\""
  text CHILDC-ANSWER
rule
  match "CHILDC"
  delay 5000
  tool read_file {"path":"seed.txt"}
EOF
start_lead "$tmp/c.mm" "$tmp/c.sock"
if ! wait_sock "$tmp/c.sock" || ! ctl_wait_batch "$tmp/c.sock"; then
    finish_lead
    t_fail "C: the batch never became live"
    t_fail "C: (not reached) the event"
else
    cs "$tmp/c.sock" '{"v":1,"type":"inject-task","task":0,"text":"NOTE-C-MARK"}'
    cp "$tmp/reply" "$tmp/c.reply"
    cs "$tmp/c.sock" '{"v":1,"type":"stop-task","task":0,"reason":"the cell stops it"}'
    cp "$tmp/reply" "$tmp/c.stop"
    finish_lead
    R=$(lead_result)
    if grep -q '"ok": *true' "$tmp/c.reply" && grep -q '"ok": *true' "$tmp/c.stop" \
       && [ -n "$R" ] && grep -q '1 operator note to task 1 could not be confirmed' "$R"; then
        t_ok "C: for a stopped worker the batch result says the note could not be confirmed"
    else
        t_fail "C: note accepted=$(head_bytes 80 < "$tmp/c.reply") stop=$(head_bytes 80 < "$tmp/c.stop"); the batch result $(said "$R") (want: 1 operator note to task 1 could not be confirmed)"
    fi
    if [ "$(outcome notes_accepted)" = 1 ] && [ "$(outcome notes_read)" = absent ]; then
        t_ok "C: worker_outcome carries notes_accepted 1 and NO notes_read (unknown is not 0)"
    else
        t_fail "C: worker_outcome notes_accepted=$(outcome notes_accepted) notes_read=$(outcome notes_read) (want 1 and absent)"
    fi
fi

# --- D: the parent's own lines are not notes -------------------------------------
# parallelSupervise with action wrapup: the parent writes its wrap-up text and
# its stop line into the SAME pipe. The worker folds them like any line. No
# operator sent anything, so nothing was accepted and nothing is lost.
cat > "$tmp/d.mm" <<'EOF'
wire openai
rule
  match "LEADX"
  match "## Parallel agents"
  text LEAD-DONE
rule
  match "LEADX"
  tool spawn_parallel {"tasks":[{"task":"CHILDD wrapup","write":true,"max_tool_calls":40}]}
rule
  match "CHILDD"
  match "Stop here"
  text CHILDD-REPORT
rule
  match "CHILDD"
  nomatch "\"role\":\"tool\""
  tool write_file {"path":"s.txt","content":"s\n"}
rule
  match "CHILDD"
  match "\"role\":\"tool\""
  delay 1000
  tool run_terminal_command {"command":"n=$(cat .rot 2>/dev/null || echo 0); n=$((n+1)); echo $n > .rot; echo rot-$n"}
EOF
start_lead "$tmp/d.mm" "$tmp/d.sock" ',"parallelSupervise":{"noEditSec":2,"placeholders":2,"action":"wrapup","graceSec":5}'
finish_lead
D_IN=$(in_child_reqs CHILDD 'Stop here')
if [ "$D_IN" -ge 1 ]; then
    t_ok "D instrument: the parent's wrap-up line reached the worker through the pipe"
else
    t_fail "D instrument: no request of the worker carries the parent's wrap-up text -- the supervision did not fire and the cell below measures nothing"
fi
R=$(lead_result)
if [ -n "$R" ] && ! grep -q 'operator note' "$R" \
   && [ "$(outcome notes_accepted)" = 0 ] && [ "$(outcome notes_read)" = 0 ]; then
    t_ok "D: the parent's own lines are not counted as notes (no line; 0 accepted, 0 read)"
else
    t_fail "D: the batch result $(said "$R"); worker_outcome notes_accepted=$(outcome notes_accepted) notes_read=$(outcome notes_read) (want no line, 0 and 0)"
fi

# --- E: a note behind the parent's own lines -------------------------------------
# D again, and an operator's note that arrives after the worker's last request
# was sent. The worker read two lines of its pipe, both the parent's. A parent
# that took "two lines read" for "the note was read" would report nothing.
sed -e 's/CHILDD/CHILDE/g' -e 's/^  text CHILDE-REPORT$/  delay 6000\
  text CHILDE-REPORT/' "$tmp/d.mm" > "$tmp/e.mm"
start_lead "$tmp/e.mm" "$tmp/e.sock" ',"parallelSupervise":{"noEditSec":2,"placeholders":2,"action":"wrapup","graceSec":30}'
i=0; E_SEEN=0
while [ "$i" -lt 900 ]; do
    for f in "$CAP"/cap/req.*; do
        [ -f "$f" ] || continue
        if grep -q 'CHILDE' "$f" 2>/dev/null && grep -q 'Stop here' "$f" 2>/dev/null \
           && ! grep -q '## Parallel agents' "$f" 2>/dev/null; then E_SEEN=1; fi
    done
    [ "$E_SEEN" = 1 ] && break
    i=$((i + 1)); sleep 0.1 2>/dev/null || sleep 1
done
cs "$tmp/e.sock" '{"v":1,"type":"inject-task","task":0,"text":"NOTE-E-MARK"}'
cp "$tmp/reply" "$tmp/e.reply"
finish_lead
E_IN=$(in_child_reqs CHILDE NOTE-E-MARK)
if [ "$E_SEEN" = 1 ] && grep -q '"ok": *true' "$tmp/e.reply" && [ "$E_IN" -eq 0 ]; then
    t_ok "E instrument: the note was accepted after the worker had read the parent's wrap-up, and no request carried it"
else
    t_fail "E instrument: wrap-up request seen=$E_SEEN accepted=$(head_bytes 120 < "$tmp/e.reply") in the worker's requests=$E_IN (want 1, ok, 0) -- the window was missed and the cell below measures nothing"
fi
R=$(lead_result)
if [ -n "$R" ] && grep -q '1 operator note was not delivered to task 1' "$R" \
   && [ "$(outcome notes_accepted)" = 1 ] && [ "$(outcome notes_read)" = 0 ]; then
    t_ok "E: the lines the worker read were the parent's own; the note behind them is reported as not delivered (1 accepted, 0 read)"
else
    t_fail "E: the batch result $(said "$R"); worker_outcome notes_accepted=$(outcome notes_accepted) notes_read=$(outcome notes_read) (want: 1 operator note was not delivered to task 1; 1 and 0)"
fi

# --- F: folded is not read -------------------------------------------------------
# The worker has ONE iteration. The note arrives while its only request is in
# flight; the boundary after the tool call folds it into the history; the
# iteration limit ends the run there, and no request is built from that
# history. A child that reported what it FOLDED would call this note read.
cat > "$tmp/f.mm" <<'EOF'
wire openai
rule
  match "LEADX"
  match "## Parallel agents"
  text LEAD-DONE
rule
  match "LEADX"
  tool spawn_parallel {"tasks":[{"task":"CHILDF read one file","max_tool_calls":8}]}
rule
  match "CHILDF"
  delay 2500
  tool read_file {"path":"seed.txt"}
EOF
start_lead "$tmp/f.mm" "$tmp/f.sock" '' 1
if ! wait_sock "$tmp/f.sock" || ! ctl_wait_batch "$tmp/f.sock"; then
    finish_lead
    t_fail "F: the batch never became live"
    t_fail "F: (not reached) the result"
else
    cs "$tmp/f.sock" '{"v":1,"type":"inject-task","task":0,"text":"NOTE-F-MARK"}'
    cp "$tmp/reply" "$tmp/f.reply"
    finish_lead
    F_IN=$(in_child_reqs CHILDF NOTE-F-MARK)
    F_REQ=$(in_child_reqs CHILDF CHILDF)
    if grep -q '"ok": *true' "$tmp/f.reply" && [ "$F_IN" -eq 0 ] && [ "$F_REQ" -eq 1 ]; then
        t_ok "F instrument: the note was accepted, and the worker made its one request before the note"
    else
        t_fail "F instrument: accepted=$(head_bytes 120 < "$tmp/f.reply") the worker's requests=$F_REQ (want 1) of which carry the note=$F_IN (want 0) -- the worker was not held to one iteration and the cell below measures nothing"
    fi
    R=$(lead_result)
    if [ -n "$R" ] && grep -q '1 operator note was not delivered to task 1' "$R" \
       && [ "$(outcome notes_accepted)" = 1 ] && [ "$(outcome notes_read)" = 0 ]; then
        t_ok "F: a note folded after the worker's last request is reported as not delivered (1 accepted, 0 read)"
    else
        t_fail "F: the batch result $(said "$R"); worker_outcome notes_accepted=$(outcome notes_accepted) notes_read=$(outcome notes_read) (want: 1 operator note was not delivered to task 1; 1 and 0)"
    fi
fi

t_done
