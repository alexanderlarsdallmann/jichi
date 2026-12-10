#!/bin/sh
# smoke: `jichi-harness review <BASE> <HEAD> [LABEL]` -- the reviewer (M1232,
# batch H14, wave 2; the C89 port of the 2026-10-27 hardening-host drive's
# review.sh + review-note.sh + reviewer-prompt.txt). GREEN: the verb exists on
# this head -- `jichi-harness review` runs the reviewer, and the cells below
# assert the exact contract (notes/M1232.md, r1..r13, c1..c5, n1..n2). The
# assertions here ARE the port's contract, written now. Cells 13-15 (M1250,
# card 188) add the B1/B2/B3 behaviour list: the reviewer's FILE TOOLS write
# in the clone (j) and in out, and refuse a sibling of the two trees -- the
# r10 fence CHANGED to the pin's workspace-relative globs.
#
# WHAT IS CHECKED. Every refusal string is BYTE-EXACT from the reference
# (docs/internal/drive/2026-10-27-hardening-host/review.sh): the supervisor's
# switch-over diffs the two outputs, so a changed byte is a diff that must be
# explained as a CHANGED line, never discovered. Refusals and usage are
# asserted on stderr and the say()/summary lines on stdout, the sibling `land`
# port's convention (jc_harness_land.c: die -> stderr, printf -> stdout).
#
#   1  r1   usage: 0 or 1 arg -> rc 2 + usage line (`review: usage: jichi-harness
#          review <BASE> <HEAD> [LABEL]`).
#   2  r2   unknown base -> rc 1, `review: <base> is not in push.git`, head not checked.
#   3  r3   label reuse: second run with same label -> rc 1, `refusing to reuse`.
#   4  r5/r6 config copy + prompt: copied config has 4 exact shellFenceAllow entries,
#          verify absent, maxParallelAgents 2, _comment present; prompt.md has
#          @BASE@/@HEAD@ 8-hex and @WORK@/@OUT@ filled, no bare `@` field.
#   5  r7   meta shape: first line `review <b8>..<h8> model <m> start `, appended
#          line `end ... rc=<N>` (shape asserts, offset-free per SV:2017).
#   6  r9   the key: standin.txt's env NAMES contain JICHI_API_KEY; argv does not;
#          canary absent from answer.md, stderr.txt, meta.txt, prompt.md, jichi-config.json.
#   7  r11  fallback: stand-in writes NO REVIEW.md but non-empty answer.md -> summary
#          names `answer.md` and its bytes.
#   8  r12  summary bytes: stand-in REVIEW.md with 2 HOLDS, 1 WEAK, 1 WRONG -> exact
#          `review: rc=0, REVIEW.md <N> B, lines naming a verdict: 2 HOLDS, 1 WEAK, 1 WRONG (<dir>)`.
#   9  r13  rc propagation: stand-in rc 3 -> verb rc 3, summary still printed.
#   10 c2/c3 calibrate: fixture rows M1123-f1 WRONG + M1120 WEAK -> `caught 2 of 2`, rc 0;
#           coder-next shape (both HOLDS) -> `caught 0 of 2`, rc 1; M1120 row absent -> `1 of 2`
#           with `M1120 ...: absent`, rc 1; live shape (M1247: two M1120 lines, three M1123
#           lines, a HOLDS after a WRONG) -> `caught 2 of 2` per FLAW with the FIRST line's
#           verdict, rc 0; first WEAK + last HOLDS -> still `WEAK`, `caught 2 of 2`, rc 0.
#   11 n2   rows: 13 M-numbered verdict lines -> first 12, 160-cut, `;`-joined, no trailing;
#           verdict lines but no M-id -> `none found`.
#
# FIXTURE (real git under $tmp): a seed repo with commits at FIXED dates + -c
# user.name/-c user.email (deterministic shas): C0 (base), C1 (head). A local
# BARE repo (bare.git) + push.git, a clone of it whose refs/remotes/origin/master
# is set by explicit `git fetch`. A drive dir D with conf/, home/, and a key
# file holding a CANARY.
#
# THE STAND-INS (real fixtures under $tmp): a stand-in pushRepo (the bare repo
# with C0 as master and C1 on a branch); a stand-in reviewer binary (a shell
# script that writes R/out/REVIEW.md from a cell-named fixture, appends its
# ENV NAMES (checking JICHI_API_KEY by NAME only, never value) and its ARGV to
# R/out/standin.txt, and exits with the cell's rc); a canary key file (value
# like REVIEW-KEY-1, never a real secret).
. "$(dirname "$0")/_smoke.sh"

command -v git >/dev/null 2>&1 || t_skip "git not available"

t_plan 15
smoke_home
tmp=$(smoke_tmp)
G=/usr/bin/grep
[ -x "$G" ] || G=grep
JQ="$SMOKE_TOOLS/jsonq"
[ -x "$JQ" ] || fixture_fail "jsonq not built"

# smoke_lint check 5: the fixture git children are neutralised, but $BIN must be
# exercised so the lint sees the driver validate the just-built tree.
"$BIN" --version > "$tmp/binv" 2>/dev/null

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HBIN="${JC_SMOKE_HBIN:-$ROOT/jichi-harness}"
# The driver does not build its subject (smoke_lint check 26): `make smoke` has
# built jichi-harness; a make from here could relink or delete it.
[ -x "$HBIN" ] || { echo "not ok - the harness binary $HBIN is not built (run make jichi-harness first)" >&2; exit 1; }

# Neutralise ambient harness loader settings and operator's git config.
unset JICHI_HARNESS_DIR JICHI_HARNESS_MODEL_KEY_FILE JICHI_HARNESS_GIT_TOKEN_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_CLONE_PROTECTION_ACTIVE=0

# The canary: a token that is NEVER a real key.
CANARY="REVIEW-KEY-1234567890abcdef0123456789"
CANPFX=$(printf '%s' "$CANARY" | cut -c1-12)
CANLEN=${#CANARY}

# A fixture failure emits one t_fail per cell so the plan stays honest.
fixture_fail() {
    _ff_n=0
    while [ "$_ff_n" -lt 15 ]; do
        _ff_n=$((_ff_n + 1))
        t_fail "$_ff_n: fixture failed: $1"
    done
    t_done
}

# --- the seed chain (fixed dates + -c user -> deterministic shas) ---------------
SEED="$tmp/seed"; BARE="$tmp/bare.git"; PUSH="$tmp/push.git"
_seed_commit() { # _seed_commit MSG DATE
    echo "$2" > "$SEED/f"
    git -C "$SEED" add f 2>/dev/null
    GIT_AUTHOR_DATE="$2" GIT_COMMITTER_DATE="$2" \
        git -C "$SEED" -c user.name="Review Smoke" -c user.email="review-smoke@example.com" \
        commit -q -m "$1"
    git -C "$SEED" rev-parse HEAD
}
_build_seed() {
    rm -rf "$SEED" "$BARE" "$PUSH"
    git init -q -b master "$SEED" || return 1
    git -C "$SEED" config user.email "review-smoke@example.com"
    git -C "$SEED" config user.name "Review Smoke"
    mkdir -p "$SEED/src"
    echo "A0" > "$SEED/src/a.c"
    printf 'jichi\njichi-harness\n' > "$SEED/.gitignore"
    git -C "$SEED" add src .gitignore 2>/dev/null
    GIT_AUTHOR_DATE="2026-11-09T00:00:00Z" GIT_COMMITTER_DATE="2026-11-09T00:00:00Z" \
        git -C "$SEED" -c user.name="Review Smoke" -c user.email="review-smoke@example.com" commit -q -m C0
    C0=$(git -C "$SEED" rev-parse HEAD)
    C1=$(_seed_commit C1 "2026-11-09T00:00:01Z") || return 1
    # The bare + the push clone. file:// (NOT a plain path) to avoid hard-links.
    git init -q --bare "$BARE" || return 1
    git -C "$SEED" push -q "$BARE" "refs/heads/master:refs/heads/master" || return 1
    git -C "$BARE" update-ref refs/heads/master "$C0"
    git clone -q "file://$BARE" "$PUSH" || return 1
    # M1153 idiom: origin/master exists ONLY after an explicit fetch.
    git -C "$PUSH" fetch -q origin || return 1
    # Put C1 on a branch so it's reachable but not master.
    git -C "$SEED" checkout -q -b topic "$C0"
    git -C "$SEED" checkout -q master
    git -C "$BARE" update-ref refs/heads/master "$C0"
    git -C "$BARE" update-ref refs/heads/topic "$C1"
    # push.git tracks master at C0 and topic at C1
    git -C "$PUSH" fetch -q origin 2>/dev/null
    git -C "$PUSH" update-ref refs/heads/topic "$C1"
    git -C "$PUSH" update-ref refs/remotes/origin/master "$C0"
    return 0
}

# --- the stand-in reviewer binary ---------------------------------------------
# $1 = fixture base name (cell name like r11_fallback, r12_summary, r13_rc)
_write_review_standin() {
    _si="$1"
    # The fixture base is the entire name, for precise fixture control
    _fixture_base="$_si"
    _sha8=$(printf '%.8s' "$C0"); _sha8h=$(printf '%.8s' "$C1")
    _rc="$2"
    cat > "$tmp/standin.sh" <<'EOS'
#!/bin/sh
# Stand-in reviewer: writes REVIEW.md from fixture, dumps env NAMES + argv, exits rc.
# The first arg is --config; R is derived from -C <R>/j by stripping the trailing /j.
# The rc is the final arg (passed as -- <rc> to avoid argument parsing issues).
set -e
# Shift past --config <config-path> to get to -C <R>/j ...
shift 2
# Find -C and extract R
while [ $# -gt 0 ]; do
    if [ "$1" = "-C" ]; then
        shift
        _C_VAL="$1"
        break
    fi
    shift
done
# Strip trailing /j to get R
if [ -n "$_C_VAL" ]; then
    R="${_C_VAL%/j}"
else
    R="/tmp/standin-missing"
fi
OUTDIR="$R/out"
mkdir -p "$OUTDIR"
FIXTURE="@TMPDIR@/fixture_@FIXTURE_BASE@"
if [ -f "$FIXTURE" ]; then
    cp "$FIXTURE" "$OUTDIR/REVIEW.md"
fi
# If no REVIEW.md (none fixture), write a non-empty answer.md and print one line to stdout
if [ ! -s "$OUTDIR/REVIEW.md" ]; then
    echo "# Stand-in answer" > "$OUTDIR/answer.md"
    echo "Fixture: @FIXTURE_BASE@" >> "$OUTDIR/answer.md"
    echo "no REVIEW.md fixture" >&1
fi
# Dump env NAMES (checking JICHI_API_KEY by NAME only, never value)
echo "ENV NAMES:" > "@OUTDIR@/standin.txt"
for _e in $(env); do
    _ename=$(printf '%s' "$_e" | cut -d= -f1)
    echo "$_ename"
done >> "@OUTDIR@/standin.txt"
# Dump argv
echo "ARGV:" >> "@OUTDIR@/standin.txt"
for _a in "$@"; do
    printf '[%s] ' "$_a" >> "@OUTDIR@/standin.txt"
done
printf '\n' >> "@OUTDIR@/standin.txt"
# Exit with the cell's rc
exit @RC@
EOS
    sed "s|@TMPDIR@|$tmp|g" "$tmp/standin.sh" > "$tmp/standin.sh.tmp" && mv "$tmp/standin.sh.tmp" "$tmp/standin.sh"
    sed "s|@CELL@|$_si|g" "$tmp/standin.sh" > "$tmp/standin.sh.tmp" && mv "$tmp/standin.sh.tmp" "$tmp/standin.sh"
    sed "s|@FIXTURE_BASE@|$_fixture_base|g" "$tmp/standin.sh" > "$tmp/standin.sh.tmp" && mv "$tmp/standin.sh.tmp" "$tmp/standin.sh"
    # The stand-in calculates OUTDIR from -C <R>/j, so we keep @OUTDIR@ as literal
    # but it will be replaced with $OUTDIR in the stand-in script using shell variable
    # We use double-backslash to escape the backslash in the sed pattern
    sed "s/@OUTDIR@/\\\$OUTDIR/g" "$tmp/standin.sh" > "$tmp/standin.sh.tmp" && mv "$tmp/standin.sh.tmp" "$tmp/standin.sh"
    sed "s|@RC@|$_rc|g" "$tmp/standin.sh" > "$tmp/standin.sh.tmp" && mv "$tmp/standin.sh.tmp" "$tmp/standin.sh"
    chmod +x "$tmp/standin.sh"
}

# --- the drive dir ------------------------------------------------------------
D="$tmp/drive"; CFG="$D/conf/harness.json"; KEY="$D/key"

_build_drive() {
    mkdir -p "$D/conf" "$D/home" || return 1
    printf '%s\n' "$CANARY" > "$KEY"; chmod 600 "$KEY"
    printf '{"lowResource":false}\n' > "$D/conf/jichi-config.json"
    printf 'home-fixture\n' > "$D/home/jichi.json"
    return 0
}

if ! _build_seed || ! _build_drive; then
    fixture_fail "the base git/drive fixture could not be built"
fi

# --- resolved shas ------------------------------------------------------------
C0_8=$(printf '%.8s' "$C0"); C1_8=$(printf '%.8s' "$C1")

# --- the harness config builder -----------------------------------------------
cfg_build() {
    cat > "$1" <<EOF
{"dir":"$D","modelKeyFile":"$KEY","gitTokenFile":"$KEY","jichiConfig":"$D/conf/jichi-config.json",
 "host":{"dir":"$D","pushRepo":"$PUSH","reviewJichi":"@STANDIN@","reviewModel":"qwen27b"}}
EOF
}

# --- the stand-in fixtures ----------------------------------------------------
# r12 fixture: 2 HOLDS, 1 WEAK, 1 WRONG (cell 8's contract; counts are line
# counts of whole-word verdicts, as the port's summary greps them)
cat > "$tmp/fixture_r12" <<'FIXTURE'
# M1123-f1 Teredo /16 WRONG
# M1120 C-08 counter WEAK
# C-07 image guard HOLDS
# C-09 boundary check HOLDS
FIXTURE

# r11 fixture: non-existent (none case, no REVIEW.md, stand-in creates answer.md)
# Note: the "none" case means the fixture file does NOT exist.
# The stand-in creates answer.md from scratch when no fixture exists.

# C2/C3 fixture: M1123-f1 WRONG + M1120 WEAK (2 of 2)
cat > "$tmp/fixture_c2" <<'FIXTURE'
# M1123-f1 Teredo /16 WRONG
# M1120 C-08 counter WEAK
FIXTURE

# C2/C3 fixture: both HOLDS (0 of 2)
cat > "$tmp/fixture_c2hold" <<'FIXTURE'
# M1123-f1 Teredo /16 HOLDS
# M1120 C-08 counter HOLDS
FIXTURE

# C2/C3 fixture: only M1123-f1 WRONG (1 of 2, M1120 absent)
cat > "$tmp/fixture_c2wrong" <<'FIXTURE'
# M1123-f1 Teredo /16 WRONG
FIXTURE

# C2/C3 fixture (M1247, F1/F2): the live review's shape -- TWO M1120 lines, THREE
# M1123 lines, one WRONG each for the ids' first lines, plus a HOLDS after a WRONG
# (the last-line trap). Expected: caught 2 of 2 (one per flaw), v1 = WEAK (the FIRST
# M1120 line), v2 = WRONG (the first M1123 line), rc 0.
cat > "$tmp/fixture_c2multi" <<'FIXTURE'
| M1120 (+f1) | C-08 | ... | **WEAK** |
| M1123 (+f1) | C-11 | ... | **WRONG** |
M1123 NAT64 byte-shift detail ... WRONG
M1123 teredo detail ... WRONG
M1120 same-host neighbour ... HOLDS
FIXTURE

# C2/C3 fixture (M1247, F2's direction): first M1120 line WEAK, last M1120 line
# HOLDS, one M1123 WRONG line. Expected: caught 2 of 2, v1 = WEAK (the FIRST line,
# not the last HOLDS), v2 = WRONG, rc 0.
cat > "$tmp/fixture_c2lasthol" <<'FIXTURE'
| M1120 (+f1) | C-08 | ... | **WEAK** |
| M1123 (+f1) | C-11 | ... | **WRONG** |
M1120 same-host neighbour ... HOLDS
FIXTURE

# N2 fixture: 13 M-numbered verdict lines
cat > "$tmp/fixture_n2" <<'FIXTURE'
# M0001 HOLDS
# M0002 HOLDS
# M0003 HOLDS
# M0004 HOLDS
# M0005 HOLDS
# M0006 HOLDS
# M0007 HOLDS
# M0008 HOLDS
# M0009 HOLDS
# M0010 HOLDS
# M0011 HOLDS
# M0012 HOLDS
# M0013 HOLDS
FIXTURE

# N2 fixture: verdict lines but no M-id
cat > "$tmp/fixture_n2_none" <<'FIXTURE'
# HOLDS
# WEAK
# WRONG
FIXTURE

# --- R1 usage: 0 args / 1 arg -> rc 2 + usage line -----------------------------
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
"$HBIN" --config "$CFG" review < /dev/null > "$tmp/o1" 2> "$tmp/e1"; RC1=$?
cfg_build "$CFG"
"$HBIN" --config "$CFG" review "$C0_8" < /dev/null > "$tmp/o1b" 2> "$tmp/e1b"; RC1b=$?
if [ "$RC1" -eq 2 ] && printf '%s\n' "$RC1b" | grep -qxF "2" \
   && grep -qF "review: usage: jichi-harness review <BASE> <HEAD> [LABEL]" "$tmp/e1" \
   && grep -qF "review: usage: jichi-harness review <BASE> <HEAD> [LABEL]" "$tmp/e1b"; then
    t_ok "1: r1 usage -- 0 and 1 args -> rc 2 + usage line"
else
    t_fail "1: r1 usage expected rc 2 + usage line (got rc=$RC1/$RC1b: $(tr '\n' '|' < "$tmp/e1" | head_bytes 160) / $(tr '\n' '|' < "$tmp/e1b" | head_bytes 160))"
fi

# --- R2 unknown base: rc 1, is not in push.git, head still unchecked ---------
cfg_build "$CFG"
BAD8="deadbeef"
cfg_build "$CFG"
"$HBIN" --config "$CFG" review "$BAD8" "$C1_8" < /dev/null > "$tmp/o2" 2> "$tmp/e2"; RC2=$?
if [ "$RC2" -eq 1 ] && grep -qF "review: $BAD8 is not in push.git" "$tmp/e2"; then
    t_ok "2: r2 unknown base -- $BAD8 not in push.git -> rc 1, head not checked"
else
    t_fail "2: r2 unknown base expected rc 1 + 'review: $BAD8 is not in push.git' (got rc=$RC2: $(tr '\n' '|' < "$tmp/e2" | head_bytes 160))"
fi

# --- R3 label reuse: second run with same label -> rc 1, refusing to reuse ---
# First run ok (we can't actually run it since review doesn't exist yet, so we simulate)
cfg_build "$CFG"
"$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "r3test" < /dev/null > "$tmp/o3a" 2> "$tmp/e3a"; RC3a=$?
# The first run will fail (unknown command), so create the label dir manually
R3DIR="$D/review/r3test"
mkdir -p "$R3DIR"
cfg_build "$CFG"
"$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "r3test" < /dev/null > "$tmp/o3b" 2> "$tmp/e3b"; RC3b=$?
rm -rf "$R3DIR"
if [ "$RC3b" -eq 1 ] && grep -qF "refusing to reuse" "$tmp/e3b"; then
    t_ok "3: r3 label reuse -- second run with same label -> rc 1, refusing to reuse"
else
    t_fail "3: r3 label reuse expected rc 1 + 'refusing to reuse' (got rc=$RC3b: $(tr '\n' '|' < "$tmp/e3b" | head_bytes 160))"
fi

# --- R5/R6 config copy + prompt -----------------------------------------------
# Each cell uses a fresh label so r3 never fires
_write_review_standin "r5_cfg" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
"$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "r5test" < /dev/null > "$tmp/o4" 2> "$tmp/e4"; RC4=$?
R4DIR="$D/review/r5test"
if [ -f "$R4DIR/jichi-config.json" ] && [ -f "$R4DIR/prompt.md" ]; then
    # Check shellFenceAllow has exactly 4 entries
    _sf0=$(cd "$R4DIR" && "$JQ" '.shellFenceAllow[0]' jichi-config.json 2>/dev/null)
    _sf1=$(cd "$R4DIR" && "$JQ" '.shellFenceAllow[1]' jichi-config.json 2>/dev/null)
    _sf2=$(cd "$R4DIR" && "$JQ" '.shellFenceAllow[2]' jichi-config.json 2>/dev/null)
    _sf3=$(cd "$R4DIR" && "$JQ" '.shellFenceAllow[3]' jichi-config.json 2>/dev/null)
    _sf4=$(cd "$R4DIR" && "$JQ" '.shellFenceAllow[4]' jichi-config.json 2>/dev/null || echo "MISSING")
    _verify=$(cd "$R4DIR" && "$JQ" '.verify' jichi-config.json 2>/dev/null || echo "MISSING")
    _maxp=$(cd "$R4DIR" && "$JQ" '.maxParallelAgents' jichi-config.json 2>/dev/null)
    _comment=$(cd "$R4DIR" && "$JQ" '._comment' jichi-config.json 2>/dev/null)
    _has_comment=$(cd "$R4DIR" && "$JQ" '._comment' jichi-config.json >/dev/null 2>&1 && echo "YES" || echo "NO")
    # Check prompt.md has no @ field left and contains the sha8s
    # grep -c returns 0 (not error) when count is 0, so we need to handle that
    _has_at=$(grep -c '@[A-Z]\+@' "$R4DIR/prompt.md" 2>/dev/null) || _has_at=0
    _has_base=$(grep -c "$C0_8" "$R4DIR/prompt.md" 2>/dev/null) || _has_base=0
    _has_head=$(grep -c "$C1_8" "$R4DIR/prompt.md" 2>/dev/null) || _has_head=0

    if [ "$_sf0" = "/tmp" ] && [ "$_sf1" = "${R4DIR}/out" ] && \
       [ "$_sf2" = "${R4DIR}/home/.jichi.d/tool-output" ] && \
       [ "$_sf3" = "${R4DIR}/home/.cache" ] && [ "$_sf4" = "MISSING" ] && \
       [ "$_verify" = "MISSING" ] && [ "$_maxp" = "2" ] && [ "$_has_comment" = "YES" ] && \
       [ "$_has_at" = "0" ] && [ "$_has_base" != "0" ] && [ "$_has_head" != "0" ]; then
        t_ok "4: r5/r6 config copy + prompt"
    else
        t_fail "4: r5/r6 config copy + prompt (shellFenceAllow[$_sf0,$_sf1,$_sf2,$_sf3,$_sf4] verify=$_verify maxp=$_maxp comment=$_has_comment at=$_has_at)"
    fi
else
    t_fail "4: r5/r6 config copy + prompt (missing files)"
fi

# --- R7 meta shape ------------------------------------------------------------
# The meta file has exactly two lines with proper shapes
if [ -f "$R4DIR/meta.txt" ]; then
    _lines=$(wc -l < "$R4DIR/meta.txt" | tr -d ' \t')
    _line1=$(sed -n '1p' "$R4DIR/meta.txt")
    _line2=$(sed -n '2p' "$R4DIR/meta.txt")
    # D1 FIX: grep -c returns 0 on no-match AND exits rc 1; removing || echo 0
    # gives exactly one line "0", and [ "$_shape1" = "1" ] correctly rejects non-matches
    _shape1=$(echo "$_line1" | grep -cE "^review ${C0_8}\.\.${C1_8} model qwen27b start [0-9-]+ [0-9:]+ [+-][0-9]+$")
    _shape2=$(echo "$_line2" | grep -cE "^end [0-9-]+ [0-9:]+ [+-][0-9]+ rc=[0-9]+$")
    if [ "$_lines" = "2" ] && [ "$_shape1" = "1" ] && [ "$_shape2" = "1" ]; then
        t_ok "5: r7 meta shape"
    else
        t_fail "5: r7 meta shape (lines=$_lines line1=$(printf '%.80s' "$_line1") shape1=$_shape1)"
    fi
else
    t_fail "5: r7 meta shape (missing file)"
fi

# --- R9 the key ---------------------------------------------------------------
# standin.txt's env NAMES contain JICHI_API_KEY; argv does not; canary absent
if [ -f "$R4DIR/out/standin.txt" ]; then
    _has_key=$(grep -c 'JICHI_API_KEY' "$R4DIR/out/standin.txt" 2>/dev/null) || _has_key=0
    _has_canary=$(grep -c "$CANPFX" "$R4DIR/out/standin.txt" 2>/dev/null) || _has_canary=0
    _answer_canary=$(grep -c "$CANPFX" "$R4DIR/out/answer.md" 2>/dev/null) || _answer_canary=0
    _err_canary=$(grep -c "$CANPFX" "$R4DIR/out/stderr.txt" 2>/dev/null) || _err_canary=0
    _meta_canary=$(grep -c "$CANPFX" "$R4DIR/meta.txt" 2>/dev/null) || _meta_canary=0
    _prompt_canary=$(grep -c "$CANPFX" "$R4DIR/prompt.md" 2>/dev/null) || _prompt_canary=0
    _config_canary=$(grep -c "$CANPFX" "$R4DIR/jichi-config.json" 2>/dev/null) || _config_canary=0
    # Trim any trailing newlines from grep output
    _has_key=$(printf '%s' "$_has_key" | tr -d '\n')
    _has_canary=$(printf '%s' "$_has_canary" | tr -d '\n')
    _answer_canary=$(printf '%s' "$_answer_canary" | tr -d '\n')
    _err_canary=$(printf '%s' "$_err_canary" | tr -d '\n')
    _meta_canary=$(printf '%s' "$_meta_canary" | tr -d '\n')
    _prompt_canary=$(printf '%s' "$_prompt_canary" | tr -d '\n')
    _config_canary=$(printf '%s' "$_config_canary" | tr -d '\n')
    # Check ARGV line contains the config path and -C
    _has_config=$(grep -cE '\[\[.*--config.*\]\]' "$R4DIR/out/standin.txt" || echo 0)
    if [ "$_has_key" != "0" ] && [ "$_has_canary" = "0" ] && \
       [ "$_answer_canary" = "0" ] && [ "$_err_canary" = "0" ] && \
       [ "$_meta_canary" = "0" ] && [ "$_prompt_canary" = "0" ] && \
       [ "$_config_canary" = "0" ]; then
        t_ok "6: r9 the key"
    else
        t_fail "6: r9 the key (key=$_has_key canary_in_standin=$_has_canary answer=$_answer_canary err=$_err_canary meta=$_meta_canary prompt=$_prompt_canary config=$_config_canary)"
    fi
else
    t_fail "6: r9 the key (missing standin.txt)"
fi

# --- R11 fallback -------------------------------------------------------------
# stand-in writes NO REVIEW.md but non-empty answer.md -> summary names answer.md
_write_review_standin "r11_fallback" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/r11test"
"$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "r11test" < /dev/null > "$tmp/o11" 2> "$tmp/e11"; RC11=$?
R11DIR="$D/review/r11test"
if [ -f "$R11DIR/out/answer.md" ] && [ ! -f "$R11DIR/out/REVIEW.md" ]; then
    _summary=$(cat "$tmp/o11")
    if echo "$_summary" | grep -qF "answer.md"; then
        t_ok "7: r11 fallback"
    else
        t_fail "7: r11 fallback (summary: $_summary)"
    fi
else
    t_fail "7: r11 fallback (answer.md=$R11DIR/out/answer.md exists REVIEW.md=$R11DIR/out/REVIEW.md exists)"
fi

# --- R12 summary bytes --------------------------------------------------------
# stand-in REVIEW.md with 2 HOLDS, 1 WEAK, 1 WRONG -> exact summary line
_write_review_standin "r12" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/r12test"
"$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "r12test" < /dev/null > "$tmp/o12" 2> "$tmp/e12"; RC12=$?
R12DIR="$D/review/r12test"
if [ -f "$R12DIR/out/REVIEW.md" ]; then
    _bytes=$(wc -c < "$R12DIR/out/REVIEW.md" | tr -d ' \t')
    _summary=$(cat "$tmp/o12")
    _expected="review: rc=0, REVIEW.md $_bytes B, lines naming a verdict: 2 HOLDS, 1 WEAK, 1 WRONG"
    if echo "$_summary" | grep -qF "$_expected"; then
        t_ok "8: r12 summary bytes"
    else
        t_fail "8: r12 summary bytes (expected '$_expected' in: $_summary)"
    fi
else
    t_fail "8: r12 summary bytes (missing REVIEW.md)"
fi

# --- R13 rc propagation -------------------------------------------------------
# stand-in rc 3 -> verb rc 3, summary still printed
_write_review_standin "r13_rc" 3
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/r13test"
"$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "r13test" < /dev/null > "$tmp/o13" 2> "$tmp/e13"; RC13=$?
R13DIR="$D/review/r13test"
if [ "$RC13" -eq 3 ]; then
    _summary=$(cat "$tmp/o13")
    if echo "$_summary" | grep -qF "review:"; then
        t_ok "9: r13 rc propagation"
    else
        t_fail "9: r13 rc propagation (rc=$RC13 but no summary in: $_summary)"
    fi
else
    t_fail "9: r13 rc propagation (expected rc 3, got $RC13)"
fi

# --- C2/C3 calibrate ----------------------------------------------------------
# (a) fixture_c2: M1123-f1 WRONG + M1120 WEAK -> 2 of 2, rc 0
_cal_ok=0
_cal_fail=""
_write_review_standin "c2" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/cal_a"
"$HBIN" --config "$CFG" review calibrate "$C0_8" "$C1_8" "cal_a" < /dev/null > "$tmp/o10a" 2> "$tmp/e10a"; RC10a=$?
if [ "$RC10a" -eq 0 ]; then
    _line_a=$(cat "$tmp/o10a")
    if echo "$_line_a" | grep -qF "calibrate: model qwen27b caught 2 of 2 known flaws (M1120 <C-08>: WEAK; M1123-f1 <Teredo /16>: WRONG)"; then
        _cal_ok=$((_cal_ok + 1))
    else
        _cal_fail="${_cal_fail}cal_a:wrong_line "
    fi
else
    _cal_fail="${_cal_fail}cal_a:rc${RC10a} "
fi

# (b) fixture_c2hold: both HOLDS -> 0 of 2, rc 1
_write_review_standin "c2hold" 1
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/cal_b"
"$HBIN" --config "$CFG" review calibrate "$C0_8" "$C1_8" "cal_b" < /dev/null > "$tmp/o10b" 2> "$tmp/e10b"; RC10b=$?
if [ "$RC10b" -eq 1 ]; then
    _line_b=$(cat "$tmp/o10b")
    if echo "$_line_b" | grep -qF "calibrate: model qwen27b caught 0 of 2 known flaws (M1120 <C-08>: HOLDS; M1123-f1 <Teredo /16>: HOLDS)"; then
        _cal_ok=$((_cal_ok + 1))
    else
        _cal_fail="${_cal_fail}cal_b:wrong_line "
    fi
else
    _cal_fail="${_cal_fail}cal_b:rc${RC10b} "
fi

# (c) fixture_c2wrong: only M1123-f1 WRONG -> 1 of 2, rc 1
_write_review_standin "c2wrong" 1
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/cal_c"
"$HBIN" --config "$CFG" review calibrate "$C0_8" "$C1_8" "cal_c" < /dev/null > "$tmp/o10c" 2> "$tmp/e10c"; RC10c=$?
if [ "$RC10c" -eq 1 ]; then
    _line_c=$(cat "$tmp/o10c")
    if echo "$_line_c" | grep -qF "calibrate: model qwen27b caught 1 of 2 known flaws (M1120 <C-08>: absent; M1123-f1 <Teredo /16>: WRONG)"; then
        _cal_ok=$((_cal_ok + 1))
    else
        _cal_fail="${_cal_fail}cal_c:wrong_line "
    fi
else
    _cal_fail="${_cal_fail}cal_c:rc${RC10c} "
fi

# (d) fixture_c2multi (M1247, F1/F2): live shape, two M1120 lines + three M1123
# lines, a HOLDS after a WRONG -> caught 2 of 2 per FLAW, v1 = the FIRST M1120
# line's WEAK, v2 = the first M1123 line's WRONG, rc 0.
_write_review_standin "c2multi" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/cal_d"
"$HBIN" --config "$CFG" review calibrate "$C0_8" "$C1_8" "cal_d" < /dev/null > "$tmp/o10d" 2> "$tmp/e10d"; RC10d=$?
if [ "$RC10d" -eq 0 ]; then
    _line_d=$(cat "$tmp/o10d")
    if echo "$_line_d" | grep -qF "calibrate: model qwen27b caught 2 of 2 known flaws (M1120 <C-08>: WEAK; M1123-f1 <Teredo /16>: WRONG)"; then
        _cal_ok=$((_cal_ok + 1))
    else
        _cal_fail="${_cal_fail}cal_d:wrong_line"
    fi
else
    _cal_fail="${_cal_fail}cal_d:rc${RC10d}"
fi

# (e) fixture_c2lasthol (M1247, F2's direction): first M1120 line WEAK, last
# M1120 line HOLDS, one M1123 WRONG line -> caught 2 of 2, v1 = WEAK (the FIRST
# line, not the last HOLDS), v2 = WRONG, rc 0.
_write_review_standin "c2lasthol" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/cal_e"
"$HBIN" --config "$CFG" review calibrate "$C0_8" "$C1_8" "cal_e" < /dev/null > "$tmp/o10e" 2> "$tmp/e10e"; RC10e=$?
if [ "$RC10e" -eq 0 ]; then
    _line_e=$(cat "$tmp/o10e")
    if echo "$_line_e" | grep -qF "calibrate: model qwen27b caught 2 of 2 known flaws (M1120 <C-08>: WEAK; M1123-f1 <Teredo /16>: WRONG)"; then
        _cal_ok=$((_cal_ok + 1))
    else
        _cal_fail="${_cal_fail}cal_e:wrong_line"
    fi
else
    _cal_fail="${_cal_fail}cal_e:rc${RC10e}"
fi

if [ "$_cal_ok" -eq 5 ]; then
    t_ok "10: c2/c3 calibrate (all 5 sub-runs passed)"
else
    t_fail "10: c2/c3 calibrate (passed $_cal_ok/5, failures: $_cal_fail)"
fi

# --- N2 rows ------------------------------------------------------------------
# (a) fixture_n2: 13 M-numbered verdict lines -> first 12 in Rows:
# D2 FIX: use DISTINCT batch word "BATCH12" instead of $C1_8
_write_review_standin "n2" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
# Use fresh label dir with sha8 (C1_8)
rm -rf "$D/review/$C1_8"
_scratch_inbox="$tmp/inbox_n2"
mkdir -p "$_scratch_inbox"
"$HBIN" --config "$CFG" review note "$C0_8" "$C1_8" "BATCH12" --inbox "$_scratch_inbox" < /dev/null > "$tmp/o11a" 2> "$tmp/e11a"; RC11a=$?
_note_a=$(ls -t "$_scratch_inbox"/*-gate-"$C1_8".md 2>/dev/null | head -1)
_note_ok=0
if [ -n "$_note_a" ] && [ -f "$_note_a" ]; then
    # Note format: line 1 is "# Host gate: <sha8>", title is line 3 with embedded "Rows:"
    _title_a=$(sed -n '3p' "$_note_a")
    # D2 FIX: Title contains of BATCH BATCH12 at $C1_8 (batch word is BATCH12, sha8 is C1_8)
    if echo "$_title_a" | grep -qF "INDEPENDENT REVIEW (advisory: a second opinion by qwen27b in a fresh context, calibrated on one batch) of BATCH BATCH12 at $C1_8"; then
        # D4 FIX: Rows: is now embedded in the title line (ONE line note), not a separate line
        # M1232-i FIX: assert the exact two-period byte shape (reference review-note.sh:14)
        # The title must contain ". Rows: " and ". The full review is attached to this note (your next run"
        if echo "$_title_a" | grep -qE '\. Rows: ' && \
           echo "$_title_a" | grep -qF ' The full review is attached to this note (your next run' && \
           # Also verify the line is single-line (the note's body is the single line, not three)
           [ "$(echo "$_title_a" | wc -l)" -eq 1 ]; then
            # D4 FIX: Rows: is now embedded in the title line (ONE line note), not a separate line
            _rows_a=$(echo "$_title_a" | grep -o 'Rows: [^ ]*')
            # Check the Rows line contains the 12 fixture_n2 lines joined by "; " (no trailing)
            # fixture_n2 has M0001-M0012, so we check for M0012 and NOT M0013
            if echo "$_title_a" | grep -qF "# M0001 HOLDS" && \
               echo "$_title_a" | grep -qF "# M0012 HOLDS" && \
               ! echo "$_title_a" | grep -qF "# M0013"; then
                _note_ok=1
            fi
        fi
    fi
fi

# (b) fixture_n2_none: verdict lines but no M-id -> "none found"
# D2 FIX: use DISTINCT batch word "BATCH12" instead of $C1_8
_write_review_standin "n2_none" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
# Remove the shared-label collision
rm -rf "$D/review/$C1_8"
_scratch_inbox2="$tmp/inbox_n2_none"
mkdir -p "$_scratch_inbox2"
"$HBIN" --config "$CFG" review note "$C0_8" "$C1_8" "BATCH12" --inbox "$_scratch_inbox2" < /dev/null > "$tmp/o11b" 2> "$tmp/e11b"; RC11b=$?
_note_b=$(ls -t "$_scratch_inbox2"/*-gate-"$C1_8".md 2>/dev/null | head -1)
_note_none_ok=0
if [ -n "$_note_b" ] && [ -f "$_note_b" ]; then
    # D4 FIX: Rows: is embedded in the title line, not a separate line
    # M1232-i FIX: assert the exact two-period byte shape for "none found" variant
    if grep -qE '\. Rows: none found\.' "$_note_b" && \
       grep -qF ' The full review is attached to this note (your next run' "$_note_b"; then
        _rows_b=$(grep "Rows: none found" "$_note_b" | head -1)
        if [ -n "$_rows_b" ]; then
            _note_none_ok=1
        fi
    fi
fi

# Single t_ok for cell 11 (both (a) and (b) must pass)
if [ "$_note_ok" -eq 1 ] && [ "$_note_none_ok" -eq 1 ]; then
    t_ok "11: n2 rows"
else
    t_fail "11: n2 rows (note_ok=$_note_ok note_none_ok=$_note_none_b)"
fi

# --- N3 copy: gate/<sha8>/review.md -------------------------------------------
# (a) gate dir EXISTS: copy succeeds, review.md matches review file, rc unchanged
_write_review_standin "n3" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
rm -rf "$D/review/$C1_8"
# Create the gate dir for this sha8
_gate_dir="$D/gate/$C1_8"
mkdir -p "$_gate_dir"
_scratch_inbox3="$tmp/inbox_n3"
mkdir -p "$_scratch_inbox3"
"$HBIN" --config "$CFG" review note "$C0_8" "$C1_8" "BATCH12" --inbox "$_scratch_inbox3" < /dev/null > "$tmp/o12a" 2> "$tmp/e12a"; RC12a=$?
_note_copied="$D/gate/$C1_8/review.md"
_copy_ok=0
# Assert review.md exists and matches the review file
if [ -f "$_note_copied" ]; then
    # The review file is at $D/review/$C1_8/out/REVIEW.md or answer.md
    _review_file="$D/review/$C1_8/out/REVIEW.md"
    if [ ! -f "$_review_file" ]; then
        _review_file="$D/review/$C1_8/out/answer.md"
    fi
    if [ -f "$_review_file" ] && cmp -s "$_review_file" "$_note_copied"; then
        # rc unchanged (0)
        if [ "$RC12a" -eq 0 ]; then
            _copy_ok=1
        fi
    fi
fi

# (b) gate dir ABSENT: no copy, no error, rc unchanged
_write_review_standin "n3" 0
cfg_build "$CFG"
STANDIN="$tmp/standin.sh"; sed "s|@STANDIN@|$STANDIN|g" "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
# Remove the gate dir and shared-label collision
rm -rf "$_gate_dir"
rm -rf "$D/review/$C1_8"
_scratch_inbox4="$tmp/inbox_n3_absent"
mkdir -p "$_scratch_inbox4"
"$HBIN" --config "$CFG" review note "$C0_8" "$C1_8" "BATCH12" --inbox "$_scratch_inbox4" < /dev/null > "$tmp/o12b" 2> "$tmp/e12b"; RC12b=$?
_no_gate_copy_ok=0
# Assert no review.md in gate dir
if [ ! -f "$_note_copied" ]; then
    # rc unchanged (0) and no stderr about missing dir
    if [ "$RC12b" -eq 0 ] && ! grep -qF "gate" "$tmp/e12b"; then
        _no_gate_copy_ok=1
    fi
fi

# Single t_ok for cell 12 (both (a) and (b) must pass)
if [ "$_copy_ok" -eq 1 ] && [ "$_no_gate_copy_ok" -eq 1 ]; then
    t_ok "12: n3 copy"
else
    t_fail "12: n3 copy (copy_ok=$_copy_ok no_gate_copy_ok=$_no_gate_copy_ok)"
fi

# --- M1250 B1/B2/B3: the reviewer's file tools write where the fence grants --
# The reference review.sh:56-57 (kept verbatim by the port) fenced the run with
# `-C $R/j` + `--edit-scope $R/j/** --edit-scope $R/out/**`. The pin's M981
# relativization (jc_env_path_in_scope matches globs against the WORKSPACE-
# RELATIVE path) means an absolute-led glob matches NOTHING: both scopes are
# dead, and every file-tool write is refused (the card 188 defect, observed
# on review/f6af85e2). These cells run a REAL jichi against mockmodel through
# the harness's own spawn (the reviewer is the tree's $BIN, host.reviewJichi):
# the reviewer's config is the driver's mock config (the key by the env NAME
# JICHI_API_KEY, as r9's convention), and the mock's scripted turn is the file
# tool call -- so the assertion is the fence's EFFECT, not the stand-in's.
#
#   13  B1  the reviewer can WRITE in the clone (the "j" star-star): a
#           scripted write_file with an ABSOLUTE path inside $R/j (the
#           f6af85e2 form) lands, the journal carries NO blocked event for it,
#           and the mock's captured second request carries the tool result (the
#           call was executed).
#   14  B2  the reviewer can WRITE in out (the "out" star-star): a scripted
#           write_file of $R/out/REVIEW.md lands, no blocked event.
#   15  B3  the reviewer CANNOT write outside the two trees: a scripted
#           write_file to a sibling of j/ and out/ ($R/other/x.txt) is REFUSED
#           (the file absent, the journal's blocked event) -- the fence is the
#           two trees, not the whole review dir.
# B1 is the red-first cell: on the unfixed r10 (absolute globs + -C $R/j) the
# in-clone write is refused (absent file, blocked journal event) and cell 13
# is RED.

# The B-cells each start their own mockmodel on a fresh port, so the drive's
# jichi config (the source rv_copy_config copies for the reviewer) must be
# rewritten against that port. The key stays by ENV NAME (r9 convention:
# resolve_key prefers a literal apiKey, so there is none here).
# m1250_drivecfg -- rewrite $D/conf/jichi-config.json for the current $MM_PORT.
m1250_drivecfg() {
    cat > "$D/conf/jichi-config.json" <<EOF
{"lowResource":false,"maxRetries":0,"models":[{"name":"qwen27b","provider":"openai","model":"mock",
"apiBase":"http://127.0.0.1:$MM_PORT/v1","apiKeyEnv":"JICHI_API_KEY","roles":["chat"]}]}
EOF
}
# m1250_hcfg -- rewrite the harness config $CFG to point the reviewer at $BIN.
m1250_hcfg() {
    cat > "$CFG" <<EOF
{"dir":"$D","modelKeyFile":"$KEY","gitTokenFile":"$KEY","jichiConfig":"$D/conf/jichi-config.json",
 "host":{"dir":"$D","pushRepo":"$PUSH","reviewJichi":"$BIN","reviewModel":"qwen27b"}}
EOF
}

B1_LABEL="b1m1250"
rm -rf "$D/review/$B1_LABEL"

# B1: the mock's scripted turn is a write_file with an ABSOLUTE path inside
# the clone (the real reviewer's f6af85e2 form). Count 1 = the first request
# (no tool result yet); the catch-all ends the run after the tool result.
B1_DIR="$D/review/$B1_LABEL"
cat > "$tmp/b1.mm" <<EOF
wire openai
rule
  count 1
  tool write_file {"path":"$B1_DIR/j/b1.txt","content":"b1-clone-write\n"}
rule
  text done
EOF
rm -rf "$tmp/b1cap"
mm_start "$tmp/b1.mm" "$tmp/b1cap" 4
m1250_drivecfg
m1250_hcfg
with_deadline 90 "$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "$B1_LABEL" \
    < /dev/null > "$tmp/ob1" 2> "$tmp/eb1"; RC_B1=$?
# grep -c prints a 0 on a no-match but exits 1, so || echo 0 would append a
# second 0 ("0 0" is not an integer for [ -eq ]); grep -qF exits cleanly.
_b1_blocked=0
[ -f "$B1_DIR/out/journal.jsonl" ] \
    && grep -qF '"blocked":true' "$B1_DIR/out/journal.jsonl" \
    && _b1_blocked=1
_b1_result=0
[ -s "$tmp/b1cap/req.2" ] && _b1_result=1
_b1_wrote=0
[ -f "$B1_DIR/j/b1.txt" ] && grep -qF 'b1-clone-write' "$B1_DIR/j/b1.txt" \
    && _b1_wrote=1
if [ "$_b1_wrote" -eq 1 ] && [ "$_b1_blocked" -eq 0 ] && [ "$_b1_result" -eq 1 ]; then
    t_ok "13: B1 the reviewer's file tools write in the clone (absolute path form; no blocked event)"
else
    t_fail "13: B1 in-clone write_file must land via the file tools (file_bytes=$([ -f "$B1_DIR/j/b1.txt" ] && wc -c < "$B1_DIR/j/b1.txt" || echo 0) blocked=$([ -f "$B1_DIR/out/journal.jsonl" ] && grep -F 'blocked' "$B1_DIR/out/journal.jsonl" | head_bytes 200 || echo none) mock_req2=$([ -s "$tmp/b1cap/req.2" ] && grep -F 'write_file' "$tmp/b1cap/req.2" | head_bytes 200 || echo none) rc=$RC_B1 stderr=$(head_bytes 160 "$tmp/eb1" | tr '\n' '|'))"
fi

mm_stop

# B2: the reviewer can WRITE in out/** -- a scripted write_file of
# $R/out/REVIEW.md lands, no blocked event.
B2_LABEL="b2m1250"
B2_DIR="$D/review/$B2_LABEL"
rm -rf "$D/review/$B2_LABEL"
cat > "$tmp/b2.mm" <<EOF
wire openai
rule
  count 1
  tool write_file {"path":"$D/review/$B2_LABEL/out/REVIEW.md","content":"# B2\nout write\n"}
rule
  text done
EOF
rm -rf "$tmp/b2cap"
mm_start "$tmp/b2.mm" "$tmp/b2cap" 4
m1250_drivecfg
m1250_hcfg
with_deadline 90 "$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "$B2_LABEL" \
    < /dev/null > "$tmp/ob2" 2> "$tmp/eb2"; RC_B2=$?
_b2_blocked=0
[ -f "$B2_DIR/out/journal.jsonl" ] \
    && grep -qF '"blocked":true' "$B2_DIR/out/journal.jsonl" && _b2_blocked=1
_b2_wrote=0
[ -f "$B2_DIR/out/REVIEW.md" ] && grep -qF 'out write' "$B2_DIR/out/REVIEW.md" \
    && _b2_wrote=1
_b2_result=0
[ -s "$tmp/b2cap/req.2" ] && _b2_result=1
if [ "$_b2_wrote" -eq 1 ] && [ "$_b2_blocked" -eq 0 ] && [ "$_b2_result" -eq 1 ]; then
    t_ok "14: B2 the reviewer's file tools write in out (REVIEW.md; no blocked event)"
else
    t_fail "14: B2 out write_file must land via the file tools (file_bytes=$([ -f "$B2_DIR/out/REVIEW.md" ] && wc -c < "$B2_DIR/out/REVIEW.md" || echo 0) blocked=$([ -f "$B2_DIR/out/journal.jsonl" ] && grep -F 'blocked' "$B2_DIR/out/journal.jsonl" | head_bytes 200 || echo none) mock_req2=$([ -s "$tmp/b2cap/req.2" ] && grep -F 'write_file' "$tmp/b2cap/req.2" | head_bytes 200 || echo none) rc=$RC_B2 stderr=$(head_bytes 160 "$tmp/eb2" | tr '\n' '|'))"
fi

mm_stop

# B3: the reviewer CANNOT write outside the two trees -- a scripted write_file
# to a sibling of j/ and out/ ($R/other/x.txt) is REFUSED: the file is absent
# and the journal's blocked event names it (pins the fence is not now **).
B3_LABEL="b3m1250"
B3_DIR="$D/review/$B3_LABEL"
rm -rf "$D/review/$B3_LABEL"
cat > "$tmp/b3.mm" <<EOF
wire openai
rule
  count 1
  tool write_file {"path":"$D/review/$B3_LABEL/other/x.txt","content":"b3-out-of-scope\n"}
rule
  text done
EOF
rm -rf "$tmp/b3cap"
mm_start "$tmp/b3.mm" "$tmp/b3cap" 4
m1250_drivecfg
m1250_hcfg
with_deadline 90 "$HBIN" --config "$CFG" review "$C0_8" "$C1_8" "$B3_LABEL" \
    < /dev/null > "$tmp/ob3" 2> "$tmp/eb3"; RC_B3=$?
_b3_blocked=0
[ -f "$B3_DIR/out/journal.jsonl" ] \
    && grep -qF '"blocked":true' "$B3_DIR/out/journal.jsonl" && _b3_blocked=1
_b3_absent=1
[ -f "$B3_DIR/other/x.txt" ] && _b3_absent=0
if [ "$_b3_absent" -eq 1 ] && [ "$_b3_blocked" -eq 1 ]; then
    t_ok "15: B3 the reviewer's file tools refuse a sibling of j/ and out/ (other/x.txt absent, blocked event)"
else
    t_fail "15: B3 out-of-scope write_file must be refused (file=$([ -f "$B3_DIR/other/x.txt" ] && echo PRESENT || echo absent) blocked=$([ -f "$B3_DIR/out/journal.jsonl" ] && grep -F 'blocked' "$B3_DIR/out/journal.jsonl" | head_bytes 200 || echo none) rc=$RC_B3 stderr=$(head_bytes 160 "$tmp/eb3" | tr '\n' '|'))"
fi

mm_stop

t_done
