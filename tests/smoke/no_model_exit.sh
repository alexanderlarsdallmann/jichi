#!/bin/sh
# smoke: with no model configured, jichi refuses a prompt and EXITS -- it does not
# crash on the way out (M758).
#
# THE DEFECT. Since M718 the program may run without a provider: the TUI's local
# commands need none, and a turn refuses a prompt it cannot send. Teardown did
# not know that, and called the provider's free through a NULL pointer. So the
# first thing a fresh install did -- `jichi`, then /exit, or `jichi -p hi` -- ended
# in SIGSEGV (exit 139), after the correct refusal had been printed. Found by
# the driver for `jichi ps`, written next, whose first red run exited 139
# instead of 1.
#
# WHY NOTHING SAW IT. The smoke tier runs the TUI on an empty config all the time,
# but ptydrive's `waitexit` recorded the child's status and nothing read it unless
# an `assertexit` followed -- and 27 of the 36 drivers that wait for an exit
# assert none. ptydrive now fails a script whose child died by a signal the script
# did not assert (exit 7); check 3 holds that rule to its word.
. "$(dirname "$0")/_smoke.sh"

t_plan 10
smoke_home
tmp=$(smoke_tmp)
ws=$(smoke_tmp)

# --- 1: a prompt with no config at all is refused, and the run EXITS ---------------
(cd "$ws" && with_deadline 60 "$BIN" --no-session -p "hi" < /dev/null \
    > "$tmp/p.out" 2>&1); rc1=$?
if [ "$rc1" -ne 0 ] && [ "$rc1" -lt 128 ] \
   && grep -q 'no model is configured' "$tmp/p.out"; then
    t_ok "with no model configured, -p is refused and exits $rc1 (no signal)"
else
    t_fail "-p with no model configured (rc=$rc1, 128+ is a signal): $(tail -c 200 "$tmp/p.out")"
fi

# --- 2: the TUI starts, and /exit leaves with status 0 -------------------------------
cat > "$tmp/t.pd" <<'EOF'
expect "for commands" 15
delay 500
send "/exit\r"
waitexit 15
assertexit 0
EOF
(cd "$ws" && "$SMOKE_TOOLS/ptydrive" --deadline 40 --cols 100 --log "$tmp/t.log" \
    "$tmp/t.pd" -- "$BIN" --no-session --no-lite) > "$tmp/t.out" 2>&1; rc2=$?
if [ "$rc2" -eq 0 ]; then
    t_ok "with no model configured, the TUI's /exit exits 0"
else
    t_fail "the TUI with no model configured (ptydrive rc=$rc2): $(tail -c 200 "$tmp/t.out")"
fi

# --- 3: ptydrive fails a child's death by a signal that no assertexit expected --------
# The instrument's own tooth: a child that kills itself with SIGSEGV. The script
# waits for the exit and asserts nothing, the shape of 27 drivers.
cat > "$tmp/s.pd" <<'EOF'
expect "ready" 10
waitexit 10
EOF
"$SMOKE_TOOLS/ptydrive" --deadline 20 "$tmp/s.pd" -- \
    sh -c 'echo ready; sleep 1; kill -SEGV $$' > "$tmp/s.out" 2>&1; rc3=$?
if [ "$rc3" -eq 7 ] && grep -q 'killed by signal' "$tmp/s.out"; then
    t_ok "ptydrive fails a script whose child died by a signal it did not assert (exit 7)"
else
    t_fail "ptydrive let an unasserted SIGSEGV pass (rc=$rc3): $(head_bytes 160 "$tmp/s.out")"
fi

# --- 4: ...and passes one that asserted it ----------------------------------------------
# A driver that MEANS a signal death says so, and is not failed for it.
printf 'expect "ready" 10\nwaitexit 10\nassertexit 139\n' > "$tmp/s2.pd"
"$SMOKE_TOOLS/ptydrive" --deadline 20 "$tmp/s2.pd" -- \
    sh -c 'echo ready; sleep 1; kill -SEGV $$' > "$tmp/s2.out" 2>&1; rc4=$?
if [ "$rc4" -eq 0 ]; then
    t_ok "a script that asserts the signal's status passes"
else
    t_fail "an asserted signal death failed the script (rc=$rc4): $(head_bytes 160 "$tmp/s2.out")"
fi

# --- 5: the same refusal under -q says WHY, and is a configuration error (exit 2) ------
# F42 (2026-11-28, decided 2026-12-02). A script or an agent runs jichi quietly. With
# nothing configured it got one line, `error: invalid argument`, and exit 1: the
# reason went to the log, which -q closes, and what was left was the name of a
# status code. An entry that names a model and no address has been refused at
# startup with its sentence and exit 2 since P107; a configuration that names no
# model at all fell through to the turn.
(cd "$ws" && with_deadline 60 "$BIN" -q --no-session -p "hi" < /dev/null \
    > "$tmp/q.out" 2> "$tmp/q.err"); rc5=$?
if [ "$rc5" -eq 2 ] && grep -q 'no model is configured' "$tmp/q.err" \
   && grep -q 'jichi setup' "$tmp/q.err" && ! grep -q 'invalid argument' "$tmp/q.err"; then
    t_ok "under -q, -p with no model says that no model is configured, names jichi setup, and exits 2"
else
    t_fail "-q -p with no model configured: rc=$rc5 stderr=[$(head_bytes 200 < "$tmp/q.err" | tr '\n' '|')] (want exit 2, 'no model is configured', 'jichi setup', and no bare 'invalid argument')"
fi

# --- 6: and without -q the run is refused BEFORE a turn starts -------------------------
# One refusal, not a turn that fails: no footer about an incomplete answer, no
# second line naming a status code, and nothing on standard output.
if [ "$rc1" -eq 2 ] && ! grep -q 'invalid argument' "$tmp/p.out" \
   && ! grep -q 'THE ANSWER IS INCOMPLETE' "$tmp/p.out" && [ ! -s "$tmp/q.out" ]; then
    t_ok "without -q the refusal is the same exit 2, with no failed turn behind it"
else
    t_fail "-p with no model configured: rc=$rc1 (want 2); a failed turn's footer or a bare status name follows the refusal: [$(grep -c 'THE ANSWER IS INCOMPLETE' "$tmp/p.out") footer line(s), $(grep -c 'invalid argument' "$tmp/p.out") status line(s)]; quiet stdout: $(wc -c < "$tmp/q.out" | tr -d ' ') byte(s)"
fi

# --- 7 to 10: a configuration without a model LISTS none (F44) -------------------------
# F44 (2026-11-28, decided 2026-12-02). The built-in configuration holds one empty
# model entry: no name, no model id, no address. `jichi models` listed it,
#     * 1) (unnamed)        ?        [UNREACHABLE]
#            (default)  roles=-
# after asking the network whether an address it does not have can be reached,
# and doctor counted it: "configuration loaded: 1 model(s); active: ? (?)". So
# the two commands a newcomer runs first described a model that does not exist.
(cd "$ws" && with_deadline 60 "$BIN" models < /dev/null > "$tmp/m.out" 2> "$tmp/m.err"); rc7=$?
if [ "$rc7" -eq 0 ] && grep -q 'No model is configured' "$tmp/m.out" \
   && ! grep -q -e '(unnamed)' -e 'UNREACHABLE' -e '(default)' "$tmp/m.out"; then
    t_ok "with no config, \`jichi models\` says on stdout that no model is configured, and lists none"
else
    t_fail "jichi models with no config: rc=$rc7 stdout=[$(head_bytes 200 < "$tmp/m.out" | tr '\n' '|')] (want 'No model is configured' and no entry)"
fi

printf '%s\n' '{ "lowResource": false, "contextLimit": 9000 }' > "$tmp/nomodel.json"
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/nomodel.json" models < /dev/null > "$tmp/m2.out" 2> "$tmp/m2.err"); rc8=$?
if [ "$rc8" -eq 0 ] && grep -q 'No model is configured' "$tmp/m2.out" \
   && ! grep -q -e '(unnamed)' -e 'UNREACHABLE' "$tmp/m2.out"; then
    t_ok "a config file that sets no model lists none either"
else
    t_fail "jichi --config <a file without models> models: rc=$rc8 stdout=[$(head_bytes 200 < "$tmp/m2.out" | tr '\n' '|')]"
fi

# The control: a config that names one model lists exactly that one, by name.
printf '%s\n' '{ "lowResource": false, "models": [ { "name": "the-one", "provider": "openai", "model": "some-id", "apiBase": "http://127.0.0.1:9/v1", "roles": ["chat"] } ] }' > "$tmp/one.json"
(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/one.json" models < /dev/null > "$tmp/m3.out" 2> "$tmp/m3.err"); rc9=$?
if [ "$rc9" -eq 0 ] && grep -q 'the-one' "$tmp/m3.out" && grep -q 'some-id' "$tmp/m3.out" \
   && ! grep -q 'No model is configured' "$tmp/m3.out" \
   && [ "$(grep -c '^[* ] [0-9][0-9]*) ' "$tmp/m3.out")" -eq 1 ]; then
    t_ok "CONTROL: a config that names one model lists that one"
else
    t_fail "CONTROL: jichi models on a one-model config: rc=$rc9 stdout=[$(head_bytes 240 < "$tmp/m3.out" | tr '\n' '|')]"
fi

(cd "$ws" && with_deadline 90 "$BIN" doctor < /dev/null > "$tmp/d.out" 2>&1)
drow=$(grep -A1 'configuration loaded' "$tmp/d.out" | tail -1)
# ...and it must still FAIL on it: the row that says what to do is further down the
# same block. A first form of this fix put the new wording in a branch of its own
# and so skipped every row after it, that one included; this cell did not see it.
# The failing mark is "x" in a C locale and a cross elsewhere.
nfail=$(grep -c -E '^(x|✗) no model is configured' "$tmp/d.out")
if printf '%s' "$drow" | grep -q '0 model(s)' && ! printf '%s' "$drow" | grep -q 'active: ?' \
   && [ "$nfail" -eq 1 ]; then
    t_ok "doctor counts 0 models in a configuration without one, and still fails on 'no model is configured'"
else
    t_fail "doctor's row under 'configuration loaded' reads [$drow] (want '0 model(s)', not a count of 1 with 'active: ? (?)'); failing rows 'no model is configured': $nfail (want 1)"
fi

t_done
