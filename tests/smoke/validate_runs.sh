#!/bin/sh
# smoke: `config validate` fails what jichi refuses to run (M719, plan D5 --
# decided "fail" by the operator on 2026-09-23).
#
# THE DEFECT, measured by the M713 review on the installed v0.10.0: against
# `{"models":[{"name":"a"}]}`,
#
#     jichi --config cfg.json config validate   ->  OK: cfg.json            exit 0
#     jichi --config cfg.json doctor            ->  x no model is configured  exit 1
#
# The same file, opposite verdicts -- and the OK was a statement about a config
# the program will not run. DEFERRED.md carried it as "should validate surface
# posture warnings", on the premise that such a config resolves to a priced
# default; M709 had already made that false.
#
# THE DECISION, and its limit. `validate` fails, with doctor's OWN sentence, for
# what jichi refuses to run with: an active model that names no model id, and --
# since M718 -- one that names a model but no wire dialect. Everything else stays
# a parse check: doctor's WARNINGS (no key, no pricing) do not fail it, because
# two renderers of one judgement drift apart (check 4 holds that line). The
# sentence is compared against doctor's actual output, not a copy of it, so the
# two surfaces cannot drift apart silently (check 2).
. "$(dirname "$0")/_smoke.sh"

t_plan 12
smoke_home
tmp=$(smoke_tmp)
unset ANTHROPIC_API_KEY OPENAI_API_KEY JC_PROVIDER

printf '%s\n' '{"lowResource":false,"models":[{"name":"a"}]}' > "$tmp/nomodel.json"
printf '%s\n' '{"lowResource":false,"models":[{"name":"a","model":"some-model","apiBase":"http://127.0.0.1:9/v1"}]}' \
    > "$tmp/noprov.json"
printf '%s\n' '{"lowResource":false,"models":[{"name":"a","provider":"openai","model":"some-model","apiBase":"http://127.0.0.1:9/v1"}]}' \
    > "$tmp/runs.json"
printf '%s\n' '{"lowResource":false,"models":[{"name":"a",' > "$tmp/broken.json"

val() {   # val NAME -> $tmp/NAME.val (stdout+stderr), $tmp/NAME.vrc
    with_deadline 30 "$BIN" --config "$tmp/$1.json" config validate \
        < /dev/null > "$tmp/$1.val" 2>&1
    echo $? > "$tmp/$1.vrc"
}
for c in nomodel noprov runs broken; do val "$c"; done
with_deadline 30 "$BIN" --config "$tmp/nomodel.json" doctor \
    < /dev/null > "$tmp/nomodel.doc" 2>&1
with_deadline 30 "$BIN" --config "$tmp/runs.json" doctor \
    < /dev/null > "$tmp/runs.doc" 2>&1

show() { head_bytes 200 < "$tmp/$1.val" | tr '\n' ' '; }

# ---- 1-2. no model id: fail, and say exactly what doctor says --------------------
if [ "$(cat "$tmp/nomodel.vrc")" -ne 0 ] && ! grep -q '^OK' "$tmp/nomodel.val"; then
    t_ok "validate fails a config that names no model"
else
    t_fail "validate approved a config jichi will not run \
(rc=$(cat "$tmp/nomodel.vrc")): $(show nomodel)"
fi
# doctor's detail line is the one after "no model is configured"; compare text.
sentence=$(awk 'f { sub(/^[ \t]+/, ""); print; exit } /no model is configured/ { f = 1 }' \
               "$tmp/nomodel.doc")
if [ "${#sentence}" -lt 40 ]; then
    t_fail "could not read doctor's no-model sentence (got '$sentence') -- \
check 2 would be vacuous"
elif grep -qF "$sentence" "$tmp/nomodel.val"; then
    t_ok "validate prints doctor's own sentence, word for word"
else
    t_fail "validate and doctor disagree in words: doctor says '$sentence'; \
validate says: $(show nomodel)"
fi

# ---- 3. a named model with no wire dialect: the M718 refusal ---------------------
if [ "$(cat "$tmp/noprov.vrc")" -ne 0 ] && grep -q 'names no provider' "$tmp/noprov.val"; then
    t_ok "validate fails an entry that names no provider, with the refusal's sentence"
else
    t_fail "validate approved an entry jichi refuses to run \
(rc=$(cat "$tmp/noprov.vrc")): $(show noprov)"
fi

# ---- 4-5. and it stays a parse check -----------------------------------------------
if [ "$(cat "$tmp/runs.vrc")" -eq 0 ] && grep -q '^OK' "$tmp/runs.val"; then
    t_ok "a config jichi runs still validates OK"
else
    t_fail "validate refused a runnable config (rc=$(cat "$tmp/runs.vrc")): $(show runs)"
fi
# The premise of check 4 being meaningful: doctor DOES warn about that config.
if grep -q '^! ' "$tmp/runs.doc"; then
    t_ok "doctor warns about that same config -- and validate did not fail on it"
else
    t_fail "doctor raised no warning on the runnable config, so check 4 proves \
nothing about warnings: $(head_bytes 200 < "$tmp/runs.doc" | tr '\n' ' ')"
fi

# ---- 6. a malformed config still fails (the parse check itself) ------------------
if [ "$(cat "$tmp/broken.vrc")" -ne 0 ]; then
    t_ok "a malformed config still fails validate"
else
    t_fail "validate passed malformed JSON: $(show broken)"
fi

# ---- 7-9. a config that strictness.unreadableFence=refuse will not start ---------
# The operator's decision of 2026-11-28, on the principle M719 already holds: an
# OK from validate must mean jichi will RUN the configuration. Under `refuse` a
# fence key with a value jichi cannot read starts no run (exit 2), and validate
# said "OK" of that very file (measured the same day, by two parties). It fails
# now, with the refusal's own sentence -- compared with what the refused RUN
# prints, not with a copy of it, so the two cannot drift apart.
printf '%s\n' '{"lowResource":false,"models":[{"name":"a","provider":"openai","model":"some-model","apiBase":"http://127.0.0.1:9/v1"}],"pathFence":"ture","strictness":{"unreadableFence":"refuse"}}' \
    > "$tmp/refuse.json"
printf '%s\n' '{"lowResource":false,"models":[{"name":"a","provider":"openai","model":"some-model","apiBase":"http://127.0.0.1:9/v1"}],"pathFence":"ture","strictness":{"unreadableFence":"warn"}}' \
    > "$tmp/warnonly.json"
val refuse; val warnonly
with_deadline 30 "$BIN" --config "$tmp/refuse.json" -p "hello" \
    < /dev/null > "$tmp/refuse.run" 2>&1
echo $? > "$tmp/refuse.rrc"
if [ "$(cat "$tmp/refuse.rrc")" = 2 ] && grep -q 'not started' "$tmp/refuse.run"; then
    t_ok "instrument: a run on that configuration is refused (exit 2, 'not started')"
else
    t_fail "instrument: the run on a misspelt pathFence under refuse exited $(cat "$tmp/refuse.rrc"): $(head_bytes 200 < "$tmp/refuse.run" | tr '\n' ' ') -- the cells below measure nothing"
fi
# The refusal's sentence, from the run: from the key to the end of the line.
SENT=$(grep 'not started' "$tmp/refuse.run" | sed 's/^.*not started: //' | head -1)
if [ "$(cat "$tmp/refuse.vrc")" -ne 0 ] && [ -n "$SENT" ] && grep -qF "$SENT" "$tmp/refuse.val" \
   && ! grep -q '^OK' "$tmp/refuse.val"; then
    t_ok "validate fails for what refuse will not start, with the refused run's own sentence"
else
    t_fail "validate on that configuration: rc=$(cat "$tmp/refuse.vrc") [$(show refuse)] (want a failure that carries the run's sentence: $SENT)"
fi
if [ "$(cat "$tmp/warnonly.vrc")" = 0 ] && grep -q '^OK' "$tmp/warnonly.val"; then
    t_ok "CONTROL: the same misspelt value under warn still validates (the run starts, with the fence on)"
else
    t_fail "CONTROL: under warn, validate said rc=$(cat "$tmp/warnonly.vrc") [$(show warnonly)] -- a warning must not fail validate"
fi

# ---- 10-12. an entry that states no address (2026-11-28) ---------------------------
# jichi names no company's host. An entry with a dialect and no "apiBase" used to
# get that vendor's own address in silence; it has none now, and validate, the run
# and `setup` in its flag form each say so with the line to add. No request is
# made: the proxy variables point at a closed local port for the unfixed program.
printf '%s\n' '{"lowResource":false,"models":[{"name":"a","provider":"openai","model":"some-model"}]}' \
    > "$tmp/nobase.json"
(http_proxy=http://127.0.0.1:1; https_proxy=http://127.0.0.1:1; HTTPS_PROXY=http://127.0.0.1:1
 export http_proxy https_proxy HTTPS_PROXY
 val nobase
 with_deadline 30 "$BIN" --config "$tmp/nobase.json" -p "hello" < /dev/null > "$tmp/nobase.run" 2>&1
 echo $? > "$tmp/nobase.rrc")
if [ "$(cat "$tmp/nobase.vrc")" -ne 0 ] && grep -q '"apiBase"' "$tmp/nobase.val" \
   && ! grep -q '^OK' "$tmp/nobase.val"; then
    t_ok "validate fails an entry that states no apiBase, and names the key to add"
else
    t_fail "validate on an entry without apiBase: rc=$(cat "$tmp/nobase.vrc") [$(show nobase)] (want a failure that names \"apiBase\")"
fi
if [ "$(cat "$tmp/nobase.rrc")" -ne 0 ] && grep -q '"apiBase"' "$tmp/nobase.run" \
   && ! grep -q -i -E 'connect|resolve' "$tmp/nobase.run"; then
    t_ok "a run on that entry is refused with the same key named, before any request"
else
    t_fail "a run on an entry without apiBase: rc=$(cat "$tmp/nobase.rrc") [$(head_bytes 240 < "$tmp/nobase.run" | tr '\n' ' ')] (want a refusal that names \"apiBase\", and no connection attempt)"
fi
sw=$(smoke_tmp)
(cd "$sw" && unset JC_CONFIG && with_deadline 30 "$BIN" setup --non-interactive --preset generic \
    --provider openai --model some-model --config-target local < /dev/null > "$tmp/flag.out" 2>&1)
frc=$?
if [ "$frc" -ne 0 ] && grep -q -e '--api-base' "$tmp/flag.out" && [ ! -f "$sw/local/config.json" ]; then
    t_ok "setup's flag form without --api-base stops, names the flag, and writes no configuration"
else
    t_fail "setup --provider openai --model X without --api-base: rc=$frc config written=$([ -f "$sw/local/config.json" ] && echo yes || echo no) [$(head_bytes 200 < "$tmp/flag.out" | tr '\n' ' ')] (want a stop that names --api-base, and no file)"
fi

t_done
