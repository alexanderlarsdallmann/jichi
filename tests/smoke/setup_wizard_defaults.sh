#!/bin/sh
# smoke: the setup wizard recommends no vendor, no model and no key (F39, F40, F41).
#
# THE DEFECT, three times the same shape. The wizard says "Press Enter at any
# question to take the default", so every default is a recommendation.
#   F39  "Model provider:" had a company as its default. Enter chose a priced
#        vendor and the wizard then asked that vendor's server for its models.
#        jichi chooses no provider (docs/CONFIG_TUTORIAL.md section 0a).
#   F40  the list of models an endpoint serves had the default "entry 2". On the
#        machine where this was measured, entry 2 was an embedding model.
#   F41  for an endpoint on this machine the wizard still asked for the key's
#        variable, default JICHI_API_KEY, and wrote "apiKeyEnv". With the
#        variable set, every request to the local server carried the key.
# Measured on 2026-11-28 by walking the wizard in a fresh home directory; the
# operator's decision the same day: no default at the first two, no key for a
# local endpoint.
#
# UNIVERSE: the interactive wizard under a pty, twice: once with an endpoint on
# this machine (the mock server, which answers the model listing), once with an
# endpoint that is not (an address of the documentation range; nothing listens).
#
# WHAT IS AND IS NOT CHECKED:
#   checked      -- Enter at "Model provider:" chooses nothing and the question
#                   is asked again; no request names a vendor's host; Enter at
#                   the model list chooses nothing; the local walk writes no
#                   "apiKeyEnv" and says why; the non-local walk still asks for
#                   the variable and writes it (the control).
#   checked      -- (A) the first model question asks for the PROTOCOL the
#                   endpoint speaks and offers two, no company; the address has
#                   no default and its examples are local servers.
#   NOT checked  -- the role questions, whose defaults are presets and not
#                   vendors; the flag form, which never had these defaults.
#
# NO REQUEST LEAVES THIS MACHINE. Before the fix, Enter at the provider question
# made the wizard contact a vendor's host. The walk runs with every proxy
# variable libcurl reads (http_proxy, https_proxy, HTTPS_PROXY) at a closed local
# port, and no_proxy for this machine alone, so that request fails here on the
# unfixed program too, and so does the listing at the documentation address the
# second walk types. (Until 2026-11-28 http_proxy was open: that address is
# http, and one connection attempt went to 192.0.2.1 by the host's route --
# measured by the drive's supervisor; vendor_host_lint check 5 holds it.) The
# check is on what the wizard PRINTS.
. "$(dirname "$0")/_smoke.sh"

[ -x "$SMOKE_TOOLS/ptydrive" ] || t_skip "no pty driver on this platform"

t_plan 10
smoke_home
tmp=$(smoke_tmp)
JQ="$SMOKE_TOOLS/jsonq"

# The listing: two models, a chat model first, an embedding model second.
cat > "$tmp/list.mm" <<'EOF'
wire openai
rule
  status 200
  body {"data":[{"id":"alpha-chat"},{"id":"beta-embed"}]}
EOF
mm_start_unbounded "$tmp/list.mm" "$tmp/cap"

# walk NAME -- run the wizard under the pty with $tmp/NAME.pd in a fresh project
walk() {
    WS=$(smoke_tmp)
    (cd "$WS" && unset JC_CONFIG JICHI_API_KEY ANTHROPIC_API_KEY OPENAI_API_KEY \
        && with_deadline 150 env http_proxy=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 \
           no_proxy=127.0.0.1,localhost NO_PROXY=127.0.0.1,localhost \
           "$SMOKE_TOOLS/ptydrive" --deadline 140 --cols 110 --log "$tmp/$1.log" "$tmp/$1.pd" -- \
           "$BIN" --no-lite setup > /dev/null 2>&1)
    tr -d '\r' < "$tmp/$1.log" > "$tmp/$1.txt" 2>/dev/null
}
roles() {  # the four role questions, each with its default
    for q in "What are you working on" "walking into" "running on" "How are you working"; do
        printf 'expect "%s" 30\ndelay 400\nsend "\\r"\n' "$q"
    done
}
tail_enters() {  # the remaining questions, each with its default, then the end
    _n=0
    while [ "$_n" -lt 12 ]; do printf 'delay 700\nsend "\\r"\n'; _n=$((_n + 1)); done
    printf 'waitexit 40\n'
}

# --- the local walk -----------------------------------------------------------------
{
    roles
    printf 'expect "Which protocol does your endpoint speak" 30\ndelay 500\nsend "\\r"\ndelay 1500\nsend "1\\r"\n'
    printf 'expect "apiBase:" 30\ndelay 400\nsend "http://127.0.0.1:%s/v1\\r"\n' "$MM_PORT"
    printf 'expect "Models this endpoint serves" 30\ndelay 500\nsend "\\r"\ndelay 1500\nsend "1\\r"\n'
    tail_enters
} > "$tmp/local.pd"
walk local
mm_stop
CFG=$WS/local/config.json
sed -n '/Which protocol does your endpoint speak/,/choice/p' "$tmp/local.txt" > "$tmp/local.txt.menu" 2>/dev/null

# 1: the instrument
if grep -q 'Which protocol does your endpoint speak' "$tmp/local.txt" && grep -q 'Models this endpoint serves' "$tmp/local.txt" \
   && [ -f "$CFG" ]; then
    t_ok "instrument: the walk reached the provider question and the model list, and the wizard wrote a configuration"
else
    t_fail "instrument: protocol question=$(grep -c 'Which protocol' "$tmp/local.txt") model list=$(grep -c 'Models this endpoint serves' "$tmp/local.txt") config written=$([ -f "$CFG" ] && echo yes || echo no) -- the cells below measure nothing: $(tail -3 "$tmp/local.txt" | tr '\n' '|' | head_bytes 240)"
fi
# 2: F39, Enter chooses no vendor
if ! grep -q -i 'anthropic\.com' "$tmp/local.txt" && grep -q 'no default here' "$tmp/local.txt"; then
    t_ok "F39: Enter at the provider question chooses nothing; the wizard says there is no default and asks again"
else
    t_fail "F39: after Enter at \"Model provider:\" the wizard printed: [$(grep -i -E 'Asking|anthropic|no default' "$tmp/local.txt" | head -3 | tr '\n' '|')] (want: no vendor's host, and the words 'no default here')"
fi
# 3: and the choice that was then typed is the one in the file
P=$("$JQ" '.models[0].provider' < "$CFG" 2>/dev/null); B=$("$JQ" '.models[0].apiBase' < "$CFG" 2>/dev/null)
if [ "$P" = "openai" ] && [ "$B" = "http://127.0.0.1:$MM_PORT/v1" ]; then
    t_ok "the provider typed after the re-ask is the one written (the OpenAI-compatible endpoint, the address given)"
else
    t_fail "the configuration has provider=[${P:-none}] apiBase=[${B:-none}] (want openai and the mock's address)"
fi
# 4: F40, Enter at the model list chooses nothing
M=$("$JQ" '.models[0].model' < "$CFG" 2>/dev/null)
NREASK=$(grep -c 'no default here' "$tmp/local.txt")
if [ "$M" = "alpha-chat" ] && [ "$NREASK" -ge 2 ]; then
    t_ok "F40: Enter at the model list chooses nothing; the model typed afterwards (the first) is the one written"
else
    t_fail "F40: the configuration's model is [${M:-none}] and the wizard said 'no default here' $NREASK time(s) (want alpha-chat and 2) -- Enter took the list's second entry, the embedding model"
fi
# 5: F41, no key for an endpoint on this machine
KL=$("$JQ" '.models[0].apiKeyEnv' < "$CFG" 2>/dev/null)
if [ -z "$KL" -o "$KL" = "null" ] && grep -q 'usually needs no key' "$tmp/local.txt"; then
    t_ok "F41: for an endpoint on this machine Enter means no key: no apiKeyEnv is written, and the wizard says why"
else
    t_fail "F41: the model entry's apiKeyEnv: [$KL]; the wizard's words on a local key: [$(grep -i 'no key' "$tmp/local.txt" | head -1)] (want none written, and 'usually needs no key')"
fi

# 9-10: A (the operator's decision of 2026-11-28): the wizard asks which PROTOCOL
# the endpoint speaks, names no company as a choice, and the address is always
# typed -- there is no address behind Enter, and the examples it shows are
# servers on your own machine.
if grep -q 'Which protocol does your endpoint speak' "$tmp/local.txt" \
   && grep -q 'OpenAI-compatible' "$tmp/local.txt" && grep -q 'Anthropic Messages' "$tmp/local.txt" \
   && ! grep -q -E '^ +3\) ' "$tmp/local.txt.menu"; then
    t_ok "A: the wizard asks for the protocol (two choices), not for a company"
else
    t_fail "A: the first model question reads: [$(grep -A4 -E 'Model provider|Which protocol' "$tmp/local.txt" | head -5 | tr '\n' '|' | head_bytes 260)] (want 'Which protocol does your endpoint speak', OpenAI-compatible and Anthropic Messages, and no third choice)"
fi
if grep -q 'localhost:1234' "$tmp/local.txt" && grep -q 'localhost:11434' "$tmp/local.txt" \
   && ! grep -q -E 'apiBase *\[http' "$tmp/local.txt"; then
    t_ok "A: the address has no default behind Enter, and the examples shown are local servers"
else
    t_fail "A: the address question: [$(grep -E 'apiBase URL|apiBase:' "$tmp/local.txt" | head -1 | head_bytes 160)]; examples of local servers shown: $(grep -c -E 'localhost:(1234|8080|11434)' "$tmp/local.txt") (want no [default], and the local servers' addresses as examples)"
fi

# --- the non-local walk (the control) -----------------------------------------------
# 192.0.2.1 is of the documentation range: nothing answers, the listing fails
# soft and the wizard asks for the model id.
{
    roles
    printf 'expect "Which protocol does your endpoint speak" 30\ndelay 500\nsend "1\\r"\n'
    printf 'expect "apiBase:" 30\ndelay 400\nsend "http://192.0.2.1:9/v1\\r"\n'
    printf 'expect "model id" 40\ndelay 400\nsend "far-model\\r"\n'
    printf 'expect "name of the env var holding your API key" 30\ndelay 400\nsend "\\r"\n'
    printf 'expect "store the key there now" 30\ndelay 400\nsend "n\\r"\n'
    tail_enters
} > "$tmp/far.pd"
walk far
CFG=$WS/local/config.json
if grep -q 'name of the env var holding your API key' "$tmp/far.txt" && [ -f "$CFG" ]; then
    t_ok "instrument: the non-local walk was asked for the key's variable and wrote a configuration"
else
    t_fail "instrument: key question=$(grep -c 'name of the env var' "$tmp/far.txt") config written=$([ -f "$CFG" ] && echo yes || echo no): $(tail -3 "$tmp/far.txt" | tr '\n' '|' | head_bytes 240)"
fi
K=$("$JQ" '.models[0].apiKeyEnv' < "$CFG" 2>/dev/null)
if [ "$K" = "JICHI_API_KEY" ]; then
    t_ok "CONTROL: an endpoint that is not on this machine still gets the key's variable, with its default"
else
    t_fail "CONTROL: a non-local endpoint's apiKeyEnv is [${K:-none}] (want JICHI_API_KEY) -- the fix must not drop the key question everywhere"
fi
if ! grep -q 'usually needs no key' "$tmp/far.txt"; then
    t_ok "CONTROL: the words about a local server are not shown for an endpoint elsewhere"
else
    t_fail "CONTROL: the wizard called a non-local endpoint local"
fi

t_done
