#!/bin/sh
# smoke lint: a make above the tier does not reach the makes its drivers start.
#
# WHY (F46). make hands the variables of its command line down to every make
# below it, through MAKEFLAGS in the environment, whatever stands between: a
# shell, the runner, a driver. 22 drivers of this tier call make (for flags,
# for a dry run, for a build in a copy). So what such a driver judged depended
# on how the tier had been started:
#   - a nightly run started the tier with `make SAN=1 CC=clang EXTRA_DEFS=-g
#     smoke`. o2_unit_stage asks `make -n -B WERROR=1 CC=gcc OPT=-O2 test` for
#     "the gate's flags" and got the gate's flags PLUS the sanitizer's; its
#     checks 3 and 4 failed every night, on flags no gate uses (2026-11-29 on);
#   - `make cov-smoke FAULT=1` did the same to it with FAULT=1 (2026-12-03);
#   - `make ci` runs the tier as `$(MAKE) WERROR=1 smoke`, so in the gate every
#     driver's inner make inherited WERROR=1 and whatever was given to `make ci`,
#     and a driver run alone inherited nothing. Two answers to one question.
# One root: _smoke.sh, which every driver sources first, removes what a make
# above has put into the environment. A driver's makes then see what the driver
# passes them and nothing else, however the tier was started.
#
# HOW IT IS SHOWN. An outer make is started with two variables on its command
# line (and CC). Its recipe runs (a) a bare shell that starts an inner make, and (b) THIS
# driver in probe mode, which has sourced _smoke.sh and starts the same inner
# make. The inner make prints what it sees.
#
# CHECKED
#   1  the instrument: through the bare shell the inner make DOES see the outer
#      make's variables (so this make hands them down, and check 2 can fail)
#   2  through a driver it sees neither of them, and the driver's environment
#      holds no MAKEFLAGS, MFLAGS or MAKELEVEL
#   3  the control: a variable the driver itself passes to its make arrives
#      (clearing what was inherited must not swallow what is given)
#   4  the toolchain stays: CC given to the make above is in the driver's
#      environment and is what the driver's make uses, since that is how a
#      system without a `cc` runs the tier (M458)
#   5  the strictness stays: WERROR given to the make above is in the driver's
#      environment and is what the driver's make sees. `make ci` runs the tier
#      as `$(MAKE) WERROR=1 smoke`; a driver that builds (release_mode builds
#      the whole agent in a copy) compiles with -Werror in the gate for that
#      reason alone, and passes no WERROR of its own. The first form of F46's
#      fix removed it with everything else: measured 2026-12-03, release_mode
#      compiled 195 of 199 files with -Werror before it and 2 after
# One of the two probe values holds a space, so that a quoted value does not
# make the name extraction see a second variable.
# NOT CHECKED -- a variable exported by hand into the environment before the
# tier is started (CC=clang sh tests/smoke/run.sh): that is the caller's word,
# not a make's, and is left alone.
. "$(dirname "$0")/_smoke.sh"

if [ "${JC_MAKE_INHERIT_PROBE:-}" = 1 ]; then
    # Probe mode: what a driver's environment and a driver's make see.
    echo "DRIVER-ENV MAKEFLAGS=[${MAKEFLAGS-unset}] MFLAGS=[${MFLAGS-unset}] MAKELEVEL=[${MAKELEVEL-unset}]"
    echo "DRIVER-MAKE $("$JC_MAKE_INHERIT_MK" -s -f "$JC_MAKE_INHERIT_SHOW" show 2>&1)"
    echo "DRIVER-GIVEN $("$JC_MAKE_INHERIT_MK" -s -f "$JC_MAKE_INHERIT_SHOW" show JC_PROBE_B=given 2>&1)"
    echo "DRIVER-CC env=[${CC-unset}] make: $("$JC_MAKE_INHERIT_MK" -s -f "$JC_MAKE_INHERIT_SHOW" showcc 2>&1)"
    echo "DRIVER-WERROR env=[${WERROR-unset}] make: $("$JC_MAKE_INHERIT_MK" -s -f "$JC_MAKE_INHERIT_SHOW" showw 2>&1)"
    exit 0
fi

t_plan 5
tmp=$(smoke_tmp)
MK=$(smoke_make)
SELF="$SMOKE_DIR/make_inherit_lint.sh"

printf 'show:\n\t@echo "A=[$(JC_PROBE_A)] B=[$(JC_PROBE_B)]"\nshowcc:\n\t@echo "CC=[$(CC)]"\nshoww:\n\t@echo "WERROR=[$(WERROR)]"\n' > "$tmp/show.mk"
{
    printf 'outer:\n'
    printf '\t@echo "BARE $$(%s -s -f %s show 2>&1)"\n' "$MK" "$tmp/show.mk"
    printf '\t@JC_MAKE_INHERIT_PROBE=1 JC_MAKE_INHERIT_MK=%s JC_MAKE_INHERIT_SHOW=%s sh %s\n' "$MK" "$tmp/show.mk" "$SELF"
} > "$tmp/outer.mk"
( cd "$tmp" && "$MK" -s -f "$tmp/outer.mk" outer JC_PROBE_A=from-above 'JC_PROBE_B=from above' CC=jc-probe-cc WERROR=1 < /dev/null ) > "$tmp/out" 2>&1
bare=$(sed -n 's/^BARE //p' "$tmp/out")
denv=$(sed -n 's/^DRIVER-ENV //p' "$tmp/out")
dmake=$(sed -n 's/^DRIVER-MAKE //p' "$tmp/out")
dgiven=$(sed -n 's/^DRIVER-GIVEN //p' "$tmp/out")
dcc=$(sed -n 's/^DRIVER-CC //p' "$tmp/out")
dwe=$(sed -n 's/^DRIVER-WERROR //p' "$tmp/out")

# --- 1 ---------------------------------------------------------------------------
if [ "$bare" = "A=[from-above] B=[from above]" ]; then
    t_ok "the instrument: a make started from a recipe's bare shell inherits the outer make's variables ($bare)"
else
    t_fail "the instrument does not fire: through a bare shell the inner make printed [$bare] (want A=[from-above] B=[from above]) -- this make hands nothing down, so check 2 would be green over nothing: $(head -3 "$tmp/out" | tr '\n' '|' | cut -c1-200)"
fi

# --- 2 ---------------------------------------------------------------------------
if [ "$dmake" = "A=[] B=[]" ] && [ "$denv" = "MAKEFLAGS=[unset] MFLAGS=[unset] MAKELEVEL=[unset]" ]; then
    t_ok "a driver's make sees nothing of the make above the tier, and the driver's environment holds no MAKEFLAGS, MFLAGS or MAKELEVEL"
else
    t_fail "a make above the tier reaches a driver's make: the driver's make printed [$dmake] (want A=[] B=[]); the driver's environment: [$denv] -- what a driver judges then depends on how the tier was started (F46)"
fi

# --- 3 ---------------------------------------------------------------------------
if [ "$dgiven" = "A=[] B=[given]" ]; then
    t_ok "CONTROL: a variable the driver passes to its own make arrives ($dgiven)"
else
    t_fail "CONTROL: the driver passed JC_PROBE_B=given to its make, which printed [$dgiven] (want A=[] B=[given])"
fi

# --- 4 ---------------------------------------------------------------------------
if [ "$dcc" = "env=[jc-probe-cc] make: CC=[jc-probe-cc]" ]; then
    t_ok "the toolchain stays: CC given to the make above reaches the driver and the driver's make ($dcc)"
else
    t_fail "CC=jc-probe-cc was given to the make above the tier; the driver saw [$dcc] (want env=[jc-probe-cc] make: CC=[jc-probe-cc]) -- a system that runs the tier with \`make CC=gcc smoke\` because it has no cc would lose its compiler in every driver"
fi

# --- 5 ---------------------------------------------------------------------------
if [ "$dwe" = "env=[1] make: WERROR=[1]" ]; then
    t_ok "the strictness stays: WERROR=1 given to the make above reaches the driver and the driver's make ($dwe)"
else
    t_fail "WERROR=1 was given to the make above the tier; the driver saw [$dwe] (want env=[1] make: WERROR=[1]) -- the gate runs the tier as \`make WERROR=1 smoke\`, and a driver that builds in a copy then builds WITHOUT -Werror in the gate: a warning in the release build no longer fails anything"
fi
t_done
