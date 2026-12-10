#!/bin/sh
# smoke lint: the architecture rig tells a compiler's fault from jichi's, shows
# the error and not a command, and gets a libcurl it can link (the review of
# 2026-11-24, P85; supervisor/0066 and 0067, from 0.15.1's verification).
#
# WHY THIS EXISTS. Three things went wrong in one sweep, and each was the rig's:
#
#   * zig 0.17.1 for big-endian ARM hard-float passes the FIRST variadic double
#     with its words swapped at -O0 (right at -O2, right with soft-float, right
#     with gcc). jichi's default build passes no -O, so the armeb row failed 75
#     checks on one host and died of an illegal instruction on another, and the
#     row blamed "the unit suite". scripts/vadouble.c is the probe; a row whose
#     probe says WRONG is built with OPT=-O2 and says so.
#   * `grep 'error' build.log | head -1` printed the compile COMMAND, because
#     every compile line carries -Werror. The row showed a command where its
#     error should be. rig_first_error asks for the compiler's and the linker's
#     own forms.
#   * scripts/minimal-curl.sh built libcurl.a without position-independent
#     code, and the Makefile links -pie by default: every driven build failed
#     at the link on most targets ("recompile with -fPIC"), unseen for two
#     months because the driven sweep had not been run.
#
# UNIVERSE -- scripts/tier-v-arch.sh, scripts/minimal-curl.sh, scripts/vadouble.c.
#   1  rig_first_error, taken from the rig and run on a REAL failing log's first
#      lines: it prints the linker's error. The old extract, run on the same
#      lines, prints the compile command (the instrument: the fixture has the
#      trap in it). With no diagnostic in the log it falls back to make's line.
#   2  no build log in the rig is searched with a bare `grep 'error'` any more
#   3  the rig builds the probe at -O0 and hands its verdict to all three builds
#   4  the libcurl recipe builds position-independent objects
# NOT CHECKED -- that the probe finds the bug (it needs zig and an emulator: the
# rig itself reports it per row), nor that a driven sweep is green.
# Compiles nothing and runs no jichi (hence *_lint.sh).
. "$(dirname "$0")/_smoke.sh"

t_plan 4
tmp=$(smoke_tmp)
RIG="$SMOKE_ROOT/scripts/tier-v-arch.sh"
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# The first lines of the log of a driven build for riscv64 against a libcurl.a
# without -fPIC, as the linker and make wrote them on 2026-11-27 (the compile
# line shortened in the middle, its start and its -Werror kept).
cat > "$tmp/fail.log" <<'EOF'
zig cc -target riscv64-linux-musl -std=c89 -pedantic -DJC_HAVE_VSNPRINTF -Wall -Wextra -Werror -fPIE -c src/main.c -o src/main.o
ld.lld: error: relocation R_RISCV_HI20 cannot be used against symbol 'Curl_cmalloc'; recompile with -fPIC
>>> defined in /tmp/p/lib/libcurl.a(libcurl_la-easy.o)
make: *** [Makefile:1204: jichi] Error 1
EOF
cat > "$tmp/quiet.log" <<'EOF'
zig cc -target riscv64-linux-musl -std=c89 -pedantic -Wall -Wextra -Werror -fPIE -c src/main.c -o src/main.o
make: *** [Makefile:1204: jichi] Error 1
EOF

# --- 1: the extract, by effect ---------------------------------------------------
sed -n '/^rig_first_error() {$/,/^}$/p' "$RIG" > "$tmp/fn.sh"
old=$("$G" 'error' "$tmp/fail.log" | head -1)
if [ -s "$tmp/fn.sh" ]; then
    . "$tmp/fn.sh"
    new=$(rig_first_error "$tmp/fail.log")
    fallback=$(rig_first_error "$tmp/quiet.log")
else
    new="(the rig has no rig_first_error)"; fallback=""
fi
case "$old" in "zig cc "*) _trap=1 ;; *) _trap=0 ;; esac
case "$new" in "ld.lld: error: relocation"*) _new=1 ;; *) _new=0 ;; esac
case "$fallback" in "make: ***"*) _fb=1 ;; *) _fb=0 ;; esac
if [ "$_trap" -eq 1 ] && [ "$_new" -eq 1 ] && [ "$_fb" -eq 1 ]; then
    t_ok "rig_first_error prints the linker's error from a real failing log (the old extract printed the compile command), and make's own line when there is no diagnostic"
else
    t_fail "on the failing log the rig's extract printed: $(printf '%s' "$new" | head_bytes 120)
   wanted the line that starts 'ld.lld: error: relocation'. Fallback on a log without a diagnostic: '$(printf '%s' "$fallback" | head_bytes 60)' (want make's line).
   The old extract on the same log: $(printf '%s' "$old" | head_bytes 60) (it must be the compile command, or this fixture proves nothing: $_trap)."
fi

# --- 2: no bare grep for the word on a build log ------------------------------------
loose=$(sed 's/^[[:space:]]*#.*//' "$RIG" | "$G" -n -E "grep( -E)? '[^']*error[^']*' [^|]*build" | cut -d: -f1 | tr '\n' ',' | sed 's/,$//')
if [ -z "$loose" ]; then
    t_ok "no build log in the rig is searched with a bare grep for the word error"
else
    t_fail "a build log is still searched for the bare word (lines $loose of tier-v-arch.sh): every compile line carries -Werror, so the first hit is a command. Use rig_first_error."
fi

# --- 3: the probe, and its verdict in every build -------------------------------------
probe_c=0; [ -f "$SMOKE_ROOT/scripts/vadouble.c" ] && probe_c=1
probe_o0=$("$G" -c -E 'zig cc .*-O0 .*vadouble\.c' "$RIG")
with_opt=$(sed 's/^[[:space:]]*#.*//' "$RIG" | "$G" -c -E '(\$_opt|\$\{_opt:-\}) (run_tests )?jichi >')
makes=$(sed 's/^[[:space:]]*#.*//' "$RIG" | "$G" -c -E 'make CC="zig cc -target ')
if [ "$probe_c" -eq 1 ] && [ "$probe_o0" -ge 1 ] && [ "$makes" -ge 3 ] && [ "$with_opt" -eq "$makes" ]; then
    t_ok "the rig builds scripts/vadouble.c at -O0, and all $makes of its builds take the probe's verdict (\$_opt)"
else
    t_fail "the compiler probe is not wired: scripts/vadouble.c present $probe_c (want 1); built at -O0 on $probe_o0 line(s) (want >= 1); $with_opt of $makes 'make CC=\"zig cc -target ...\"' lines carry \$_opt (want all, and at least 3: the two unit builds and the driven one)."
fi

# --- 4: the libcurl recipe is position-independent ---------------------------------------
if sed 's/^[[:space:]]*#.*//' "$SMOKE_ROOT/scripts/minimal-curl.sh" | "$G" -q -e '--with-pic'; then
    t_ok "scripts/minimal-curl.sh configures libcurl with --with-pic"
else
    t_fail "scripts/minimal-curl.sh does not pass --with-pic: the Makefile links -pie by default (HARDEN=1), and a libcurl.a without position-independent code fails that link ('recompile with -fPIC')."
fi

t_done
