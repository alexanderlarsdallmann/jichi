#!/bin/sh
# smoke lint: scripts/leakcheck.sh recognises a sanitizer's REPORT, not a sentence
# that names one (the review of 2026-11-24, P73; supervisor/0051).
#
# WHY THIS EXISTS. The leak stage of `make ci` runs every harness driver under the
# sanitizers and searched both of its output streams for three bare phrases. A
# driver that DESCRIBES a sanitizer report in a passing check's text then failed
# the stage by its own words: harness_checkin_san's check 3 quoted the signature
# it was proving absent, and the gate went red on a tree with no defect (the fourth
# red of batch H13). The driver's text was reworded. The script still matched
# prose, and the next driver that explains what it checks would trip it again.
#
# A sanitizer's own line has a form that prose does not:
#   AddressSanitizer and LeakSanitizer   ==<process id>==ERROR: <Name>Sanitizer: ...
#   UndefinedBehaviorSanitizer           <file>:<line>:<column>: runtime error: ...
#
# UNIVERSE -- scripts/leakcheck.sh.
#   1  the script holds the signature in ONE place (SAN_RE) and every search for
#      a report uses it; no bare phrase is searched for outside it
#   2  SAN_RE, taken from the script, matches three REAL report lines, each
#      recorded from a run on 2026-11-27 (an address error, a leak, an undefined
#      behaviour report). Each line is tried alone.
#   3  SAN_RE does not match five sentences that name a report without being one,
#      among them the kind that turned the gate red. Each is tried alone.
# The fixtures are put together from parts below, so that this file's own text
# holds no line a search for a report could take for one.
# NOT CHECKED -- that leakcheck.sh runs the drivers (its own floors do that), nor
# a sanitizer whose reports have another form.
# Compiles nothing and runs no jichi (hence *_lint.sh).
. "$(dirname "$0")/_smoke.sh"

t_plan 3
tmp=$(smoke_tmp)
LC="$SMOKE_ROOT/scripts/leakcheck.sh"
G=/usr/bin/grep
[ -x "$G" ] || G=grep

E="ERR""OR: "
A="Address""Sanitizer"
L="Leak""Sanitizer"
R="runtime ""error"

# --- 1: one definition, used everywhere --------------------------------------------
defs=$("$G" -c "^SAN_RE=" "$LC")
uses=$(sed 's/^[[:space:]]*#.*//' "$LC" | "$G" -c 'grep [^|]*"\$SAN_RE"')
bare=$(sed 's/^[[:space:]]*#.*//' "$LC" | "$G" -v '^SAN_RE=' | "$G" -c -E "grep [^|]*\"[^\"]*(${E}|${R})")
if [ "$defs" -eq 1 ] && [ "$uses" -ge 3 ] && [ "$bare" -eq 0 ]; then
    t_ok "leakcheck.sh defines the report signature once and searches with it at $uses places; no bare phrase is searched for"
else
    t_fail "leakcheck.sh: SAN_RE defined $defs time(s) (want 1), used by $uses search(es) (want >= 3: the jichi loop, and the harness loop's test and its excerpt), and $bare search(es) still look for a bare phrase (want 0). A bare phrase matches a driver's sentence ABOUT a report."
fi

# --- the signature, as the script has it ----------------------------------------------
re=$(sed -n "s/^SAN_RE='\(.*\)'\$/\1/p" "$LC" | head -1)

hit() { # hit LINE -> 0 when the script's signature matches it
    [ -n "$re" ] && printf '%s\n' "$1" | "$G" -qE "$re"
}

# --- 2: three real reports ---------------------------------------------------------------
miss=""
hit "==1647646==${E}${A}: stack-buffer-overflow on address 0x71b8bef932b0 at pc 0x5f0a" || miss="$miss address"
hit "==2111396==${E}${L}: detected memory leaks" || miss="$miss leak"
hit "kv.c:26:13: ${R}: index 16 out of bounds for type 'char [16]'" || miss="$miss undefined-behaviour"
hit "not ok 4 - the child aborted: ==2111396==${E}${L}: detected memory leaks" || miss="$miss leak-quoted-in-a-failure"
if [ -n "$re" ] && [ -z "$miss" ]; then
    t_ok "the signature matches a real address report, a real leak report, a real undefined-behaviour report, and a leak report quoted inside a failing check's line"
else
    t_fail "the signature does not match:${miss:- (no SAN_RE found in the script)}. Each of these is a real report line; a stage that cannot see one is green over a defect."
fi

# --- 3: five sentences that are not reports ------------------------------------------------
false_hits=""
hit "ok 3 - the report holds no ${E}${L} and no ${E}${A} line" && false_hits="$false_hits a-passing-description"
hit "ok 5 - no ${R} was printed by the child" && false_hits="$false_hits a-phrase-in-a-description"
hit "# a sanitizer report (a LEAK, an ASan ERROR, or a UBSan ${R}) fails the stage" && false_hits="$false_hits a-comment"
hit "this is not a ${R}: the command returned a value" && false_hits="$false_hits prose-with-a-colon"
hit "see ${L} in the manual" && false_hits="$false_hits a-name"
if [ -n "$re" ] && [ -z "$false_hits" ]; then
    t_ok "the signature does not match five sentences that name a report without being one"
else
    t_fail "the signature matches text that is not a report:${false_hits:- (no SAN_RE found in the script)}. A driver that says what it checks would turn the leak stage red by its own words."
fi

t_done
