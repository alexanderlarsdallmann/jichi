#!/bin/sh
# smoke: an empty (0-byte) config file is named as empty, not as malformed
# (card [115]).
#
# THE DEFECT. config_parse_file said "malformed config JSON: <path>" for a 0-byte
# file (measured in SV:1126 on the pinned binary 0e301f54:
# `[jichi error] malformed config JSON: <home>/.jichi`). An empty file holds no
# JSON to be malformed, so the message sent the reader hunting for a syntax error
# that was not there. The operator decided in SV:1128 that the refusal and the
# exit code STAY -- an empty global config keeps refusing and does not count as
# absent -- and that only the message changes: "config file is empty (0 bytes):
# <path> -- write {} or remove it". The M1114-b pattern: each shape its true text.
#
#   1  the global ~/.jichi, 0 bytes: still refused ("could not load configuration",
#      rc 1, as before the fix)
#   2  ... named as empty, with its path, and not as malformed
#   3  an explicit --config, 0 bytes: refused, named as empty, not as malformed
#   4  neighbour: a malformed file with bytes still says "malformed config JSON"
#   5  neighbour: a file of one newline is not 0 bytes, so it is still "malformed"
# NOT CHECKED -- the project config (local/config.json). It is read by the same
#   function, config_parse_file, but no cell here drives it.
. "$(dirname "$0")/_smoke.sh"

t_plan 5
smoke_home

# smoke_home pins $JC_CONFIG at a null config, which takes the explicit-path
# branch and never reads ~/.jichi. Cells 1 and 2 are about the GLOBAL path, so
# unset it, and run from a scratch cwd so no project config can answer instead
# (the config_dir.sh arrangement).
unset JC_CONFIG
ws=$(smoke_tmp)
out=$(smoke_tmp)

# ---- 1 and 2: the global ~/.jichi is a 0-byte file
rm -rf "$HOME/.jichi"
: > "$HOME/.jichi"
(cd "$ws" && "$BIN" doctor < /dev/null) > "$out/g.out" 2> "$out/g.err"; g_rc=$?
# doctor can exit 1 for other reasons (an unreachable server, config_dir.sh's
# note), so the refusal is the caller's own line, with the rc beside it.
if [ "$g_rc" -eq 1 ] && grep -q "could not load configuration" "$out/g.err"; then
    t_ok "an empty global config is still refused, with rc 1 as before the fix"
else
    t_fail "an empty global config was not refused (rc=$g_rc): $(tr '\n' ' ' < "$out/g.err") -- SV:1128 keeps the refusal"
fi
if grep -q "config file is empty (0 bytes): $HOME/.jichi" "$out/g.err" \
   && ! grep -q 'malformed config JSON' "$out/g.err"; then
    t_ok "the empty global config is named as empty, with its path, not as malformed"
else
    t_fail "the empty global config is not named as empty: $(tr '\n' ' ' < "$out/g.err")"
fi
rm -f "$HOME/.jichi"

# ---- 3: an explicit --config that is a 0-byte file
: > "$out/empty.json"
(cd "$ws" && "$BIN" --config "$out/empty.json" doctor < /dev/null) \
    > "$out/e.out" 2> "$out/e.err"; e_rc=$?
if [ "$e_rc" -eq 1 ] \
   && grep -q "config file is empty (0 bytes): $out/empty.json" "$out/e.err" \
   && ! grep -q 'malformed config JSON' "$out/e.err"; then
    t_ok "an empty --config file is refused and named as empty (rc=$e_rc)"
else
    t_fail "an empty --config file: rc=$e_rc, stderr: $(tr '\n' ' ' < "$out/e.err")"
fi

# ---- 4: neighbour -- a file with bytes that do not parse keeps its message
printf '%s\n' '{"lowResource": false, "models": [' > "$out/bad.json"
(cd "$ws" && "$BIN" --config "$out/bad.json" doctor < /dev/null) \
    > "$out/b.out" 2> "$out/b.err"; b_rc=$?
if [ "$b_rc" -eq 1 ] && grep -q "malformed config JSON: $out/bad.json" "$out/b.err" \
   && ! grep -q 'config file is empty' "$out/b.err"; then
    t_ok "neighbour: a malformed config with bytes still says malformed (rc=$b_rc)"
else
    t_fail "neighbour: the malformed config: rc=$b_rc, stderr: $(tr '\n' ' ' < "$out/b.err")"
fi

# ---- 5: neighbour -- one newline is one byte, so it is not "empty"
printf '\n' > "$out/nl.json"
(cd "$ws" && "$BIN" --config "$out/nl.json" doctor < /dev/null) \
    > "$out/n.out" 2> "$out/n.err"; n_rc=$?
if [ "$n_rc" -eq 1 ] && grep -q "malformed config JSON: $out/nl.json" "$out/n.err" \
   && ! grep -q 'config file is empty' "$out/n.err"; then
    t_ok "neighbour: a one-newline config is 1 byte, not empty, and still says malformed (rc=$n_rc)"
else
    t_fail "neighbour: the one-newline config: rc=$n_rc, stderr: $(tr '\n' ' ' < "$out/n.err")"
fi

t_done
