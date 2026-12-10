#!/bin/sh
# smoke: the conversion says that it is going (the operator's decision of 2026-11-28).
#
# WHAT THIS HOLDS. `jichi-convert` and `jichi setup --import` (alias `--from`)
# translate a Continue, opencode or Claude Code configuration, permissions
# included, from formats jichi does not control. The operator retired both: one
# release with a notice, then removal (docs/DEFERRED.md, def-424 as revised).
# This is the notice. It must reach a person who runs either front end, it must
# not corrupt what a script reads from stdout, and `doctor` must stop sending a
# person with no model to the program that is going.
#
# UNIVERSE: the two front ends of the one conversion core (jichi-convert;
# setup --import and its alias --from), and doctor's "no models configured" hint.
#
# WHAT IS AND IS NOT CHECKED:
#   checked      -- the notice on stderr of each front end; that jichi-convert's
#                   stdout is still the configuration and nothing else; that
#                   both still DO the conversion (deprecated is not removed);
#                   --help; doctor's hint.
#   checked      -- that a FIRST RUN no longer offers the import to a newcomer,
#                   and that the two pages a newcomer opens first (README.md,
#                   docs/INSTALL.md) say "deprecated" where they present the
#                   converter.
#   NOT checked  -- the wording of every other page that mentions the converter.
. "$(dirname "$0")/_smoke.sh"

CONV="$SMOKE_ROOT/jichi-convert"
[ -x "$CONV" ] || t_skip "jichi-convert is not built"

t_plan 9
smoke_home
tmp=$(smoke_tmp)
JQ="$SMOKE_TOOLS/jsonq"
NOTICE='is deprecated and will be removed in a later release'
POINTER='jichi setup'

cat > "$tmp/continue.json" <<'EOF'
{
  "models": [
    {"title": "local", "provider": "openai", "model": "smoke-model",
     "apiBase": "http://127.0.0.1:1/v1"}
  ]
}
EOF

# --- 1-2: jichi-convert says so on stderr, and stdout is still the config ---------
(cd "$tmp" && "$CONV" "$tmp/continue.json" < /dev/null > "$tmp/c.out" 2> "$tmp/c.err")
rc=$?
if [ "$rc" = 0 ] && grep -q "jichi-convert $NOTICE" "$tmp/c.err" && grep -q "$POINTER" "$tmp/c.err"; then
    t_ok "jichi-convert says on stderr that it is deprecated, and names jichi setup"
else
    t_fail "jichi-convert rc=$rc; its stderr says: [$(head_bytes 240 "$tmp/c.err")] (want: jichi-convert $NOTICE ... $POINTER)"
fi
M=$("$JQ" '.models[0].model' < "$tmp/c.out" 2>/dev/null)
if [ "$M" = "smoke-model" ] && ! grep -q 'deprecated' "$tmp/c.out"; then
    t_ok "jichi-convert's stdout is still the converted configuration and nothing else"
else
    t_fail "jichi-convert's stdout: model=[${M:-unreadable}], lines naming the deprecation: $(grep -c 'deprecated' "$tmp/c.out") -- a script that reads stdout must not meet the notice"
fi

# --- 3: --help says it too -----------------------------------------------------------
if "$CONV" --help < /dev/null 2>&1 | grep -q "$NOTICE"; then
    t_ok "jichi-convert --help says it is deprecated"
else
    t_fail "jichi-convert --help does not say that the program is deprecated"
fi

# --- 4-5: setup --import and --from say so, and still import ------------------------
for flag in --import --from; do
    ws=$(smoke_tmp)
    (cd "$ws" && unset JC_CONFIG && with_deadline 30 "$BIN" setup "$flag" "$tmp/continue.json" < /dev/null) > "$tmp/s.out" 2>&1
    rc=$?
    if [ "$rc" = 0 ] && grep -q "setup --import $NOTICE" "$tmp/s.out" && grep -q "$POINTER" "$tmp/s.out" \
       && [ -f "$ws/local/config.json" ]; then
        t_ok "setup $flag says it is deprecated, names jichi setup, and still writes the configuration"
    else
        t_fail "setup $flag rc=$rc config written=$([ -f "$ws/local/config.json" ] && echo yes || echo no); it says: [$(head_bytes 240 "$tmp/s.out")] (want: setup --import $NOTICE ... $POINTER)"
    fi
done

# --- 6-7: doctor, with no model, points to what stays -------------------------------
# doctor on a configuration without a usable model already says "Run `jichi
# setup`" (the control). A second hint in the source said "run jichi-convert
# on a Continue config"; it stands in a branch that an empty model list does
# not reach (the loader always yields one entry), so the BINARY cannot be asked
# for it. The source is asked instead: no message tells a person to run the
# program that is going.
printf '{"lowResource":false,"models":[]}\n' > "$tmp/empty.json"
D=$( (cd "$tmp" && with_deadline 60 "$BIN" --config "$tmp/empty.json" doctor < /dev/null) 2>&1)
if printf '%s\n' "$D" | grep -q 'Run `jichi setup`' && ! printf '%s\n' "$D" | grep -q 'jichi-convert'; then
    t_ok "doctor on a configuration without a model names jichi setup, and not jichi-convert (the control)"
else
    t_fail "doctor on a configuration without a model: $(printf '%s\n' "$D" | grep -i -E 'setup|convert' | head -2 | tr '\n' '|') (want: Run \`jichi setup\`, and no jichi-convert)"
fi
SENDS=$(grep -n 'run jichi-convert' "$SMOKE_ROOT/src/main.c" 2>/dev/null)
if [ ! -r "$SMOKE_ROOT/src/main.c" ]; then
    t_fail "src/main.c is not readable from this driver -- the check measured nothing"
elif [ -z "$SENDS" ]; then
    t_ok "no message in the agent's source tells a person to run jichi-convert"
else
    t_fail "the agent's source still sends a person to jichi-convert: $SENDS"
fi

# --- 8: a first run does not offer what is going -------------------------------------
# With no configuration at all, jichi prints three commands to start from. One
# of them was `jichi setup --import <f>`: the first thing a newcomer read
# offered the front end that is deprecated.
fh=$(smoke_tmp); fw=$(smoke_tmp)
F=$( (cd "$fw" && unset JC_CONFIG && with_deadline 30 env HOME="$fh" "$BIN" -p "hello" < /dev/null) 2>&1)
if printf '%s\n' "$F" | grep -q 'No model is configured' && printf '%s\n' "$F" | grep -q 'jichi setup ' \
   && ! printf '%s\n' "$F" | grep -q -e '--import'; then
    t_ok "a first run with no configuration names jichi setup and jichi doctor, and does not offer the import"
else
    t_fail "a first run with no configuration says: [$(printf '%s\n' "$F" | grep -e 'No model is configured' -e 'setup' -e '--import' | head -4 | tr '\n' '|')] (want the 'No model is configured' text with jichi setup, and no --import)"
fi

# --- 9: the two pages a newcomer opens first say so ----------------------------------
R1=$(grep -c -i 'deprecated' "$SMOKE_ROOT/README.md" 2>/dev/null)
I1=$(grep 'jichi-convert' "$SMOKE_ROOT/docs/INSTALL.md" 2>/dev/null | grep -c -i 'deprecated')
if [ ! -r "$SMOKE_ROOT/README.md" ] || [ ! -r "$SMOKE_ROOT/docs/INSTALL.md" ]; then
    t_fail "README.md or docs/INSTALL.md is not readable from this driver -- the check measured nothing"
elif grep 'jichi-convert' "$SMOKE_ROOT/README.md" | grep -q -i 'deprecated' && [ "$I1" -ge 1 ]; then
    t_ok "README.md and docs/INSTALL.md say deprecated on a line that presents jichi-convert"
else
    t_fail "README.md has $R1 line(s) with 'deprecated' and docs/INSTALL.md has $I1 on its jichi-convert lines -- a newcomer reads these two first and is not told"
fi

t_done
