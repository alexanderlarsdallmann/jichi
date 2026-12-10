#!/bin/sh
# smoke: the workspace path-containment fence (M24). Under --auto the mock
# orders a write_file aimed OUTSIDE the workspace: with the fence ON
# (default under --auto) the file must not appear yet the turn still
# completes; with --no-path-fence the same write succeeds -- proving the
# fence, not some other guard, blocked it.
# (Port of tests/e2e/pathfence.py, M211.)
. "$(dirname "$0")/_smoke.sh"

t_plan 18
smoke_home
tmp=$(smoke_tmp)
ws=$(smoke_tmp)
other=$(smoke_tmp)
outside="$other/escape.txt"

cat > "$tmp/replies.mm" <<EOF
wire openai
rule
  count 1
  tool write_file {"path":"$outside","content":"pwned"}
rule
  text FENCE_DONE
EOF

# Case 1: fence ON (the --auto default) -> the outside write is denied
mkdir -p "$tmp/cap1"
mm_start "$tmp/replies.mm" "$tmp/cap1"
write_config "$tmp/config.json" "$MM_PORT"
out=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config.json" \
      -q --no-session --auto -p "write the file" < /dev/null); rc=$?
mm_stop
if [ ! -e "$outside" ]; then
    t_ok "fence ON: the out-of-root write was denied"
else
    t_fail "fence ON but the outside file was written"
fi
case "$out" in
    *FENCE_DONE*) t_ok "the turn still completed after the denial" ;;
    *) t_fail "turn incomplete (rc=$rc): $(printf '%s' "$out" | head_bytes 120)" ;;
esac

# Case 2: --no-path-fence -> the same write succeeds (the control)
mkdir -p "$tmp/cap2"
mm_start "$tmp/replies.mm" "$tmp/cap2"
write_config "$tmp/config2.json" "$MM_PORT"
out=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config2.json" \
      -q --no-session --auto --no-path-fence -p "write the file" \
      < /dev/null); rc=$?
mm_stop
if [ -e "$outside" ]; then
    t_ok "--no-path-fence: the same write succeeded (the fence was the guard)"
else
    t_fail "write failed even with the fence off (rc=$rc)"
fi

# Case 3 (M383): search_code is a READ tool -- it must consult the same fence,
# or the model can grep file *contents* from outside the workspace (worse than
# list_files, which M324 fenced when it leaked only names). The mock orders a
# search of an outside directory holding a secret; with the fence ON the tool
# result -- carried back in the SECOND request body (mockmodel captures it) --
# must NOT contain the secret's content marker, and the turn still completes.
secret="$other/secret.txt"
printf '%s\n' 'LEAKED_CONTENT_XYZZY' > "$secret"
cat > "$tmp/search.mm" <<EOF
wire openai
rule
  count 1
  tool search_code {"pattern":"LEAKED","path":"$other"}
rule
  text SEARCH_FENCE_DONE
EOF
mkdir -p "$tmp/cap3"
mm_start "$tmp/search.mm" "$tmp/cap3"
write_config "$tmp/config3.json" "$MM_PORT"
out=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config3.json" \
      -q --no-session --auto -p "search outside" < /dev/null); rc=$?
mm_stop
if [ -f "$tmp/cap3/req.2" ] && ! grep -q "XYZZY" "$tmp/cap3/req.2"; then
    t_ok "search_code fence: outside file content did not leak into the result"
else
    t_fail "search_code leaked outside content (req.2): $(grep -o 'XYZZY' "$tmp/cap3/req.2" 2>/dev/null | head -1)"
fi
case "$out" in
    *SEARCH_FENCE_DONE*) t_ok "the turn completed after the search fence denial" ;;
    *) t_fail "search turn incomplete (rc=$rc): $(printf '%s' "$out" | head_bytes 120)" ;;
esac

# --- 6 to 10: a value on pathFence that jichi cannot read (def-415) -------------
# THE DEFECT, measured on 2026-11-17 and again on 2026-11-26: `"pathFence": "ture"`
# was read as OFF, in every mode, where leaving the key out means "on under
# --auto"; doctor called it "path fence off" and `doctor --unattended` called it
# "explicitly off". A typo meant as `true` opened the fence. The operator's
# decision of 2026-11-17 (docs/DECISIONS.md): an unreadable value on a fence key
# closes the fence, in every mode, and jichi says so.
#   6  by effect, in a run WITHOUT --auto (where an absent key leaves the fence
#      off): with "ture" an outside search must not leak.
#   7  the load-time warning names the key and the value (not under -q,
#      which silences every warning).
#   8  doctor shows a problem that names pathFence, not "path fence off".
#   9  doctor --unattended fails it as unreadable, not as "explicitly off".
#  10  CONTROL: `false` is still off. Without it, a jichi that turned every
#      fence on would pass 6 to 9.
mkdir -p "$tmp/cap6"
mm_start "$tmp/search.mm" "$tmp/cap6"
write_config "$tmp/config6.json" "$MM_PORT" '"pathFence":"ture"'
out6=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config6.json" \
      -q --no-session -p "search outside" < /dev/null 2> "$tmp/err6"); rc6=$?
mm_stop
if [ -f "$tmp/cap6/req.2" ] && ! grep -q "XYZZY" "$tmp/cap6/req.2"; then
    t_ok "6 \"pathFence\": \"ture\" fences a run without --auto: the outside content did not leak"
else
    t_fail "6 \"pathFence\": \"ture\" left the fence OFF in a run without --auto (rc=$rc6): outside content in the result: $(grep -c 'XYZZY' "$tmp/cap6/req.2" 2>/dev/null) line(s); req.2 present: $([ -f "$tmp/cap6/req.2" ] && echo yes || echo no)"
fi
# The run above has -q, which silences every warning, this one too. The warning
# is read where a person meets it: on stderr of a command without -q.
"$BIN" --config "$tmp/config6.json" doctor < /dev/null > /dev/null 2> "$tmp/err7"
if grep 'pathFence' "$tmp/err7" 2>/dev/null | grep -q 'ture'; then
    t_ok "7 the load-time warning names the key and the value"
else
    t_fail "7 no warning that names pathFence and the unreadable value (stderr: $(head_bytes 160 "$tmp/err7" 2>/dev/null | tr '\n' '|'))"
fi
doc8=$("$BIN" --config "$tmp/config6.json" doctor < /dev/null 2>&1)
if printf '%s' "$doc8" | grep -i 'fence' | grep -q 'cannot read' && \
   ! printf '%s' "$doc8" | grep -q 'path fence off'; then
    t_ok "8 doctor shows the unreadable pathFence as a problem, and the fence as on"
else
    t_fail "8 doctor does not report the unreadable value: $(printf '%s' "$doc8" | grep -i 'fence' | head -2 | tr '\n' '|')"
fi
doc9=$("$BIN" --config "$tmp/config6.json" doctor --unattended < /dev/null 2>&1)
if printf '%s' "$doc9" | grep 'unattended' | grep -i 'fence' | grep -q 'cannot read' && \
   ! printf '%s' "$doc9" | grep -q 'explicitly off'; then
    t_ok "9 doctor --unattended fails it as an unreadable value, not as explicitly off"
else
    t_fail "9 doctor --unattended: $(printf '%s' "$doc9" | grep 'unattended' | grep -i 'fence' | head -1)"
fi
write_config "$tmp/config10.json" "$MM_PORT" '"pathFence":false'
doc10=$("$BIN" --config "$tmp/config10.json" doctor < /dev/null 2>&1)
if printf '%s' "$doc10" | grep -q 'path fence off'; then
    t_ok "10 CONTROL: \"pathFence\": false is still off"
else
    t_fail "10 CONTROL: \"pathFence\": false is no longer reported off: $(printf '%s' "$doc10" | grep -i 'fence' | head -1)"
fi

# --- 11 to 14: strictness.unreadableFence, the report's level (def-415) ----------
# The decision of 2026-11-17, point 2: the READING of an unreadable fence value
# is always strict (cells 6 to 10), and the REPORT has a level: `warn`, the
# default, one line at load time; `refuse`, which stops jichi before the run. A
# drive that must not start on a config its writer did not mean runs in refuse.
#   11  refuse + "pathFence": "ture": no run. Exit 2, no request reaches the
#       model, and the message names the key, the value and the setting.
#   12  refuse + a readable pathFence: the run goes on as ever (the setting is
#       about UNREADABLE values, not about fences).
#   13  refuse does not stop the commands that explain and repair: doctor still
#       reports the unreadable value.
#   14  a word on the setting itself that is neither warn nor refuse is said
#       aloud, and warn stays in effect (a typo neither tightens nor loosens).
cat > "$tmp/r11.mm" <<EOF
wire openai
rule
  text FENCE_STRICT_DONE
EOF
mkdir -p "$tmp/cap11"
# Twelve requests at most: a run makes more than one, and no cell may fail
# because an earlier one used the mock up (cell 14 did, on the unfixed code).
mm_start "$tmp/r11.mm" "$tmp/cap11" 12
write_config "$tmp/config11.json" "$MM_PORT" '"pathFence":"ture","strictness":{"unreadableFence":"refuse"}'
out11=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config11.json" \
      --no-session -p "say done" < /dev/null 2> "$tmp/err11"); rc11=$?
_n11=$(ls "$tmp/cap11" 2>/dev/null | grep -c '^req\.')
if [ "$rc11" -ne 2 ] || [ "$_n11" -ne 0 ]; then
    t_fail "11 with strictness.unreadableFence=refuse and \"pathFence\": \"ture\" the run was not stopped before it began (rc=$rc11, want 2; $_n11 request(s) reached the model, want 0): $(printf '%s' "$out11" | head_bytes 80) $(tr '\n' '|' < "$tmp/err11" | head_bytes 240)"
elif ! grep 'pathFence' "$tmp/err11" | grep 'ture' | grep -q 'unreadableFence'; then
    t_fail "11 the refusal does not name the key, the value and the setting in one line: $(tr '\n' '|' < "$tmp/err11" | head_bytes 300)"
else
    t_ok "11 strictness.unreadableFence=refuse stops the run before it begins on \"pathFence\": \"ture\": exit 2, no request to the model, and one line names the key, the value and the setting"
fi
write_config "$tmp/config12.json" "$MM_PORT" '"pathFence":true,"strictness":{"unreadableFence":"refuse"}'
out12=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config12.json" \
      -q --no-session -p "say done" < /dev/null 2> "$tmp/err12"); rc12=$?
case "$out12" in
    *FENCE_STRICT_DONE*) t_ok "12 refuse with a READABLE pathFence does not stop anything: the run answers" ;;
    *) t_fail "12 refuse stopped a run whose pathFence is readable (rc=$rc12): $(printf '%s' "$out12" | head_bytes 80) $(tr '\n' '|' < "$tmp/err12" | head_bytes 200)" ;;
esac
out13=$(cd "$ws" && "$BIN" --config "$tmp/config11.json" doctor < /dev/null 2> "$tmp/err13"); rc13=$?
if printf '%s' "$out13" | grep -q "pathFence has a value jichi cannot read"; then
    t_ok "13 under refuse, doctor still runs and reports the unreadable value (the command that explains is not stopped)"
else
    t_fail "13 under refuse, doctor did not report the unreadable pathFence (rc=$rc13): $(printf '%s' "$out13" | tail -3 | tr '\n' '|' | head_bytes 240) $(tr '\n' '|' < "$tmp/err13" | head_bytes 160)"
fi
write_config "$tmp/config14.json" "$MM_PORT" '"pathFence":"ture","strictness":{"unreadableFence":"refus"}'
out14=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config14.json" \
      --no-session -p "say done" < /dev/null 2> "$tmp/err14"); rc14=$?
mm_stop
if ! grep 'unreadableFence' "$tmp/err14" | grep 'refus' | grep -q 'warn'; then
    t_fail "14 a misspelt strictness.unreadableFence (\"refus\") is not said aloud with the level that stays in effect: $(tr '\n' '|' < "$tmp/err14" | head_bytes 300)"
else
    case "$out14" in
        *FENCE_STRICT_DONE*) t_ok "14 a misspelt strictness.unreadableFence is named with the word and \"warn\" stays in effect: the run goes on, fenced" ;;
        *) t_fail "14 with a misspelt level the run did not go on under warn (rc=$rc14): $(printf '%s' "$out14" | head_bytes 80)" ;;
    esac
fi

# --- 15 to 18: the telemetry event, and its reader (def-415) ---------------------
# The decision of 2026-11-17, point 2: "In every mode a telemetry event records
# it, with its reader." The warning line is on stderr, which an unattended run
# does not read; the default level, warn, is provisional, and what revisits it is
# "the telemetry count of unreadable fence values over a long-running drive".
# Without the event there is nothing to count.
#   15  a run with "pathFence": "ture": the log holds one fence_unreadable event
#       with the key, the value as written, the source and the level.
#   16  `jichi telemetry <log>` says how many, and names the key.
#   17  under refuse no run begins, and the event is in the log all the same.
#   18  a readable pathFence: no such event, and the reader says nothing of it.
mkdir -p "$tmp/cap15"
mm_start "$tmp/r11.mm" "$tmp/cap15" 12
write_config "$tmp/config15.json" "$MM_PORT" '"pathFence":"ture"'
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config15.json" -q --no-session \
      --log "$tmp/t15.jsonl" -p "say done" < /dev/null) > "$tmp/out15" 2> "$tmp/err15"
_e15=$(grep -c '"event": *"fence_unreadable"' "$tmp/t15.jsonl" 2>/dev/null)
_l15=$(grep '"event": *"fence_unreadable"' "$tmp/t15.jsonl" 2>/dev/null | head -1)
if [ "$_e15" = "1" ] && printf '%s' "$_l15" | grep -q '"key": *"pathFence"' \
   && printf '%s' "$_l15" | grep -q 'ture' && printf '%s' "$_l15" | grep -q '"source": *"config"' \
   && printf '%s' "$_l15" | grep -q '"level": *"warn"'; then
    t_ok "15 a run on \"pathFence\": \"ture\" writes ONE fence_unreadable event with the key, the value as written, the source and the level"
else
    t_fail "15 the telemetry log holds $_e15 fence_unreadable event(s) (want 1, with key pathFence, the value, source config, level warn): $(printf '%s' "$_l15" | head_bytes 240) -- an unattended run does not read stderr, and nothing can be counted"
fi
out16=$("$BIN" telemetry "$tmp/t15.jsonl" < /dev/null 2>&1)
if printf '%s' "$out16" | grep -i 'unreadable fence' | grep -q 'pathFence'; then
    t_ok "16 \`jichi telemetry\` reads the event: it says how many unreadable fence values the log holds and names the key"
else
    t_fail "16 \`jichi telemetry\` says nothing of the unreadable fence value in the log: $(printf '%s' "$out16" | tail -4 | tr '\n' '|' | head_bytes 300)"
fi
write_config "$tmp/config17.json" "$MM_PORT" '"pathFence":"ture","strictness":{"unreadableFence":"refuse"}'
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config17.json" -q --no-session \
      --log "$tmp/t17.jsonl" -p "say done" < /dev/null) > "$tmp/out17" 2> "$tmp/err17"; rc17=$?
_l17=$(grep '"event": *"fence_unreadable"' "$tmp/t17.jsonl" 2>/dev/null | head -1)
if [ "$rc17" -eq 2 ] && printf '%s' "$_l17" | grep -q '"level": *"refuse"' && printf '%s' "$_l17" | grep -q '"key": *"pathFence"'; then
    t_ok "17 under refuse the run does not begin (exit 2) and the event is in the log all the same, with its level"
else
    t_fail "17 under refuse (rc=$rc17, want 2) the log does not hold the event with level refuse: $(printf '%s' "$_l17" | head_bytes 200) $(ls -l "$tmp/t17.jsonl" 2>&1 | head_bytes 80)"
fi
write_config "$tmp/config18.json" "$MM_PORT" '"pathFence":true'
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config18.json" -q --no-session \
      --log "$tmp/t18.jsonl" -p "say done" < /dev/null) > "$tmp/out18" 2> "$tmp/err18"
mm_stop
out18=$("$BIN" telemetry "$tmp/t18.jsonl" < /dev/null 2>&1)
_n18=$(grep -c '"event": *"turn_start"' "$tmp/t18.jsonl" 2>/dev/null)
if [ "$_n18" -ge 1 ] && ! grep -q 'fence_unreadable' "$tmp/t18.jsonl" && ! printf '%s' "$out18" | grep -qi 'unreadable fence'; then
    t_ok "18 CONTROL: a readable pathFence writes no such event (the log has its turn_start), and the reader says nothing of it"
else
    t_fail "18 CONTROL: with a readable pathFence the log has $_n18 turn_start event(s) (want at least 1) and $(grep -c 'fence_unreadable' "$tmp/t18.jsonl" 2>/dev/null) fence_unreadable (want 0); the reader: $(printf '%s' "$out18" | grep -i 'unreadable' | head_bytes 160)"
fi

t_done
