#!/bin/sh
# smoke: every fixed-size `char *argv[N]` in src/ is NULL-terminated by a
# pinned convention (M1264, SV:0255, board card [53]).
#
# THE CLASS. M1059's gzip_file_p (the Pi 500 witness): a fixed-size
# `char *argv[N]` handed to a spawn reads `argv[N-1]` as its terminator. If
# the fill assigns `[0..N-2]` and nothing writes `argv[N-1]`, the spawn reads
# one uninitialised stack slot. The three termination conventions the tree
# uses (all 66 of today's declarations verified by hand at 91bb948d7):
#
#   DIRECT      -- passed to jc_proc_capture(argv, ...), whose contract is
#                  include/jc_proc.h "Run argv (NULL-terminated)"; the window
#                  must carry a literal NULL/0 write to a slot
#                  (argv[i] = NULL, argv[N-1] = 0 -- the bare 0 occurs).
#   COUNTER-NULL-- filled by a loop with a counter, terminated by
#                  name[k] = NULL (or an early name[i] = NULL/0).
#   COUNTSPEC   -- handed to a pinned counting helper (jc_hp_git_run,
#                  backlog_git, git_m2) that copies exactly M elements into
#                  its OWN array and appends its own NULL. M > N is a
#                  finding in its own arm (the helper reads past the
#                  caller's array).
#
# The WINDOW: declaration to the next column-0 `}` (the enclosing function's
# end -- the verified convention, pinned on the sample by check 4). A window
# may nest inside another declaration's window (one function, two arrays).
#
# Checks: 1 the census (three routes: the two enumeration routes must agree
# and floor at 66; the third counts the 8 non-digit-literal-size decls),
# 2 the population scan (zero findings expected at this head; its red leg is
# the perturbation, witnessed in the M1264 report), 3 the teeth (the three
# planted shapes under argv_nullterm_fixtures/, each named by the scanner),
# 4 the convention pins, 5 self-hygiene.
#
# A lint, not an audit: an audit finds what it knew to look for, once; this
# finds the class forever. Test-only: no change under src/. The driver never
# invokes $BIN (mutant-sweep.sh's EXCLUDE table carries its word, M1251).
. "$(dirname "$0")/_smoke.sh"

t_plan 5
tmp=$(smoke_tmp)
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# ---- the scanner ------------------------------------------------------------
# argv_scan DIR -> one line per fixed-literal argv declaration under DIR
# (*.c), sorted:
#   <file>:<line> <name>[<N>] <CONVENTION> <status>
# with status "terminated (...)" or "UNTERMINATED: <reason>". The file prefix
# is the path as given on the command line (so a fixture run says
# argv_nullterm_fixtures/direct_no_null.c, a population run says src/main.c).
argv_scan() {
    _as_dir=$1
    [ -d "$_as_dir" ] && {
        find "$_as_dir" -name '*.c' -type f 2>/dev/null | sort | while read -r _as_f; do
            awk -f "$tmp/argv_nullterm_scan.awk" "$_as_f"
        done
    }
}

cat > "$tmp/argv_nullterm_scan.awk" <<'AWKEOF'
{ lines[NR] = $0 }
END {
  for (L = 1; L <= NR; L++) {
    s = lines[L]
    if (s !~ /^[ \t]*(const[ \t]+)?char[ \t]*\*argv[0-9]*[ \t]*[\[][ \t]*[0-9]+\][ \t]*;/) continue
    sub(/^[ \t]*/, "", s)
    name = s
    sub(/^[^(]*\* */, "", name)
    sub(/\[.*$/, "", name)
    m = s
    sub(/^.*[\[]/, "", m)
    sub(/\].*$/, "", m)
    N = m + 0
    E = 0
    for (i = L + 1; i <= NR; i++) if (lines[i] == "}") { E = i; break }
    if (E == 0) E = NR
    handoff = 0; M = 0; vcnt = 0
    lit = 0; var = 0; fillv = 0
    for (i = L; i <= E; i++) {
      w = lines[i]
      if (w ~ /^[ \t]*(\/\*|\*|\/\/)/) continue   # pure comment lines
      if (handoff == 0 && (w ~ /jc_hp_git_run[ \t]*\(/ || w ~ /backlog_git[ \t]*\(/ || w ~ /git_m2[ \t]*\(/)) {
        if (w ~ name "[ \t]*,[ \t]*[0-9]+[ \t]*(,|\\))") {
          if (match(w, name "[ \t]*,[ \t]*[0-9]+")) {
            # M is the number AFTER the comma: the array name itself may
            # carry digits (argv2, argv4) and would pollute a bare digit
            # strip.
            t = substr(w, RSTART, RLENGTH)
            sub(/^[^,]*, */, "", t)
            gsub(/[^0-9]/, "", t)
            handoff = 1; M = t + 0
          }
        } else if (w ~ name "[ \t]*,[ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*(,|\\))") {
          handoff = 1; vcnt = 1
        }
      }
      if (!lit && w ~ name "[ \t]*[\\[][0-9]+\\][ \t]*=[ \t]*(NULL|0)([;]|$)") lit = 1
      if (!var && w ~ name "[ \t]*[\\[][A-Za-z_][A-Za-z0-9_]*\\][ \t]*=[ \t]*NULL") var = 1
      # The counter's index may be post-incremented (name[k++] = ...): the
      # ++ sits BETWEEN the index and the bracket's close.
      if (!fillv && w ~ name "[ \t]*[\\[][A-Za-z_][A-Za-z0-9_]*(\\+\\+)?\\][ \t]*(=|\\+\\+)") fillv = 1
    }
    if (handoff) {
      conv = "COUNTSPEC"
      if (vcnt) msg = "terminated (COUNTSPEC handoff, variable count)"
      else if (M > N) msg = "UNTERMINATED: COUNTSPEC handoff count " M " exceeds declared size " N
      else msg = "terminated (COUNTSPEC handoff count " M " <= " N ")"
    } else if (lit) {
      conv = "DIRECT"; msg = "terminated (literal slot NULL/0)"
    } else if (var) {
      conv = "COUNTER-NULL"; msg = "terminated (counter slot)"
    } else if (fillv) {
      # Filled by a counter (name[k++] = ...) but nothing wrote the
      # terminator: the COUNTER-NULL shape, missing its own terminator.
      conv = "COUNTER-NULL"
      msg = "UNTERMINATED: the counter fill never wrote " name "[k] = NULL (convention COUNTER-NULL expected)"
    } else {
      conv = "DIRECT"
      msg = "UNTERMINATED: no NULL/0 written to any " name " slot in the window (convention DIRECT expected)"
    }
    print FILENAME ":" L " " name "[" N "] " conv " " msg
  }
}
AWKEOF

# ---- 1: the census -- three routes -------------------------------------------
# Route A: grep -nE over the *.c sources (find|xargs, NOT `grep -r
# --include=` -- the GNU flag was silently ignored on OpenBSD and walked the
# built tree, ctx_estimate_lint's finding). Route B: per-file awk of the same
# shape. The two must agree, and each must floor at 66 -- today's exact count
# (a growth of the population is not red; the two-route equality is the age
# detector). Route C: the NON-digit-literal-size declarations -- route A's
# digit bracket excludes them by construction, so a third enumeration counts
# them; exactly 8 exist at this head (the M1264 note pins the list), and a
# new macro-sized array anywhere in src/ is a finding.
ca=$(find src -name '*.c' -type f 2>/dev/null \
     | xargs "$G" -nE '^[ \t]*(const )?char \*argv[0-9]*[ \t]*[\[][ \t]*[0-9]+\];' 2>/dev/null \
     | "$G" -c .)
cb=0
for _cf in $(find src -name '*.c' -type f 2>/dev/null | sort); do
    _cn=$(awk '/^[ \t]*(const )?char \*argv[0-9]*[ \t]*[\[][ \t]*[0-9]+\];[ \t]*$/ {c++} END{print c+0}' "$_cf")
    cb=$((cb + _cn))
done
nonlit=$(find src -name '*.c' -type f 2>/dev/null \
         | xargs "$G" -nE '^[ \t]*(const )?char \*argv[0-9]*[ \t]*[\[][A-Za-z0-9_ +]+\];' 2>/dev/null \
         | "$G" -vE '[\[][ \t]*[0-9]+[ \t]*\];' | "$G" -c .)
if [ "$ca" = "$cb" ] && [ "$ca" -ge 66 ] && [ "$nonlit" = "8" ]; then
    t_ok "census: routes A/B agree at $ca fixed-literal argv decls (floor 66), non-literal-size route C exactly 8"
else
    t_fail "census: route A (grep)=$ca, route B (per-file awk)=$cb (want equal, >= 66), route C (non-digit-literal-size)=$nonlit (want exactly 8):
$(find src -name '*.c' -type f 2>/dev/null \
     | xargs "$G" -nE '^[ \t]*(const )?char \*argv[0-9]*[ \t]*[\[][A-Za-z0-9_ +]+\];' 2>/dev/null \
     | "$G" -vE '[\[][ \t]*[0-9]+[ \t]*\];')
A disagreement between A and B is an extraction bug -- fix it, never lower the floor; a new macro-sized array is a finding, not a floor to raise"
fi

# ---- 2: the population scan ---------------------------------------------------
# Every one of the 66 declarations must be terminated under one of the three
# conventions. At this head the hand verification found ZERO findings -- the
# check's red leg is the perturbation (the M1059 class, witnessed in the
# M1264 report), teeth style. A finding names file:line name[N] and the
# convention expected; a finding on a site verified terminated means the
# scanner's window or classification is wrong, not the tree.
pop=$(argv_scan src)
pop_count=$(printf '%s\n' "$pop" | "$G" -c .)
pop_find=$(printf '%s\n' "$pop" | "$G" 'UNTERMINATED' || true)
if [ -z "$pop_find" ]; then
    # Zero findings AND a shrunken population: the census (C1) counts with
    # its own regexes and would not see this. A narrowed scanner decl regex
    # (dropped alternative, stricter whitespace) would shrink the population
    # silently and the scan would still say everything is terminated.
    if [ "$pop_count" -lt 66 ]; then
        t_fail "population scan: zero findings but the scanner saw only $pop_count decls (want >= 66) -- its decl regex no longer reaches the census population, and a finding it could no longer see looks exactly like this green"
    else
        t_ok "population scan: all $pop_count fixed-literal argv decls terminated (0 findings; scanner population >= 66)"
    fi
else
    t_fail "population scan: $(printf '%s\n' "$pop_find" | "$G" -c .) unterminated argv decl(s) -- each names the file:line, the array, and the convention it expects:
$pop_find"
fi

# ---- 3: the teeth -- the planted fixtures ------------------------------------
# The scanner run against the fixture dir must report EACH planted shape by
# its exact name -- the "prove the instrument can fire" cell. A scanner that
# goes green on the fixtures has never seen its own class.
fix=$(argv_scan tests/smoke/argv_nullterm_fixtures)
t3=""; missing=""
# (a) DIRECT array missing its NULL: named by the declaration.
printf '%s\n' "$fix" | "$G" -q '^tests/smoke/argv_nullterm_fixtures/direct_no_null\.c:[0-9]* argv\[4\] DIRECT UNTERMINATED' \
    || missing="$missing direct_no_null"
# (b) COUNTER-NULL array that fills to the last slot, never terminated: the
# counter slot is written, so the missing terminator is the convention's own.
printf '%s\n' "$fix" | "$G" -q '^tests/smoke/argv_nullterm_fixtures/counter_no_null\.c:[0-9]* argv\[4\] COUNTER-NULL UNTERMINATED' \
    || missing="$missing counter_no_null"
# (c) COUNTSPEC call with M > N: the helper would read past the caller's array.
printf '%s\n' "$fix" | "$G" -q '^tests/smoke/argv_nullterm_fixtures/countspec_over\.c:[0-9]* argv\[4\] COUNTSPEC UNTERMINATED.*exceeds declared size' \
    || missing="$missing countspec_over"
# (d) the clean file: NO FINDING may land on it (the scanner prints one line
# per declaration, terminated or not -- findings are the UNTERMINATED ones).
if printf '%s\n' "$fix" | "$G" 'UNTERMINATED' | "$G" -q 'clean_ok\.c'; then
    t3="$t3 clean_ok produced findings"
fi
if [ -z "$missing" ] && [ -z "$t3" ]; then
    t_ok "fixture teeth: all three planted shapes reported by exact name, clean_ok silent"
else
    t_fail "fixture teeth: missing report(s) for:$missing${t3:+ --}$t3
scanner output:
$fix
a scanner green on the fixtures is a scanner that has never seen its own class"
fi

# ---- 4: the convention pins -----------------------------------------------------
# (i) the DIRECT pin: include/jc_proc.h still carries the NULL-terminated
# contract (the pin that makes DIRECT real).
# (ii) the countspec helper floor: at least 2 of the 3 pinned names are
# still defined (jc_hp_git_run plus backlog_git or git_m2) -- an unpinned
# countspec helper would be a finding the scanner cannot name.
# (iii) the column-0 convention, sampled over EVERY universe file (27): the
# file's column-0 `}` count must reach its column-0 `{` count, and every
# declaration must see a column-0 `}` before EOF -- a violation means the
# window rule mis-scopes, which is a finding.
if "$G" -q 'argv (NULL-terminated)' include/jc_proc.h; then
    _t4=""
else
    _t4=" (the jc_proc.h NULL-terminated contract line is missing)"
fi
helpers=$("$G" -cE '^(jc_hp_git_run|backlog_git|git_m2)[ \t]*\(' \
         src/harness/jc_harness_push.c src/harness/jc_hp_backlog.c 2>/dev/null \
         | "$G" -v ':0' | "$G" -c .)
if [ -z "$_t4" ] && [ "$helpers" -ge 2 ]; then
    _t4=""
else
    _t4="$_t4 (countspec helper definitions: $helpers, want >= 2)"
fi
# (iii) needs the universe's file list: the files the census route A saw.
_univ=$(find src -name '*.c' -type f 2>/dev/null \
        | xargs "$G" -lE '^[ \t]*(const )?char \*argv[0-9]*[ \t]*[\[][ \t]*[0-9]+\];' 2>/dev/null \
        | sort)
viol=""
if [ -n "$_univ" ]; then
    for _uf in $_univ; do
        viol="$viol$(awk '{
            lines[NR] = $0
            if ($0 == "{") o++
            if ($0 == "}") c++
            if ($0 ~ /^[ \t]*(const[ \t]+)?char[ \t]*\*argv[0-9]*[ \t]*[\[][ \t]*[0-9]+\][ \t]*;/) d[NR] = 1
        }
        END {
            if (c < o) print FILENAME ": " o " column-0 opens but only " c " column-0 closes"
            for (L in d) {
                f2 = 0
                for (i = L + 1; i <= NR; i++) if (lines[i] == "}") { f2 = 1; break }
                if (!f2) print FILENAME ":" L " declaration has no column-0 close after it"
            }
        }' "$_uf")"
    done
fi
if [ -z "$_t4" ] && [ -z "$viol" ]; then
    t_ok "convention pins: the jc_proc.h contract, >= 2 countspec helpers, col-0 braces on all $(printf '%s\n' "$_univ" | "$G" -c .) universe files"
else
    t_fail "convention pins failed:$_t4${viol:+ -- column-0 convention violations:
$viol} -- the scanner's window rule would mis-scope"
fi

# ---- 5: self-hygiene -----------------------------------------------------------
# portability_lint check 36 (the M1262-f lesson): the /usr/bin/grep this
# driver uses must be the guarded G= form, and the guard must be present in
# THIS file -- a new driver's own cells being green proves nothing about the
# lints that scan it.
# The absolute path is assembled from two literals at RUNTIME, because
# check 36's own awk flags any NON-comment line that names it except the G=
# assignment itself, and these lines are not the assignment (the same
# two-literal idea as smoke_identity's "pty""drive"). A plain 'a' 'b' with a
# space is two WORDS; the printf is one word and the concatenation below is
# adjacent, which is what POSIX sh glues.
_gA=$(printf '%s%s' 'G=/usr/' 'bin/grep')
self=$(dirname "$0")
if "$G" -q '^[ \t]*'"$_gA"'$' "$self/argv_nullterm_lint.sh" \
   && "$G" -qF '[ -x "$G" ] || G=grep' "$self/argv_nullterm_lint.sh"; then
    t_ok "self-hygiene: the absolute-grep guard is the G= + fallback pair in this driver"
else
    t_fail "self-hygiene: the $_gA + '[ -x \"$G\" ] || G=grep' fallback pair is missing from this driver (portability_lint check 36)"
fi

t_done
