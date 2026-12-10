#!/bin/sh
# smoke lint: a test driver names no vendor's host, and makes jichi name none.
#
# THE RULE (the operator, 2026-11-28): "A test driver is not to name a vendor's
# host. And jichi has to strive for being vendor-neutral, and guide self-learners
# to use local models (via lmstudio, llama, or other options), or a api gateway
# (with support for various vendors)."
#
# WHAT IT ENDED. Until that day a driver of this tier answered `2` at the setup
# wizard's provider menu. It never wrote a host: the wizard supplied the vendor's
# address by itself and asked that server for its models. A closed proxy kept
# the request on the machine (M881), so nothing left it; but the tier was
# rehearsing "choose a company" on every run. A search for host names alone
# does not see such a driver, which is why this lint has two halves.
#
# UNIVERSE: every tests/smoke/*.sh except this file (which has to spell the
# names it looks for), and every file under tests/e2e/. NOT tests/*.c: the unit
# tests exercise `doctor`'s warning for a key that is named for one vendor and
# sent to another host, and that test needs the host names it protects.
#
# WHAT IS AND IS NOT CHECKED:
#   checked 1  -- the universe is the one meant: the files this lint reads are
#                 the files `ls` shows, counted two ways.
#   checked 2  -- no file of the universe holds a vendor's host name (the list
#                 below), in a command or in a comment.
#   checked 3  -- the drivers that walk the interactive wizard are exactly the
#                 known ones (a new walk meets this lint), and every address a
#                 walk TYPES is on this machine or of the documentation ranges
#                 of RFC 5737, where nothing listens.
#   checked 4  -- each walk types at least as many addresses as it answers the
#                 protocol question (the wizard has no address behind Enter, so
#                 a walk that types none is not walking the wizard this lint
#                 knows).
#   checked 6  -- a walk that types an address which is NOT on this machine
#                 closes all three proxy variables libcurl reads (http_proxy,
#                 https_proxy, HTTPS_PROXY) at a local port. A documentation
#                 address is typed so that the wizard treats the endpoint as
#                 "not local"; nothing answers there, but the connection
#                 attempt LEAVES the machine unless the proxy for that scheme
#                 is closed. Found by the drive's supervisor on 2026-11-28 with
#                 a connect() logger: one walk closed the two https variables
#                 and typed an http address, and one SYN went to 192.0.2.1.
#   checked 5  -- the instrument: a planted driver with a vendor's host, and a
#                 planted walk that types a host elsewhere, are both reported,
#                 and a clean one is not.
#   MEASURED, 2026-11-28, by the drive's supervisor with a connect() logger in
#   every process of the driver (supervisor/0100): of the drivers that name a
#   host off this machine somewhere in their text, these make NO connection
#   off it: feed_redirect_guard, harness_land, harness_mirror_push,
#   harness_page, libcurl_capability, setup_key_env, telemetry_fail_class,
#   resolve_stall_connect, and (after its fix) setup_wizard_defaults.
#   transport_posture did (three, to private addresses) and is in OUTSIDE below.
#   no_house_key did (one, to a vendor's host that jichi supplied by itself);
#   jichi supplies none now. NOT MEASURABLE on that host, because user
#   namespaces are refused there: fetch_ssrf_reuse, resolve_timeout_connect.
#   The logger does not see a name lookup inside the C library.
#   NOT checked -- the flag form (`setup --provider ... --api-base ...`): since
#                 the compiled-in addresses went, it cannot run without an
#                 address, and check 2 reads the address it is given.
#   NOT checked -- a host that is no vendor's and not local (a made-up name in
#                 `.invalid` or `.example`, the institution's gateway in a
#                 comment). The rule is about vendors.
. "$(dirname "$0")/_smoke.sh"

t_plan 6
tmp=$(smoke_tmp)
SELF=vendor_host_lint.sh
# priced_model_lint.sh looks for vendor endpoints in jichi's SOURCE and so holds
# their names as a pattern, as this lint does. It runs no jichi with them.
OTHER_LINT=priced_model_lint.sh
# Drivers MEASURED (2026-11-28, a connect() logger on the drive's host, every
# process of the driver) to make jichi attempt a connection off the machine
# although they type no address in a wizard: their configs name private
# addresses on purpose. They close the proxy variables too (check 5).
OUTSIDE="transport_posture.sh"
# The hosts of companies that sell model access. A new one is added here.
VENDORS='api\.openai\.com|api\.anthropic\.com|generativelanguage\.googleapis\.com|api\.mistral\.ai|openrouter\.ai|api\.cohere\.(ai|com)|api\.groq\.com|api\.together\.xyz|api\.deepseek\.com|api\.x\.ai|bedrock[a-z0-9.-]*\.amazonaws\.com|openai\.azure\.com'
# An address a walk may type: this machine, or a documentation range.
LOCAL='^https?://(127\.[0-9]+\.[0-9]+\.[0-9]+|localhost|\[::1\]|192\.0\.2\.[0-9]+|198\.51\.100\.[0-9]+|203\.0\.113\.[0-9]+)([:/]|$)'
WALK='Which protocol does your endpoint speak'

# files -> the universe, one path per line
files() {
    for _f in "$SMOKE_ROOT"/tests/smoke/*.sh "$SMOKE_ROOT"/tests/e2e/*; do
        [ -f "$_f" ] || continue
        [ "$(basename "$_f")" = "$SELF" ] && continue
        [ "$(basename "$_f")" = "$OTHER_LINT" ] && continue
        printf '%s\n' "$_f"
    done
}
# vendor_hits FILE... -> "file:line:text" for every vendor host. A name written
# as a PATTERN has its dots escaped (`api\.vendor\.com` inside a grep), and a
# search for the plain name does not match that: one driver named a vendor's
# host only so, and made jichi connect to it (found 2026-11-28). So the escape
# is taken off before the comparison.
vendor_hits() {
    for _vf in "$@"; do
        [ -f "$_vf" ] || continue
        sed 's/\\\././g' "$_vf" | grep -n -E "$VENDORS" 2>/dev/null | sed "s|^|$_vf:|"
    done
}
# typed_addresses FILE -> every http(s) address a pty walk sends, one per line
typed_addresses() {
    grep -E 'send .*https?://' "$1" 2>/dev/null \
        | grep -o -E 'https?://[A-Za-z0-9._:%$\[-]+(\]?)' | sed 's/[\\"]*$//'
}
# bad_addresses FILE -> the typed addresses that are neither local nor documentation
bad_addresses() { typed_addresses "$1" | grep -v -E "$LOCAL"; }

# --- 1: the universe ----------------------------------------------------------
files > "$tmp/universe"
N=$(grep -c . "$tmp/universe")
N2=$(( $(find "$SMOKE_ROOT/tests/smoke" -maxdepth 1 -name '*.sh' -type f | grep -c .) - 2 \
      + $(find "$SMOKE_ROOT/tests/e2e" -maxdepth 1 -type f 2>/dev/null | grep -c .) ))
if [ "$N" -ge 500 ] && [ "$N" = "$N2" ]; then
    t_ok "the universe: $N driver files, counted two ways (the smoke tier without this lint and the lint of the source, and tests/e2e)"
else
    t_fail "the universe is not the one meant: this lint reads $N files, find counts $N2 (want the same number, at least 500) -- a broken list reports a clean universe"
fi

# --- 2: no vendor's host in any of them --------------------------------------
# shellcheck disable=SC2046
HITS=$(vendor_hits $(cat "$tmp/universe") | sed "s|^$SMOKE_ROOT/||")
if [ -z "$HITS" ]; then
    t_ok "no driver names a vendor's host"
else
    t_fail "a test driver names a vendor's host (the operator, 2026-11-28: it is not to). Use a mock on this machine or an address of 192.0.2.0/24; in a comment, say 'a vendor's host':
$(printf '%s\n' "$HITS" | cut -c1-160 | head -12)"
fi

# --- 3: the wizard's walks, by name, and what they type ----------------------
WALKS=$(grep -l "$WALK" $(cat "$tmp/universe") 2>/dev/null | sed "s|^$SMOKE_ROOT/tests/smoke/||" | sort | tr '\n' ' ')
WANT="setup_context_length.sh setup_keyfile.sh setup_wizard_defaults.sh "
BAD=""
for _w in $WALKS; do
    _b=$(bad_addresses "$SMOKE_ROOT/tests/smoke/$_w" | tr '\n' ' ')
    [ -z "$_b" ] || BAD="$BAD $_w:[$_b]"
done
if [ "$WALKS" != "$WANT" ]; then
    t_fail "the drivers that walk the setup wizard changed.
 expected: $WANT
 found:    $WALKS
 A new walk must type an address on this machine or of a documentation range
 (192.0.2.0/24); then name it here."
elif [ -n "$BAD" ]; then
    t_fail "a walk of the setup wizard types an address that is neither on this machine nor of a documentation range:$BAD"
else
    t_ok "the three walks of the setup wizard type addresses on this machine or of a documentation range only"
fi

# --- 4: each walk types an address for each protocol answer -------------------
SHORT=""
for _w in $WALKS; do
    _a=$(typed_addresses "$SMOKE_ROOT/tests/smoke/$_w" | grep -c .)
    # a driver also NAMES the question in comments and assertions, so the
    # question is counted where it is expected: on `expect` lines only
    _q=$(grep "$WALK" "$SMOKE_ROOT/tests/smoke/$_w" | grep -c 'expect')
    [ "$_a" -ge "$_q" ] && [ "$_q" -ge 1 ] || SHORT="$SHORT $_w(expects=$_q,addresses=$_a)"
done
if [ -z "$SHORT" ]; then
    t_ok "every walk types at least one address for each time it answers the protocol question"
else
    t_fail "a walk answers the protocol question more often than it types an address:$SHORT -- the wizard has no address behind Enter, so either the extraction is broken or the walk is not the one this lint knows"
fi

# --- 6: a walk to an address elsewhere closes every proxy variable -------------
# closed_proxies FILE -> the proxy variables FILE sets to a loopback port, sorted
closed_proxies() {
    for _v in http_proxy https_proxy HTTPS_PROXY; do
        # set directly, or to another variable that is (the `X=$https_proxy` form)
        if grep -q -E "(^|[ ;])$_v=http://127\.0\.0\.1:[0-9]+" "$1" 2>/dev/null \
           || { grep -q -E "(^|[ ;])$_v=\\\$(https?_proxy|HTTPS_PROXY)" "$1" 2>/dev/null \
                && grep -q -E '(^|[ ;])(http_proxy|https_proxy|HTTPS_PROXY)=http://127\.0\.0\.1:[0-9]+' "$1" 2>/dev/null; }; then
            printf '%s ' "$_v"
        fi
    done
}
OPEN=""
NFAR=0
for _w in $WALKS $OUTSIDE; do
    [ -f "$SMOKE_ROOT/tests/smoke/$_w" ] || { OPEN="$OPEN $_w(no such driver)"; continue; }
    case " $OUTSIDE " in
        *" $_w "*) _far=1 ;;
        *) _far=$(typed_addresses "$SMOKE_ROOT/tests/smoke/$_w" | grep -v -E '^https?://(127\.|localhost|\[::1\])' | grep -c .) ;;
    esac
    [ "$_far" -gt 0 ] || continue
    NFAR=$((NFAR + 1))
    _cp=$(closed_proxies "$SMOKE_ROOT/tests/smoke/$_w")
    [ "$_cp" = "http_proxy https_proxy HTTPS_PROXY " ] || OPEN="$OPEN $_w(closes: ${_cp:-none})"
done
if [ "$NFAR" -lt 3 ]; then
    t_fail "only $NFAR driver(s) were found that reach off this machine (want at least 3: two wizard walks and the measured one) -- the extraction is broken, and a broken extraction reports a clean universe"
elif [ -z "$OPEN" ]; then
    t_ok "the $NFAR drivers that reach off this machine (a walk that types such an address, or measured) close http_proxy, https_proxy and HTTPS_PROXY at a local port"
else
    t_fail "a walk types an address that is not on this machine and leaves a proxy variable open, so the connection attempt leaves the machine by the host's route:$OPEN (want http_proxy, https_proxy and HTTPS_PROXY each set to http://127.0.0.1:<a closed port>)"
fi

# --- 5: the instrument ---------------------------------------------------------
# The planted names are put together here, so that this file holds no vendor
# host outside the list above.
_h="api.open"; _h="${_h}ai.com"
printf '#!/bin/sh\n# a planted driver\ncurl -s https://%s/v1/models\n' "$_h" > "$tmp/planted_host.sh"
printf '#!/bin/sh\nprintf '"'"'expect "%s" 30\\nsend "1\\\\r"\\nexpect "apiBase:" 30\\nsend "https://gateway.somewhere.example/v1\\\\r"\\n'"'"'\n' "$WALK" > "$tmp/planted_walk.sh"
printf '#!/bin/sh\nprintf '"'"'expect "%s" 30\\nsend "1\\\\r"\\nexpect "apiBase:" 30\\nsend "http://127.0.0.1:1234/v1\\\\r"\\n'"'"'\n' "$WALK" > "$tmp/clean_walk.sh"
P1=$(vendor_hits "$tmp/planted_host.sh" | grep -c .)
P2=$(bad_addresses "$tmp/planted_walk.sh" | grep -c .)
P3=$(bad_addresses "$tmp/clean_walk.sh" | grep -c .)
P4=$(vendor_hits "$tmp/clean_walk.sh" | grep -c .)
P5=$(typed_addresses "$tmp/clean_walk.sh" | grep -c .)
if [ "$P1" = 1 ] && [ "$P2" = 1 ] && [ "$P3" = 0 ] && [ "$P4" = 0 ] && [ "$P5" = 1 ]; then
    t_ok "the instrument: a planted vendor host and a planted walk to a host elsewhere are both reported, and a clean walk is read (1 address) and spared"
else
    t_fail "the instrument does not fire as it should: planted host hits=$P1 (want 1), planted walk's bad addresses=$P2 (want 1), clean walk's bad addresses=$P3 (want 0), clean walk's vendor hits=$P4 (want 0), clean walk's addresses read=$P5 (want 1)"
fi

t_done
