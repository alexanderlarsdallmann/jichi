#!/bin/sh
# smoke lint: a fenced block in docs/reading/ that claims to come from a file
# must still be in that file, line for line (M508).
#
# WHY THIS EXISTS. reading_refs_lint.sh holds the guides' ANCHORS to the tree
# (`file.c:function` must resolve; line numbers are banned outright) and
# deliberately skips fenced blocks: "excerpts ... may legitimately show elided
# or historical code". That exemption was right while the guides quoted almost
# nothing -- 3 C blocks across 22 chapters. The trace chapters (Tsuiseki)
# quote for a living: source, and the artifacts of a recorded run. An
# unchecked quote is the worst kind of rot, because it is the most convincing
# thing on the page.
#
# THE CONVENTION. Tag the opening fence with the file the block came from:
#
#     ```c src/chat/jc_message.c:jc_history_add_tool_result
#     ```jsonl docs/reading/traces/tool-round/expected/stdout.jsonl
#
# The tag is the language, then the path, optionally `:function`. Untagged
# blocks (pseudo code, shell sessions, invented examples) are ignored -- this
# lint is opt-in per block, because "every block must be verbatim" would ban
# the pseudo code the beginner guide is built on.
#
# WHAT IS CHECKED: the path exists; a named function is defined-or-used there;
# every line of the block that is not blank and not an elision marker (a line
# whose only content is `...`, `/* ... */` or `# ...`) appears VERBATIM as a
# line of that file.
#
# ALSO CHECKED, since M509: that a `:function` tag names the function the block
# is actually IN -- not merely a function that exists in the file. This check
# was written because an audit found three tags that named the wrong one (the
# callee instead of the caller, `path_cmp` for a `qsort` call inside
# `render_listing`), all of which the name-exists rule passed. A tag is a
# navigation instruction; one that sends the reader to the wrong function is
# worse than none, because they will believe it.
#
# WHAT IS NOT CHECKED, stated rather than implied (the M305 rule): order,
# adjacency, and context. Ten lines that each exist somewhere in the file pass
# even if the code was reordered between them, and a quoted `}` matches
# trivially. This catches the rot that actually happens -- a renamed
# identifier, a reworded comment, a re-taken trace artifact -- and it cannot
# tell you the excerpt still MEANS what the prose says it means. A reader has
# to do that (docs/TEST_INTEGRITY.md).
#
# Runs no jichi and compiles nothing (hence *_lint.sh).
. "$(dirname "$0")/_smoke.sh"

t_plan 6
tmp=$(smoke_tmp)

# The count at M509 (all four Tsuiseki chapters). A floor exists so a broken
# extraction fails loudly instead of reporting OK over zero blocks -- two
# empty sets agree perfectly (the M295 lesson).
FLOOR=41

guides=$(ls "$SMOKE_ROOT/docs/reading/"*.md 2>/dev/null)
nfiles=$(printf '%s\n' "$guides" | grep -c .)
if [ "$nfiles" -ge 2 ]; then
    t_ok "scanning $nfiles reading-guide files for tagged quotes"
else
    t_fail "no reading guides found under docs/reading/ -- layout moved?"
fi

# --- extraction --------------------------------------------------------------
# One line per tagged block in $tmp/index (doc, doc line, tag, body file), the
# block's lines in $tmp/b<N>.
: > "$tmp/index"
nb=0
for g in $guides; do
    nb=$(awk -v OUT="$tmp" -v F="$g" -v NB="$nb" '
        function is_repo_path(p) {
            return p ~ /^(src|include|tests|docs|examples|man|editors)\//
        }
        /^```/ {
            if (state != 0) { state = 0; next }
            info = substr($0, 4)
            n = split(info, a, /[ \t]+/)
            if (n >= 2 && is_repo_path(a[2])) {
                NB++
                state = 1
                body = OUT "/b" NB
                printf "%s\t%d\t%s\t%s\n", F, FNR, a[2], body >> (OUT "/index")
            } else {
                state = 2
            }
            next
        }
        state == 1 { print >> body }
        END { print NB }
    ' "$g")
done
if [ "$nb" -ge "$FLOOR" ]; then
    t_ok "found $nb tagged quote block(s) (floor $FLOOR)"
else
    t_fail "found only $nb tagged quote blocks (floor $FLOOR) -- the extraction broke; fix it rather than the floor"
fi

# --- 3: the tags resolve -----------------------------------------------------
: > "$tmp/badtags"
while IFS="$(printf '\t')" read -r df dl tag bf; do
    path=${tag%%:*}
    fn=${tag#*:}
    [ "$fn" = "$tag" ] && fn=""
    if [ ! -f "$SMOKE_ROOT/$path" ]; then
        printf '%s:%s: tagged path does not exist: %s\n' "$df" "$dl" "$path" >> "$tmp/badtags"
        continue
    fi
    if [ -n "$fn" ] && ! grep -q "$fn(" "$SMOKE_ROOT/$path"; then
        printf '%s:%s: %s not found in %s (renamed?)\n' "$df" "$dl" "$fn" "$path" >> "$tmp/badtags"
    fi
done < "$tmp/index"
if [ ! -s "$tmp/badtags" ]; then
    t_ok "every quote tag names a file that exists"
else
    t_fail "unresolvable quote tag(s) ($(grep -c . "$tmp/badtags")):"
    sed 's/^/# /' "$tmp/badtags" | head -10
fi

# --- 4: the quoted lines are still there -------------------------------------
: > "$tmp/stale"
while IFS="$(printf '\t')" read -r df dl tag bf; do
    path=${tag%%:*}
    [ -f "$SMOKE_ROOT/$path" ] || continue
    [ -f "$bf" ] || continue
    while IFS= read -r line; do
        bare=$(printf '%s' "$line" | tr -d ' 	')
        case "$bare" in
            ''|'...'|'/*...*/'|'#...') continue ;;
        esac
        if ! grep -Fqx -- "$line" "$SMOKE_ROOT/$path"; then
            printf '%s:%s: not in %s: %s\n' "$df" "$dl" "$path" \
                "$(printf '%s' "$line" | head_bytes 90)" >> "$tmp/stale"
        fi
    done < "$bf"
done < "$tmp/index"
if [ ! -s "$tmp/stale" ]; then
    t_ok "every tagged quote is still verbatim in its file"
else
    t_fail "stale quote line(s) ($(grep -c . "$tmp/stale")):"
    sed 's/^/# /' "$tmp/stale" | head -12
fi

# --- 5: a :function tag names the function the block is IN ------------------
# For the block's first quotable line, every place that line occurs in the file
# is walked back to the nearest column-0 definition; the tag must match one of
# them. Any-occurrence rather than first-occurrence deliberately: a line like
# `    if (path == NULL) {` occurs in several functions and the block may quote
# any of them, so demanding the first would report a defect that is not there.
#
# M1294: the per-block logic is factored into _rql_check_quote_tag so the
# fixture cells in check 6 run the SAME mechanism end-to-end cannot (SMOKE_ROOT
# is this tree, FLOOR gates the extraction above). The target reaches awk
# through ENVIRON: `awk -v target=` processes its value through awk's
# backslash-escape rules, so a first line carrying `\\` is halved to one
# backslash and `$0 == target` can never match it (the run-0202 witness,
# /tmp/l3-repro2: file 2, `read -r` reader 2, `awk -v` 1, ENVIRON 2). The -v
# program is kept verbatim as channel "v" so cell C1 can stay red-first.
# _rql_occ_defs CHANNEL PATH -- the enclosing definition line for every
# occurrence of $rql_target in PATH, through CHANNEL (e = ENVIRON, v = -v).
_rql_occ_defs() {
    if [ "$1" = v ]; then
        awk -v target="$rql_target" '
            /^[A-Za-z_][A-Za-z0-9_ \t*]*\(/ { def = $0 }
            $0 == target { print def }
        ' "$2"
    else
        TARGET="$rql_target" awk '
            /^[A-Za-z_][A-Za-z0-9_ \t*]*\(/ { def = $0 }
            $0 == ENVIRON["TARGET"] { print def }
        ' "$2"
    fi
}
# _rql_check_quote_tag CHANNEL df dl tag srcfile bodyfile badfile -- the one
# tagged block that checks 1-4 indexed at df:dl: if tag is path:fn, find the
# body's first quotable line (blanks and elision markers skipped, B3) and the
# nearest column-0 definition of EVERY occurrence (any-occurrence, B2); if it
# names none of them, append a finding to badfile.
_rql_check_quote_tag() {
    rql_ch=$1; rql_df=$2; rql_dl=$3; rql_tag=$4
    rql_path=$5; rql_bf=$6; rql_bad=$7
    rql_fn=${rql_tag#*:}
    [ "$rql_fn" = "$rql_tag" ] && return 0
    [ -f "$rql_path" ] || return 0
    [ -f "$rql_bf" ] || return 0
    rql_target=""
    while IFS= read -r rql_line; do
        rql_bare=$(printf '%s' "$rql_line" | tr -d ' 	')
        case "$rql_bare" in
            ''|'...'|'/*...*/'|'#...') continue ;;
        esac
        rql_target=$rql_line
        break
    done < "$rql_bf"
    [ -n "$rql_target" ] || return 0
    if _rql_occ_defs "$rql_ch" "$rql_path" \
      | sed 's/(.*//; s/[^A-Za-z0-9_]*$//; s/.*[^A-Za-z0-9_]//' \
      | grep -qx "$rql_fn"
    then
        :
    else
        printf '%s:%s: %s is not the function this block sits in\n' \
            "$rql_df" "$rql_dl" "$rql_tag" >> "$rql_bad"
    fi
}
: > "$tmp/misplaced"
while IFS="$(printf '\t')" read -r df dl tag bf; do
    _rql_check_quote_tag e "$df" "$dl" "$tag" "$SMOKE_ROOT/${tag%%:*}" "$bf" "$tmp/misplaced"
done < "$tmp/index"
if [ ! -s "$tmp/misplaced" ]; then
    t_ok "every :function tag names the function its block is in"
else
    t_fail "misplaced tag(s) ($(grep -c . "$tmp/misplaced")):"
    sed 's/^/# /' "$tmp/misplaced" | head -10
fi

# --- 6: M1294 cells C1-C4 -- the target channel ---------------------------------
# The end-to-end above runs on this tree (SMOKE_ROOT), so the cells run
# _rql_check_quote_tag against $tmp fixtures: the SAME per-block mechanism
# check 5 uses (the factoring is the red-first device; the assertions are the
# note's). "v" is the pre-fix channel, kept verbatim; "e" is the fix.
l3="$tmp/l3"
mkdir -p "$l3/src/chat"
# alpha()'s first line is backslash-free; beta()'s first quotable line carries
# two backslashes (the driver's `read -r` hands them on intact).
cat > "$l3/src/chat/fake.c" <<'EOF'
int alpha(int x)
{
    return x + 1;
}

static int beta(const char *s)
{
    if (s && *s == '\\') {
        return 1;
    }
    return 0;
}
EOF
# C2: the same fixture with beta's first line backslash-free.
cat > "$l3/src/chat/fake2.c" <<'EOF'
int alpha(int x)
{
    return x + 1;
}

static int beta(const char *s)
{
    if (s && *s) {
        return 1;
    }
    return 0;
}
EOF
# C4: the backslash line in alpha first and beta second.
cat > "$l3/src/chat/fake4.c" <<'EOF'
int alpha(int s)
{
    if (s && *s == '\\') {
        return 1;
    }
    return 0;
}

static int beta(const char *s)
{
    if (s && *s == '\\') {
        return 1;
    }
    return 0;
}
EOF
# The block bodies, byte for byte the extraction at :88 would hand on.
cat > "$l3/body-bs" <<'EOF'
    if (s && *s == '\\') {
EOF
cat > "$l3/body-plain" <<'EOF'
    if (s && *s) {
EOF
l3cells=0
# C1: the false positive. The -v channel halves `\\` and reports the CORRECT
# :beta tag misplaced (the RED line of the run-0202 finding); the ENVIRON
# channel names beta and the report is empty.
: > "$l3/bad-c1-v"; _rql_check_quote_tag v notes.md 12 "src/chat/fake.c:beta" "$l3/src/chat/fake.c" "$l3/body-bs" "$l3/bad-c1-v"
: > "$l3/bad-c1-e"; _rql_check_quote_tag e notes.md 12 "src/chat/fake.c:beta" "$l3/src/chat/fake.c" "$l3/body-bs" "$l3/bad-c1-e"
l3c1v=$(grep -c . "$l3/bad-c1-v"); l3c1e=$(grep -c . "$l3/bad-c1-e")
sed 's/^/# C1 -v: /' "$l3/bad-c1-v"
if [ "$l3c1v" -ge 1 ] && [ "$l3c1e" -eq 0 ]; then
    :
else
    l3cells=$((l3cells + 1))
    printf '# C1 FAIL: -v channel found %s (want >=1), ENVIRON channel found %s (want 0)\n' "$l3c1v" "$l3c1e"
fi
# C2: the control. Backslash-free first line: no finding on EITHER channel
# (the ENVIRON channel is behaviour-equivalent where -v was never wrong).
: > "$l3/bad-c2-v"; _rql_check_quote_tag v notes.md 20 "src/chat/fake2.c:beta" "$l3/src/chat/fake2.c" "$l3/body-plain" "$l3/bad-c2-v"
: > "$l3/bad-c2-e"; _rql_check_quote_tag e notes.md 20 "src/chat/fake2.c:beta" "$l3/src/chat/fake2.c" "$l3/body-plain" "$l3/bad-c2-e"
l3c2v=$(grep -c . "$l3/bad-c2-v"); l3c2e=$(grep -c . "$l3/bad-c2-e")
if [ "$l3c2v" -eq 0 ] && [ "$l3c2e" -eq 0 ]; then
    :
else
    l3cells=$((l3cells + 1))
    printf '# C2 FAIL: -v channel found %s, ENVIRON channel found %s (want 0, 0)\n' "$l3c2v" "$l3c2e"
fi
# C3: M508 -- a genuine misplacement must still fire, on BOTH channels. The
# backslash block tagged :alpha names the function it is not in.
: > "$l3/bad-c3-v"; _rql_check_quote_tag v notes.md 12 "src/chat/fake.c:alpha" "$l3/src/chat/fake.c" "$l3/body-bs" "$l3/bad-c3-v"
: > "$l3/bad-c3-e"; _rql_check_quote_tag e notes.md 12 "src/chat/fake.c:alpha" "$l3/src/chat/fake.c" "$l3/body-bs" "$l3/bad-c3-e"
l3c3v=$(grep -c . "$l3/bad-c3-v"); l3c3e=$(grep -c . "$l3/bad-c3-e")
sed 's/^/# C3 -v: /' "$l3/bad-c3-v"
if [ "$l3c3v" -ge 1 ] && [ "$l3c3e" -ge 1 ]; then
    :
else
    l3cells=$((l3cells + 1))
    printf '# C3 FAIL: -v channel found %s, ENVIRON channel found %s (want >=1, >=1)\n' "$l3c3v" "$l3c3e"
fi
# C4: a genuine second occurrence is still found (any-occurrence, B2). The
# backslash line occurs in alpha first and beta second; tagged :beta, the
# ENVIRON channel must pass.
: > "$l3/bad-c4-e"; _rql_check_quote_tag e notes.md 30 "src/chat/fake4.c:beta" "$l3/src/chat/fake4.c" "$l3/body-bs" "$l3/bad-c4-e"
l3c4e=$(grep -c . "$l3/bad-c4-e")
if [ "$l3c4e" -eq 0 ]; then
    :
else
    l3cells=$((l3cells + 1))
    printf '# C4 FAIL: ENVIRON channel found %s (want 0): ' "$l3c4e"
    sed 's/^/# C4: /' "$l3/bad-c4-e"
fi
if [ "$l3cells" -eq 0 ]; then
    t_ok "M1294 cells C1-C4: the target reaches awk backslash-safe (ENVIRON)"
else
    t_fail "$l3cells M1294 cell(s) failed (C1 red-first false positive, C2 control, C3 real misplacement, C4 any-occurrence):"
    sed 's/^/# /' "$l3/bad-c1-v" "$l3/bad-c1-e" "$l3/bad-c2-v" "$l3/bad-c2-e" "$l3/bad-c3-v" "$l3/bad-c3-e" "$l3/bad-c4-e" | head -10
fi

t_done
