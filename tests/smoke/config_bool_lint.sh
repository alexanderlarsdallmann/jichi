#!/bin/sh
# smoke lint: a boolean a HUMAN writes must be read leniently (M519).
#
# WHAT THIS EXISTS FOR. `jc_json_get_bool` requires a real JSON bool: given the
# number `1` it sees "wrong type" and returns the caller's default. Config keys
# were read with it, and people write `1` for true -- so two silent inversions
# shipped, both found on 2026-08-21 by pointing jichi at its own example pack
# and reading `doctor`:
#
#   1. `"pathFence": 1` appeared in FIFTEEN examples/ configs and turned the
#      fence OFF in every one. The key's presence check fired, so path_fence was
#      set to the default 0 -- overriding the -1 tri-state that means "on in
#      autonomous postures". A config that reads as fencing was unfencing, in
#      exactly the autonomous runs where a fence is the whole safety story.
#   2. The seven keys whose default is 1 (wisdom, fuzzyEdit, snapshots, ...)
#      could not be switched off: `"snapshots": 0` fell back to 1 and ran with
#      snapshots ON.
#
# Neither was a wrong value in a config; both were a right value read wrongly, so
# no amount of fixing the fifteen files would have prevented the sixteenth. The
# fix is `jc_json_get_bool_lenient` (include/jc_json.h) at every site that reads
# JSON a human or a foreign program wrote. This lint holds that rule, because the
# next config key will be added by someone who has not read this story.
#
# WHAT IS AND IS NOT CHECKED (the M305 rule):
#   checked      -- that the three files reading human/foreign JSON use ONLY the
#                   lenient accessor, floored at today's exact counts; that the
#                   strict accessor still exists and is still used elsewhere; and
#                   the EFFECT, asked of the binary, from a shipped config and
#                   both inversion directions.
#   checked      -- (M530) that the strict reader is used by EXACTLY the three
#                   files that read jichi's own sinks. The M519 pass deferred an
#                   audit of the others "worth doing"; done at M530, it found
#                   four real instances of the same defect -- an editor's ACP
#                   capability flags, a supervisor script's control request, a
#                   session file's `isError` (a failed tool call reloading as a
#                   success), and a workflow map's `readonly` -- plus a fence:
#                   `spawn_subagent`'s `readonly` argument, where a model asking
#                   for a read-only child with `1` got a WRITABLE one.
#   checked      -- (M843) that those files read no boolean RAW: a
#                   cJSON_IsTrue/IsFalse/IsBool takes only a JSON bool, exactly
#                   like the strict accessor, but neither count above sees it.
#                   That is how PAR-3 hid: `parse_policy_field` called
#                   cJSON_IsTrue itself, so `"permissions": {"deny": 1}` read
#                   as absent and, with a real model under --auto, write_file
#                   wrote. Exact counts of LINES per file; the only raw reads
#                   left are a
#                   type-preserving copy (config_json_dup, 2) and a type check
#                   that then reads the bool leniently (escalateOnContext, 1).
#   checked      -- (def-415) that prose on a key read BEHIND A PRESENCE TEST
#                   lands on the fenced side, asked of the binary (check 8 asks
#                   it only of `snapshots`, which has no presence test, and that
#                   shape is where `"pathFence": "ture"` turned the fence off).
#   checked      -- (def-415) the GUARD KEYS: every read in src/ of a key that
#                   closes or opens a boundary, as a set, by name -- the reader
#                   and the fallback of each. UNIVERSE: every .c file under
#                   src/; a call of jc_json_get_bool[_lenient], tu_arg_bool,
#                   tu_arg_fence[_note], cfg_read_fence_key, cfg_read_guard_key
#                   or jc_yaml_get_str whose key is one of the names in GUARD_RE
#                   below; comment lines excluded. A read that is not in the
#                   expected set is red until someone has decided which side an
#                   unreadable value falls on. And, by a second route, every
#                   key in src/ whose NAME says fence or read-only is in
#                   GUARD_RE.
#   NOT checked  -- that a YAML reader's else-branch is the fenced side: the
#                   text check cannot see a branch. tests/test_skill.c and
#                   tests/test_agentdef.c hold those by effect.
#   NOT checked  -- whether telemetry/journal readers should ever be lenient.
#                   They read what jichi itself wrote, so a non-bool there is a
#                   bug to see. If one of them ever parses a user-written file,
#                   it moves to the lenient side and check 4's list changes.
#   NOT checked  -- whether any particular default is the right one. That is a
#                   design question; this lint only holds that the written value
#                   is the value that takes effect.
. "$(dirname "$0")/_smoke.sh"

t_plan 35
smoke_home
tmp=$(smoke_tmp)

# --- 1-3: the human/foreign-JSON readers use the lenient accessor only -------
# Floors are today's exact counts: a new key must raise the floor deliberately,
# which is the moment a reader meets this header.
check_file() {
    f="$1"; floor="$2"
    # grep -c prints 0 AND exits 1 when there are no matches, so `|| echo 0`
    # yields a two-line value and `[` calls it an illegal number -- noise on
    # stderr while the check still says ok, which is how a broken lint hides.
    strict=$(grep -c 'jc_json_get_bool(' "$SMOKE_ROOT/$f" 2>/dev/null)
    lenient=$(grep -c 'jc_json_get_bool_lenient(' "$SMOKE_ROOT/$f" 2>/dev/null)
    [ -n "$strict" ] || strict=missing
    [ -n "$lenient" ] || lenient=missing
    if [ "$strict" = missing ] || [ "$lenient" = missing ]; then
        t_fail "$f is unreadable from this lint -- the extraction is broken, and a
 broken extraction reports a clean universe"
    elif [ "$strict" -ne 0 ]; then
        t_fail "$f has $strict STRICT jc_json_get_bool call(s): a human writing 1
 for true there gets the default instead, silently. Use jc_json_get_bool_lenient"
    elif [ "$lenient" -lt "$floor" ]; then
        t_fail "$f has $lenient lenient call(s), floor is $floor -- calls
 disappeared; if that is deliberate, lower the floor in this lint and say why"
    else
        t_ok "$f: $lenient lenient, 0 strict (floor $floor)"
    fi
}
check_file src/config/jc_config.c 40
check_file src/convert/jc_convert_opencode.c 10
check_file src/mcp/jc_mcp_proto.c 2
# M530: the sites the M519 pass deferred, audited and converted. Each reads JSON
# somebody ELSE wrote: an editor (ACP capabilities), a supervisor script (the
# control socket), a hand-editable session file, a human's workflow map, and a
# MODEL's tool arguments.
check_file src/acp/jc_acp_proto.c 4
check_file src/util/jc_control_proto.c 1
check_file src/session/jc_session.c 2
check_file src/util/jc_workflow.c 1
check_file src/tui/jc_tui.c 2
check_file src/tools/tool_util.c 1

# --- M843: no RAW boolean read in the same files ----------------------------
# Counted on whole files, like check_file. A change in either direction fails:
# a new raw read is the PAR-3 defect again until shown to be a type check or a
# copy, and a vanished one means this expectation is stale. The sites print on
# failure, so a reader sees the set and not only its size.
raw_check() {
    _rf=$1; _rw=$2
    _rg=$(grep -c -E 'cJSON_Is(True|False|Bool)\(' "$SMOKE_ROOT/$_rf" 2>/dev/null)
    [ -n "$_rg" ] || _rg=missing
    if [ "$_rg" = missing ]; then
        t_fail "$_rf is unreadable from the raw-read check -- the extraction is
 broken, and a broken extraction reports a clean universe"
    elif [ "$_rg" -ne "$_rw" ]; then
        t_fail "$_rf has $_rg line(s) with a raw cJSON_IsTrue/IsFalse/IsBool
 read; expected exactly $_rw. A raw read of a boolean a human or a foreign program wrote takes
 only a JSON bool -- \"deny\": 1 read as absent (M843, PAR-3). Read it with
 jc_json_get_bool_lenient; if it is a type check or a copy, change the count
 here and say why. The sites:
$(grep -n -E 'cJSON_Is(True|False|Bool)\(' "$SMOKE_ROOT/$_rf" | cut -c1-100)"
    else
        t_ok "$_rf: $_rg line(s) with a raw boolean read, the justified ones only"
    fi
}
# 5 since 2026-11-28: `config origin` PRINTS a value as it stands in the file
# (origin_value: "true"/"false" for a JSON bool, the number for a number), which
# is a display of what was written and not a reading of it -- 2 lines. A `1`
# written for true is shown as 1, which is what the file says.
raw_check src/config/jc_config.c 5
raw_check src/convert/jc_convert_opencode.c 0
raw_check src/mcp/jc_mcp_proto.c 0
raw_check src/acp/jc_acp_proto.c 0
raw_check src/util/jc_control_proto.c 0
raw_check src/session/jc_session.c 0
raw_check src/util/jc_workflow.c 0
raw_check src/tui/jc_tui.c 0
raw_check src/tools/tool_util.c 0

# --- 4: the boundary, asserted by NAME -------------------------------------
# The fix is two accessors, and the line between them is "who wrote this JSON".
# These three read jichi's OWN sinks -- telemetry, the run journals, and our own
# control server's reply -- where a non-bool is a bug to SEE, not a dialect to
# forgive. Asserted by name rather than counted (M530): a count says nothing
# about whether the right files are on the right side, and this check exists to
# say exactly that. If one of these is converted, the reason belongs here.
strict_set=$(find "$SMOKE_ROOT/src" -name '*.c' -exec grep -l 'jc_json_get_bool(' {} + \
             2>/dev/null | grep -v 'src/json/jc_json.c' \
             | sed "s|^$SMOKE_ROOT/||" | sort | tr '\n' ' ')
expect_set="src/main.c src/util/jc_runsview.c src/util/jc_telemetry.c "
if [ "$strict_set" = "$expect_set" ]; then
    t_ok "the strict reader is used by exactly the three own-sink readers"
else
    t_fail "the strict/lenient boundary moved.
 expected: $expect_set
 found:    $strict_set
 A file reading JSON that a HUMAN, an EDITOR, a SUPERVISOR SCRIPT or a MODEL
 wrote belongs on the lenient side (M519, M530). A file reading jichi's own
 telemetry or journals belongs on the strict side. If this list changed on
 purpose, say which of those it is and update the expectation."
fi

# --- 5: a shipped config that says pathFence 1 must FENCE ---------------------
# The effect, asked of the binary, from a file we actually ship. This is the
# check that would have caught the original defect; the pattern checks above
# only keep it caught.
cfg="$SMOKE_ROOT/examples/self-hosting/config.jichi-dev-local.json"
if ! grep -q '"pathFence": *1[^0-9]' "$cfg"; then
    t_fail "$cfg no longer says \"pathFence\": 1 -- this check measured that exact
 shape; point it at another numeric-bool config or the universe is empty"
else
    out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$cfg" doctor \
          < /dev/null 2>&1)
    if printf '%s' "$out" | grep -q 'path fence on'; then
        t_ok "a shipped config with \"pathFence\": 1 reports the fence ON"
    else
        t_fail "a shipped config says \"pathFence\": 1 and doctor reports: $(printf '%s' "$out" | grep -i fence | head -1).
 The written value is not the value in effect"
    fi
fi

# --- 6-7: both inversion directions, through the binary ----------------------
# 0 must turn a default-ON key off, and 1 must pin a posture-default
# (auto) key on in all modes.
# lowResource is PINNED false on purpose (smoke_lint check 7 caught its absence):
# auto-lite reshapes the very defaults checks 6-8 measure -- `snapshots` defaults
# to 0 under lite -- so on a small machine "prose fell through to the default"
# would read as a failure of leniency when it was a change of default.
mk() { printf '{"models":[{"name":"m","provider":"openai","model":"x",' > "$2"
       printf '"apiBase":"http://127.0.0.1:9/v1","roles":["chat"]}],' >> "$2"
       printf '"lowResource":false,%s}\n' "$1" >> "$2"; }
mk '"snapshots":0' "$tmp/off.json"
out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$tmp/off.json" doctor \
      < /dev/null 2>&1)
if printf '%s' "$out" | grep -q 'snapshots disabled'; then
    t_ok "a numeric 0 switches a default-ON key off"
else
    t_fail "\"snapshots\":0 did not disable snapshots: $(printf '%s' "$out" | grep -i snapshot | head -1).
 A config that says off is running on"
fi

mk '"snapshots":true,"pathFence":1' "$tmp/on.json"
out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$tmp/on.json" doctor \
      < /dev/null 2>&1)
if printf '%s' "$out" | grep -q 'path fence on'; then
    t_ok "a numeric 1 pins a posture-default (auto) key on in all modes"
else
    t_fail "\"pathFence\":1 did not enable the fence: $(printf '%s' "$out" | grep -i fence | head -1)"
fi

# --- 8: prose is still refused (the boundary) --------------------------------
# Leniency stops at unambiguous encodings. A value that has to be GUESSED at must
# fall through to the default, or a typo becomes a silent policy change -- the
# same boundary jc_json_get_num_lenient draws for numeric strings (M168).
mk '"snapshots":"probably"' "$tmp/prose.json"
out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$tmp/prose.json" doctor \
      < /dev/null 2>&1)
if printf '%s' "$out" | grep -q 'snapshots enabled'; then
    t_ok "prose falls through to the default (\"probably\" did not disable snapshots)"
else
    t_fail "prose changed the setting: $(printf '%s' "$out" | grep -i snapshot | head -1).
 Guessing at prose is how a typo becomes a policy"
fi

# --- def-415: prose BEHIND A PRESENCE TEST lands on the fenced side ---------
# Check 8 above measures prose on `snapshots`, read in one call with its
# default. The defect of def-415 had another shape: a presence test, then the
# lenient reader with a fallback of 0 -- so `"pathFence": "ture"` was "present"
# and read 0, the fence OFF in every mode, where an absent key means auto.
# Asked of the binary, on each config key that is read behind a presence test
# and guards something.
mk '"pathFence":"probably"' "$tmp/pf.json"
out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$tmp/pf.json" doctor \
      < /dev/null 2>&1)
if printf '%s' "$out" | grep -q 'path fence ON: pathFence has a value jichi cannot read'; then
    t_ok "prose on pathFence closes the fence and doctor says why"
else
    t_fail "\"pathFence\":\"probably\": doctor reports: $(printf '%s' "$out" | grep -i 'path fence' | head -1).
 An unreadable value on a fence key must read as ON and be named (def-415)"
fi
mk '"shellFence":"probably"' "$tmp/sf.json"
out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$tmp/sf.json" doctor \
      < /dev/null 2>&1)
if printf '%s' "$out" | grep -q 'shell fence: disabled'; then
    t_fail "\"shellFence\":\"probably\" switched the shell fence OFF: $(printf '%s' "$out" | grep -i 'shell fence' | head -1)"
elif printf '%s' "$out" | grep -q 'shell fence:'; then
    t_ok "prose on shellFence leaves the shell fence on"
else
    t_fail "doctor printed no shell fence line -- this check measured nothing"
fi
# The instrument: the same question with a readable `false` must show the
# fence disabled, or the check above cannot tell on from off.
mk '"shellFence":false' "$tmp/sf0.json"
out=$(cd "$SMOKE_ROOT" && with_deadline 60 "$BIN" --config "$tmp/sf0.json" doctor \
      < /dev/null 2>&1)
if printf '%s' "$out" | grep -q 'shell fence: disabled'; then
    t_ok "a readable false still switches the shell fence off (the instrument)"
else
    t_fail "\"shellFence\":false did not disable the fence: $(printf '%s' "$out" | grep -i 'shell fence' | head -1)"
fi

# --- def-415: the guard keys, every read, by name --------------------------
# A guard key is one whose value closes or opens a boundary. For each read the
# set below names the reader and, where the lenient reader is called directly,
# its fallback -- which must be the FENCED side, because an unreadable value
# takes the fallback. What each line means:
#   cfg_read_fence_key  absent = the caller's meaning, unreadable = ON, named
#   cfg_read_guard_key  absent = 0, unreadable = 1 (guarded), named
#   tu_arg_fence_note   a model's argument: unreadable = fenced, and recorded
#   jc_yaml_get_str     a YAML word, then jc_bool_from_word (unit tests hold
#                       the unreadable branch)
#   shellFence ... 1    unreadable = on
#   readonly ... 1      a workflow stage: unreadable = read-only
#   readonly ... 0      a USER TOOL's "this is a safe read, no approval
#                       needed": unreadable = not a safe read, the guarded side
#   readOnlyHint ... 0  the same claim from an MCP server
#   harness ... 0       drive.limits.*: stored and read by nothing (the next
#                       check holds that); when a reader appears it needs a
#                       decision, and this line changes
GUARD_RE='"(pathFence|selfReview|shellFence|diskFence|readonly|readOnlyHint|restrict-tools|kinetic)"'
guard_set=$(find "$SMOKE_ROOT/src" -name '*.c' -exec grep -H -E \
    "(jc_json_get_bool|jc_json_get_bool_lenient|tu_arg_bool|tu_arg_fence|tu_arg_fence_note|cfg_read_fence_key|cfg_read_guard_key|jc_yaml_get_str)\\([A-Za-z_.>-]+, *$GUARD_RE" {} + 2>/dev/null \
    | grep -v -E ':[[:space:]]*(/\*|\*)' \
    | sed -E "s|^$SMOKE_ROOT/||; s/^([^:]+):.*(jc_json_get_bool_lenient|jc_json_get_bool|tu_arg_bool|tu_arg_fence_note|tu_arg_fence|cfg_read_fence_key|cfg_read_guard_key|jc_yaml_get_str)\\([A-Za-z_.>-]+, *\"([A-Za-z-]+)\"(, *(-?[0-9]+)\\))?.*/\\1 \\2 \\3 \\5/; s/ \$//" \
    | sort)
guard_want="src/command/jc_agentdef.c jc_yaml_get_str readonly
src/config/jc_config.c cfg_read_fence_key pathFence
src/config/jc_config.c cfg_read_fence_key selfReview
src/config/jc_config.c cfg_read_guard_key kinetic
src/config/jc_config.c cfg_read_guard_key kinetic
src/config/jc_config.c jc_json_get_bool_lenient readonly 0
src/config/jc_config.c jc_json_get_bool_lenient shellFence 1
src/harness/jc_harness_config.c jc_json_get_bool_lenient diskFence 0
src/harness/jc_harness_config.c jc_json_get_bool_lenient pathFence 0
src/harness/jc_harness_config.c jc_json_get_bool_lenient shellFence 0
src/mcp/jc_mcp_proto.c jc_json_get_bool_lenient readOnlyHint 0
src/skill/jc_skill.c jc_yaml_get_str restrict-tools
src/tools/jc_tool_subagent.c tu_arg_fence_note readonly
src/util/jc_workflow.c jc_json_get_bool_lenient readonly 1"
if [ "$guard_set" = "$guard_want" ]; then
    t_ok "the guard keys are read at the 14 known sites, each on the fenced side"
else
    t_fail "the reads of a guard key changed.
 expected:
$guard_want
 found:
$guard_set
 A key that closes or opens a boundary must not take an open fallback on a
 value jichi cannot read (def-415: \"pathFence\": \"ture\" turned the fence
 off). Read a config key through cfg_read_fence_key or cfg_read_guard_key, a
 model's argument through tu_arg_fence; if the lenient reader is called
 directly, its fallback is the fenced side. Then put the line here."
fi

# --- def-415: the harness's limits keys are still read by nothing -----------
# drive.limits.{shellFence,pathFence,diskFence} are loaded with a fallback of
# 0 and no code reads the three fields. That is why the fallback is not a
# defect today. The day one of them is read, this goes red and the fallback
# gets its decision.
lim_uses=$(find "$SMOKE_ROOT/src" -name '*.c' -exec grep -H -n -E \
    'limits_(shell|path|disk)_fence' {} + 2>/dev/null \
    | sed "s|^$SMOKE_ROOT/||" | grep -v -E '^src/harness/jc_harness_config\.c:[0-9]+: +out->limits_(shell|path|disk)_fence =$')
lim_loads=$(grep -c -E '^ +out->limits_(shell|path|disk)_fence =$' \
    "$SMOKE_ROOT/src/harness/jc_harness_config.c" 2>/dev/null)
if [ "$lim_loads" != 3 ]; then
    t_fail "expected the 3 loads of drive.limits.*Fence in jc_harness_config.c, found [$lim_loads] -- the extraction is broken or the loader moved"
elif [ -z "$lim_uses" ]; then
    t_ok "drive.limits.*Fence: 3 loads, no reader (the fallback decides nothing yet)"
else
    t_fail "a harness limits fence field is now READ:
$lim_uses
 It is loaded with jc_json_get_bool_lenient(limits, ..., 0): an unreadable
 value would read as fence off. Give the load the fenced reading before this
 reader ships (def-415), then update this check and the guard set above."
fi

# --- def-415: a key whose NAME says fence, by a second route ----------------
# The set above is found by GUARD_RE, so a key GUARD_RE does not name is
# invisible to it. The second route asks the code for every quoted key a
# boolean reader takes whose name says what it guards, and compares the NAMES
# with GUARD_RE's.
named=$(find "$SMOKE_ROOT/src" -name '*.c' -exec grep -h -o -E \
    '(jc_json_get_bool|jc_json_get_bool_lenient|tu_arg_bool|tu_arg_fence|tu_arg_fence_note|cfg_read_fence_key|cfg_read_guard_key|jc_yaml_get_str)\([A-Za-z_.>-]+, *"[A-Za-z_-]*([Ff]ence|[Rr]ead[Oo]nly|[Rr]estrict|[Kk]inetic|[Ss]andbox|selfReview)[A-Za-z_-]*"' {} + 2>/dev/null \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u | tr '\n' ' ')
named_want="diskFence kinetic kineticAudit pathFence readOnlyHint readonly restrict-tools selfReview shellFence "
if [ "$named" = "$named_want" ]; then
    t_ok "every boolean key named for a fence is a known one (9 names; kineticAudit is a log switch, default on)"
else
    t_fail "the boolean keys named for a fence changed.
 expected: $named_want
 found:    $named
 A new one belongs in GUARD_RE above (and its read in the guard set), or
 here with the reason it guards nothing."
fi

# --- 15: no hand-rolled boolean anywhere a human writes one (M534) ---------
# The lint enumerated CALLERS OF THE ACCESSOR and therefore could not see three
# readers that never called it: `strcmp(str, "true")` on YAML frontmatter, two of
# them FENCES (`readonly:` on an agent profile, `restrict-tools:` on a skill).
# Measured before the fix: four profiles each declaring read-only, and only the
# one spelling `true` was fenced -- "audit the universe, not the result", failed
# by this very lint. So the universe is now the QUESTION, not the function.
# Comment lines are excluded: a comment quoting the old code is not the old code,
# and the first version of this check reported one of its own explanations.
hand=$(find "$SMOKE_ROOT/src" -name '*.c' -exec grep -Hn 'strcmp([a-z_]*, *"true")' {} + \
       2>/dev/null | grep -v ':[0-9]*: *\*' | grep -v ':[0-9]*: */\*' \
       | sed "s|^$SMOKE_ROOT/||")
if [ -z "$hand" ]; then
    t_ok "no hand-rolled boolean comparison remains in src/"
else
    t_fail "a hand-rolled boolean comparison is back. Use jc_bool_from_word
 (jc_str.h) so every file agrees what true spells -- two of the three this check
 was written for were fences that silently granted write access:
$hand"
fi

# --- 16: and the dialect is genuinely shared -------------------------------
# The point is one implementation, not three that happen to agree today. If a
# second word list appears, this catches it.
# The DEFINITION, not the word "yes" -- which also appears in prompts and
# comments. One definition is the property that stops the dialect drifting.
impls=$(find "$SMOKE_ROOT/src" -name '*.c' -exec grep -l 'int jc_bool_from_word(' {} + \
        2>/dev/null | sed "s|^$SMOKE_ROOT/||" | sort | tr '\n' ' ')
if [ "$impls" = "src/util/jc_str.c " ]; then
    t_ok "the boolean dialect is defined in exactly one place"
else
    t_fail "the boolean dialect is defined in: $impls -- one definition is what
 stops four readers disagreeing again (M519, M530, M534)"
fi

# --- 9: check 7's label names the right posture, measured on this file ------
# M1284. Check 7 feeds \"pathFence\":1 and asserts the fence is ON -- CORRECT.
# The words it PRINTS named the wrong default posture: an absent pathFence
# defaults to auto (-1, on in autonomous postures only), so a written 1 does
# not switch an off key on -- it pins the fence on in ALL modes, overriding
# the posture. A smoke driver is not a unit test, so the byte tooth is on the
# driver's OWN text, addressed by path from $SMOKE_ROOT like every other
# extraction in this lint. A and B go red until the two-line label fix lands
# (the :200 header comment and the :222 t_ok message); C and D are controls
# that hold green on both sides, so the fix cannot touch the wrong half or
# weaken the assertion. Label hygiene -- no binary behaviour is in question
# here, so no with_deadline cell.
#
# Self-match: a grep of this file for a label also matches the line that
# writes the grep and the message that quotes the label -- the check would
# report a clean universe because of itself, the broken-extraction shape this
# header warns about at the check-file floors. Each label below is assembled
# from two parts, so no line of this check carries the contiguous string and
# the extraction is honest; the fixed strings themselves are the note's,
# byte-exact.
self_path="$SMOKE_ROOT/tests/smoke/config_bool_lint.sh"
_stale_a='switches a default-OFF key '
_stale_b='on'
_pins_a='pins a posture-default (auto) key on in'
_pins_b=' all modes'
_off_a='a numeric 0 switches a default-ON key '
_off_b='off'
_pf_a='"pathFence":'
_pf_b='1'
stale_hits=$(grep -nF "$_stale_a$_stale_b" "$self_path" | cut -c1-100)
if [ -n "$stale_hits" ]; then
    t_fail "cell A: the stale label ($_stale_a$_stale_b) is still in this driver:
$stale_hits
 pathFence's default is auto (-1); a written 1 pins it on in all modes
 (M1284)"
else
    t_ok "check 7 no longer says '$_stale_a$_stale_b' (cell A)"
fi
if grep -qnF "$_pins_a$_pins_b" "$self_path"; then
    t_ok "check 7's label now says: a numeric 1 $_pins_a$_pins_b (cell B)"
else
    t_fail "cell B: the corrected label (a numeric 1 $_pins_a$_pins_b) is not in
 this driver -- the label fix has not landed on the :200 comment or the :222
 t_ok message"
fi
if grep -qnF "$_off_a$_off_b" "$self_path"; then
    t_ok "check 6's label is intact: '$_off_a$_off_b' (cell C)"
else
    t_fail "cell C: check 6's label ($_off_a$_off_b) vanished -- the snapshots
 half of the check is what the label fix must NOT touch"
fi
if grep -qnF "$_pf_a$_pf_b" "$self_path"; then
    t_ok "check 7's assertion is intact: it still feeds '$_pf_a$_pf_b' (cell D)"
else
    t_fail "cell D: check 7 no longer feeds '$_pf_a$_pf_b' -- a label fix must not
 weaken the check that measures the effect"
fi

t_done
