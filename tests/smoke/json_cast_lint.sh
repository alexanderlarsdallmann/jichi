#!/bin/sh
# smoke: no out-of-range integer cast of an untrusted JSON double (A-02, M1077).
#
# THE DEFECT. A model or server can send a JSON number the target type cannot
# hold -- {"limit":1e10} -- and a plain cast of that double to int/long is
# UNDEFINED BEHAVIOUR: UBSan reports "1e+10 is outside the range of
# representable values of type 'int'" (measured end-to-end at
# src/tools/tool_util.c:123, the tu_arg_int path, on a SAN build), x86-64
# silently reads INT_MIN, and a zig-cc build traps and aborts. The helpers that
# make the conversion defined (jc_json_clamp_int/long/uint/size, M1077 part 1)
# are already in src/json/jc_json.c; the 117 pre-sweep sites (measured on head
# bd00035b, M1077 part 1) have been converted, and this lint keeps the tree
# from ever introducing a bare cast again.
#
# UNIVERSE, stated (the M305 rule): every .c and .h file under src/. It is
# enumerated with find -name '*.c'/'*.h' | xargs -- /dev/null, NOT grep --include
# (a GNU flag BSD grep silently drops; the project idiom, _smoke.sh
# smoke_srcfiles, is the find|xargs form). The two forbidden shapes, both
# extracted with the gate's own tool (/usr/bin/grep -rnE, the project rule):
#
#   P1  an integer cast applied directly to a JSON number reader --
#       (int|long|unsigned int|unsigned long|jc_size) on jc_json_get_num*
#   P2  an (int|long) cast applied directly to a node's ->valuedouble field
#
# A sweep (M1077 part 2, a LATER wave) converts every P1/P2 site to the clamp
# helpers. THIS is part 1: the helpers are in, the sweep has not run, so the
# unfixed tree still carries 117 of them (100 of P1 + 17 of P2, confirmed on
# head bd00035b in LOG-3 run 0091). The driver is therefore RED BY DESIGN right
# now: the floor (MAX_HITS below) is 117, the count IS 117, and the check that
# demands a clean tree fails with the count and the file:line list. That red is
# the instrument the sweep wave works against; when it lands the lead flips
# MAX_HITS to 0 (a one-line change) and the same driver goes green.
#
# WHAT IS AND IS NOT CHECKED:
#   checked  -- the two cast shapes above, anywhere in src/'s .c/.h.
#   NOT checked -- a cast that goes through a helper (jc_json_clamp_*) is the
#                  FIX and matches neither pattern; a cast of a jichi-written,
#                  in-range value is not this class. The sweep decides per-site
#                  which clamp a call takes; this lint only forbids the bare
#                  cast the sweep replaces.
. "$(dirname "$0")/_smoke.sh"

t_plan 7
tmp=$(smoke_tmp)
root="$SMOKE_ROOT"
# /usr/bin/grep only with its fallback (portability_lint check 36; the merged-/usr
# is a Debian-10 thing, Debian 9 has /bin/grep). In an agent session bare grep can
# be a shell function, so the absolute path is used -- guarded, as the other drivers.
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# THE FLOOR. MAX_HITS is the count the tree is allowed to carry.
#   117 pre-sweep (measured on head bd00035b, M1077 part 1) -> the clean-tree
#       check was red by design: the 117 hits were exactly the sites the sweep
#       would convert, and the red was the evidence it had not run yet.
#   0 now (post-sweep, M1077 part 2) -> the driver asserts a clean tree, and
#       check 4 still pins the count so a NEW cast added later fails loudly
#       instead of being absorbed into a loosened floor.
MAX_HITS=0

# The two patterns, in single quotes (BRE/ERE metacharacters stay literal).
# P1 casts a jc_json_get_num* call; P2 casts a ->valuedouble field access.
p1='\((int|long|unsigned (int|long)|jc_size)\) *jc_json_get_num'
p2='\((int|long)\) *[A-Za-z_][A-Za-z_0-9]*->valuedouble'

# scan PAT DIR... -> file:line hits of PAT, .c/.h only, via find|xargs.
# find enumerates (portable, no --include); xargs runs the gate's own tool on
# the named files, /dev/null guaranteeing an operand and a path prefix.
scan() {
    _sp_pat="$1"; shift
    find "$@" -type f \( -name '*.c' -o -name '*.h' \) 2>/dev/null \
        | xargs "$G" -nE "$_sp_pat" /dev/null 2>/dev/null
}

# --- 1: the matcher is alive (a floor under the ground truth) -----------------
# A lint that matches nothing passes while checking nothing (the M285
# discipline). Prove both patterns on a planted file, and prove a clamp-helper
# call and a spaced/jc_size variant are seen where they must be.
mkdir -p "$tmp/planted"
printf 'int a = (int)jc_json_get_num(o, "k", 0.0);\n'            > "$tmp/planted/cast.c"
printf 'long b = (long)n->valuedouble;\n'                        >> "$tmp/planted/cast.c"
printf 'int c = jc_json_clamp_int(jc_json_get_num(o, "k", 0.0));\n' >> "$tmp/planted/cast.c"
printf 'jc_size d = (jc_size) jc_json_get_num(o, "k", 0.0);\n'   >> "$tmp/planted/cast.c"
_np1=$(scan "$p1" "$tmp/planted" | grep -c .)
[ -n "$_np1" ] || _np1=0
_np2=$(scan "$p2" "$tmp/planted" | grep -c .)
[ -n "$_np2" ] || _np2=0
# The planted file has 4 lines: (int)get_num (P1), (long)->valuedouble (P2),
# the clamp helper (must match NEITHER), and (jc_size) get_num (P1, the spaced
# form). So P1 sees 2, P2 sees 1, and the clamp is spared.
if [ "$_np1" -eq 2 ] && [ "$_np2" -eq 1 ]; then
    t_ok "the matcher flags both cast shapes and spares the clamp helper"
else
    t_fail "matcher is broken (P1 planted hits $_np1/2, P2 $_np2/1) -- every \
count below is meaningless. A lint that cannot catch a planted cast is a lint \
that cannot catch a real one."
fi

# --- 2: the universe is non-empty ---------------------------------------------
_ns=$(find "$root/src" -type f \( -name '*.c' -o -name '*.h' \) 2>/dev/null | wc -l | tr -d '[:space:]')
[ -n "$_ns" ] || _ns=0
if [ "$_ns" -ge 100 ]; then
    t_ok "scanning $_ns .c/.h files under src/"
else
    t_fail "only $_ns .c/.h files found under src/ (floor 100) -- the find \
broke or src/ moved; this driver would then be checking nothing."
fi

# The extraction: every P1/P2 hit in src/, one file:line each, de-duplicated.
_hits=$( { scan "$p1" "$root/src"; scan "$p2" "$root/src"; } | sort -u )
_n=$(printf '%s\n' "$_hits" | grep -c .)
[ -n "$_n" ] || _n=0

# --- 3: the tree is clean -- RED BY DESIGN until the sweep lands --------------
# THE INSTRUMENT. It demands a clean tree (n == 0). Pre-sweep the tree carries
# the 117 sites M1077 part 2 (the sweep) will convert, so this FAILS now -- that
# failure IS the red-first evidence: "hits present, sweep not done" is not green
# until the sweep lands and the count drops to 0. The message carries the count
# AND the file:line head, so a reader sees both how many remain and which.
#
# THE ONE-LINE FLIP: when the sweep wave lands, the lead changes nothing here --
# this check already wants 0, and the count IS 0. (MAX_HITS in check 4 is the
# pre-sweep floor the sweep works against; it does not gate this check.)
if [ "$_n" -eq 0 ]; then
    t_ok "no out-of-range int/long cast of an untrusted JSON double (clean tree)"
else
    t_fail "$_n untrusted-JSON double->int/long cast(s) in src/ remain -- each is \
undefined behaviour on an out-of-range double (UBSan: \"1e+10 is outside the \
range of representable values of type 'int'\").
This is the A-02 instrument, RED BY DESIGN pre-sweep (M1077 part 1): the \
$_n hits are exactly the sites M1077 part 2 (the sweep) converts to the \
jc_json_clamp_* helpers -- they are floored at $MAX_HITS in check 4 and must \
reach 0 when the sweep lands. The full enumeration (the sweep wave works from
it, grouped per file in the report):
$_hits
Convert the listed sites to the clamps (see src/json/jc_json.h); do not cast."
fi

# --- 4: the count is EXACTLY the floor -- the universe has not moved ----------
# MAX_HITS is the PRE-SWEEP universe: 117, confirmed on head bd00035b (LOG-3 run
# 0091). It is a FLOOR on the count, not a permission to fail check 3: while the
# tree is unfixed the count must be EXACTLY 117, so a sweep that runs early, or a
# cast added/deleted outside the sweep, is caught instead of read as progress.
#   if [ $n -ne $MAX_HITS ] -> "the universe moved (sweep happened or new casts
#   appeared)"
# After the sweep wave the count is 0 and MAX_HITS flips to 0 in the SAME commit
# that lands it, so this stays an exact pin. It is a one-line change: MAX_HITS.
if [ "$_n" -ne "$MAX_HITS" ]; then
    t_fail "the universe moved (sweep happened or new casts appeared): count is \
$_n, the floor is $MAX_HITS. Before the sweep the tree must carry exactly \
$MAX_HITS sites for the red-first to be honest; re-measure and set MAX_HITS to \
the real number (0 once the sweep lands), or the count is lying about what the \
sweep is owed."
else
    t_ok "the count is exactly the post-sweep floor ($_n) -- the tree is clean \
and stays floored so a new bare cast fails loudly (M1077 sweep landed)"
fi

# --- 5-7: P3, the cast of a LOCAL double (the threadwork review, F28) ----------
# THE DEFECT. P1 and P2 above forbid an integer cast applied DIRECTLY to a JSON
# reader or to ->valuedouble. A cast one statement later matches neither:
#
#     double code = jc_json_get_num(err, "code", 0.0);
#     ...
#     (long)code
#
# and that is the same undefined behaviour for the same number from outside. A
# sanitizer found four such sites on 2026-11-27 (an untrusted project config's
# iteration cap, a config's timeouts, an MCP server's error code, --deadline),
# and reading found thirteen more: a model server's usage numbers, a model's
# argument to a user-defined tool, a session file, a run journal, a calibration
# file. This lint said itself that it did not check the shape.
#
# P3: an integer cast applied to a NAME that the same file declares as a double
# (a local, a parameter, a second name of one declaration), in every .c file
# under src/ except src/json/ (the clamp helpers themselves: their casts are
# behind the guards that make them defined). Comments and string contents are
# masked. The matcher is one awk program, run per file in two passes, with no
# interval expression; it gives the same lines under gawk, mawk and busybox awk.
#
# NOT every hit is a defect: a cast inside a range test is defined. Those are
# named below, each with its line as it stands and the guard that bounds it.
# An entry whose line is gone fails check 7, so the list cannot rot.
#
# NOT CHECKED, said plainly: a cast of an EXPRESSION over struct fields
# ((int)(e->tokens_used * 100.0 / e->budget_tokens)), a cast of a double
# function's RESULT ((long)jc_now_seconds()), and a double declared in another
# file. The first two shapes were searched by hand on 2026-11-28.
cat > "$tmp/p3.awk" <<'P3AWK'
# p3.awk FILE FILE -- pass 1 collects the names FILE declares as a double; pass 2 prints
# every line that applies an integer cast to one of them. Comments and string contents are
# masked first. No interval expressions (an old mawk has none).
FNR == 1 { pass++; inc = 0 }
{
    line = $0
    # The fast path: a line outside a comment that holds neither a comment
    # opener nor a string needs no masking, and that is most lines.
    if (!inc && index(line, "/*") == 0 && index(line, "\"") == 0) { nomask = 1 } else { nomask = 0 }
}
!nomask {
    out = ""; i = 1; n = length(line)
    while (i <= n) {
        if (inc) {
            j = index(substr(line, i), "*/")
            if (j == 0) { i = n + 1 } else { i += j + 1; inc = 0 }
            continue
        }
        if (substr(line, i, 2) == "/*") { inc = 1; i += 2; continue }
        c = substr(line, i, 1)
        if (c == "\"") {
            i++
            while (i <= n) {
                d = substr(line, i, 1)
                if (d == "\\") { i += 2; continue }
                if (d == "\"") { i++; break }
                i++
            }
            out = out "\"\""
            continue
        }
        out = out c; i++
    }
    line = out
}
pass == 1 {
    s = " " line
    while (match(s, /[^A-Za-z0-9_]double[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
        # Where this match ends, kept BEFORE the inner match below: a match()
        # that fails sets RSTART to 0 and RLENGTH to -1, and "the rest of s"
        # taken from those is all of s again, for ever.
        adv = RSTART + RLENGTH
        t = substr(s, RSTART, RLENGTH); sub(/^.*double[ \t]+/, "", t); names[t] = 1
        rest = substr(s, adv)
        while (match(rest, /^[ \t]*(=[^,;)]*)?,[ \t]*[A-Za-z_][A-Za-z0-9_]*/)) {
            adv2 = RSTART + RLENGTH
            u = substr(rest, RSTART, RLENGTH); sub(/^.*,[ \t]*/, "", u)
            if (u == "double" || u == "int" || u == "long" || u == "const" || u == "char" || u == "struct" || u == "unsigned" || u == "jc_size" || u == "size_t" || u == "void" || u == "short" || u == "float") break
            names[u] = 1
            rest = substr(rest, adv2)
        }
        s = substr(s, adv)
    }
    next
}
pass == 2 {
    s = line
    while (match(s, /\((unsigned long|unsigned int|unsigned|long|int|jc_size|size_t|time_t)\)[ \t]*\(?[ \t]*[A-Za-z_][A-Za-z0-9_]*/)) {
        adv = RSTART + RLENGTH
        t = substr(s, RSTART, RLENGTH); nm = t; sub(/^.*[^A-Za-z0-9_]/, "", nm)
        after = substr(s, adv, 1)
        if ((nm in names) && after != "(") {
            txt = $0; sub(/^[ \t]+/, "", txt)
            print FILENAME ":" FNR ":" txt
            break
        }
        s = substr(s, adv)
    }
}
P3AWK

# p3_scan DIR -- every P3 line of the .c files under DIR, as "path:line:text".
p3_scan() {
    find "$1" -name '*.c' -print | sort | while IFS= read -r _p3f; do
        awk -f "$tmp/p3.awk" "$_p3f" "$_p3f"
    done
}

# The lines that are DEFINED, each named with its guard. "file|the line, trimmed".
cat > "$tmp/p3.allow" <<'P3ALLOW'
src/chat/jc_envelope.c|*out = (long)v;
src/harness/jc_harness_drive.c|*tick = (int)tv;
src/harness/jc_hp_pagestretch.c|ip = (unsigned long)d;             /* floor for d >= 0 */
src/platform/jc_snprintf.c|ip = (unsigned long)d;
src/platform/jc_snprintf.c|digit = (int)frac;
src/tools/jc_parallel.c|*out = (int)d;
src/tools/jc_parallel.c|if (r < (double)LONG_MAX && (double)(long)v == v) {
src/tools/jc_parallel.c|jc_snprintf(buf, cap, "%ld", (long)v);
src/util/jc_relay.c|return (long)sum;   /* defined: 0 < sum < JC_RELAY_PROMPT_MAX */
src/util/jc_sound.c|long secs = (long)ts;
P3ALLOW
# Why each is defined (read on 2026-11-28):
#   jc_envelope.c     three lines above: !(v >= 0.0 && v <= (double)(LONG_MAX / 4)) returns
#   jc_harness_drive.c inside "tv > 0 && tv < 2147483647.0"
#   jc_hp_pagestretch.c NaN, a negative and a value over 4294967295 are handled just above
#   jc_snprintf.c     inside "d <= (double)ULONG_MAX"; and a digit in 0..9
#   jc_parallel.c     bounded two lines above; and inside "r < (double)LONG_MAX"
#   jc_relay.c        behind "!(sum > 0.0) return 0" and "sum >= JC_RELAY_PROMPT_MAX return"
#   jc_sound.c        jichi's own clock (jc_now_seconds), not a number from outside
# Ten since 2026-12-04: jc_hp_backlog.c's line (a time zone offset from difftime, in minutes)
# went with the stamp's fix, which computes the offset in whole seconds and casts no double.
P3_ALLOWED=10

# --- 5: the P3 matcher is alive, and spares what it must --------------------------
mkdir -p "$tmp/p3fix/a" "$tmp/p3fix/b"
cat > "$tmp/p3fix/a/x.c" <<'EOF'
static long f(const cJSON *o, double par)
{
    double code = jc_json_get_num(o, "code", 0.0);
    double a = 1.0, second = 2.0;
    int count = 3;
    /* a comment that says (long)code must not count */
    const char *s = "nor a string with (long)code in it";
    long n1 = (long)code;
    long n2 = (int)second;
    long n3 = (unsigned long)par;
    long n4 = (long)(code + 1.0);
    long ok1 = jc_json_clamp_long(code);
    long ok2 = (long)count;
    return n1 + n2 + n3 + n4 + ok1 + ok2 + (s != 0) + (a > 0.0);
}
EOF
cat > "$tmp/p3fix/b/y.c" <<'EOF'
static long g(void)
{
    int code = 7;       /* the same NAME, an int in THIS file */
    return (long)code;
}
EOF
_p3n=$(p3_scan "$tmp/p3fix" | grep -c .)
_p3w=$(p3_scan "$tmp/p3fix" | cut -d: -f2 | tr '\n' ' ')
if [ "$_p3n" -eq 4 ] && [ "$_p3w" = "8 9 10 11 " ]; then
    t_ok "the P3 matcher flags a cast of a local double, of a second name of a declaration, of a double parameter and of an expression that begins with one (4 lines), and spares a comment, a string, the clamp helper, an int, and the same name declared an int in another file"
else
    t_fail "the P3 matcher is broken: it flags $_p3n line(s) of the planted file at lines '$_p3w' (want 4, at '8 9 10 11 '): every check below would pass on nothing, or fail on everything"
fi

# --- 6: no P3 line outside the named list ---------------------------------------------
p3_scan "$root/src" | grep -v "^$root/src/json/" | sed "s|^$root/||" > "$tmp/p3.hits"
: > "$tmp/p3.bad"
while IFS= read -r _p3l; do
    _p3file=${_p3l%%:*}
    _p3rest=${_p3l#*:}; _p3text=${_p3rest#*:}
    if ! grep -qxF "$_p3file|$_p3text" "$tmp/p3.allow"; then
        printf '%s\n' "$_p3l" >> "$tmp/p3.bad"
    fi
done < "$tmp/p3.hits"
_p3bad=$(grep -c . "$tmp/p3.bad")
if [ "$_p3bad" -eq 0 ]; then
    t_ok "no integer cast of a local double outside the $P3_ALLOWED lines that are named with their guard ($(grep -c . "$tmp/p3.hits") P3 line(s) in src/, src/json/ apart)"
else
    t_fail "$_p3bad integer cast(s) of a local double that no guard was named for -- a number from outside that the type cannot hold is undefined behaviour there; use jc_json_clamp_long / jc_json_clamp_int, or name the guard in this lint: $(tr '\n' '|' < "$tmp/p3.bad" | head_bytes 1800)"
fi

# --- 7: the named list is exact -----------------------------------------------------
_p3gone=""
while IFS= read -r _p3a; do
    [ -n "$_p3a" ] || continue
    _p3af=${_p3a%%|*}; _p3at=${_p3a#*|}
    if ! grep -F "$_p3af:" "$tmp/p3.hits" | cut -d: -f3- | grep -qxF "$_p3at"; then
        _p3gone="$_p3gone $_p3af"
    fi
done < "$tmp/p3.allow"
_p3na=$(grep -c . "$tmp/p3.allow")
if [ -z "$_p3gone" ] && [ "$_p3na" -eq "$P3_ALLOWED" ]; then
    t_ok "each of the $P3_ALLOWED named lines is still in the tree as it was read, so each name still stands for the guard beside it"
else
    t_fail "the list of defined casts has drifted: $_p3na entries (want $P3_ALLOWED); no longer a P3 line of its file:$_p3gone -- a line that changed must be read again before its name is kept"
fi

t_done
