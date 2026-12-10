#!/bin/sh
# smoke: the rig lint for this tier -- the sh analog of tests/e2e/
# rig_lint.py ("prefer a lint to an audit", docs/TEST_INTEGRITY.md).
# Mechanically enforces the invariants every smoke driver must hold:
#
#   1. sources _smoke.sh (no ad-hoc rigs beside the shared lib)
#   2. has a reachable t_fail path (a driver that cannot fail is not a test)
#   3. no python3 / nc / curl / /dev/tcp (the tier's whole point, and no
#      ad-hoc network mocks beside mockmodel)
#   4. no bashisms: `local`, `[[` (strict POSIX sh, like tests/e2e/run.sh).
#      `[[` is matched only when NOT followed by ':' -- `[[:space:]]` is a
#      POSIX character class, not bash's test keyword, and forbidding it
#      rejected valid POSIX sh (this file's own line below uses one).
#   5. runs "$BIN", never a bare `jichi` (harness parity: test the binary
#      under test, not whatever is on PATH) -- pure lints (*_lint.sh)
#      exempt, they scan files instead of running the binary
#   6. one driver, one tier (M210, R3): no tests/e2e/<name>.py may exist
#      for a tests/smoke/<name>.sh -- duplicated coverage drifts, and
#      drift makes one copy a lie
#   7. machine-profile determinism (M272): auto-lite on a low-RAM machine
#      resolves toolProfile auto -> core, silently unadvertising every
#      non-core tool -- a scripted mock still calls it, the fence refuses
#      it, and the driver fails on THAT machine only. So a driver whose
#      mock scripts a non-core tool must pin the profile: use write_config
#      (pinned in _smoke.sh) or carry an explicit toolProfile in its own
#      config. Found the expensive way on the V2e 256 MB guest, one
#      driver per guest-run (ask, then websearch).
#   8. machine-profile determinism, the root (M272): the tool profile is
#      only one of lite's effects (subagent depth 0 broke subagent_itercap
#      the same way) -- so every inline driver config must pin
#      "lowResource": false outright; write_config carries the pin for
#      everyone else. Requires the M272 tri-state (explicit config false
#      vetoes auto-lite), which this tier forced into the product.
#   9. a config-less PTY driver must pass --no-lite: with no config to
#      carry the pin, auto-lite still fires on a small machine -- its
#      startup notice contains "] " and satisfies a prompt expect early
#      (sessions_footprint on the V2e guest), and the lean profile
#      reshapes the TUI under test.
#  10. every tests/tools/*.c with a --deadline scales it by the shared
#      tt_timeout_mult (M273). An unscaled deadline layer fails a HEALTHY
#      run on slow silicon and lies about the cause: mockmodel's own
#      watchdog exited mid-run on the V2f guest, the driver hung on a reply
#      that could never come, and raising the expect budget -- a different
#      layer -- changed nothing across three attempts.
#  10b. `with_deadline` -- the SHELL deadline layer -- scales too (M465).
#      It was the fourth layer and the largest: 210 call sites across 124
#      drivers, each a fixed bound, guarding exactly the slowest calls in
#      the tier. Checked FUNCTIONALLY (does the deadline actually get
#      longer?) rather than by grepping for the variable, and two-sided:
#      the same command must die at mult 1 and survive at mult 9, so the
#      check cannot pass by doing nothing.
#  27. run.sh's smoke_home isolation block carries the ambient-identity
#      scrub (card 23, M1237): without it, a fixture commit that forgets
#      -c user.name/-c user.email passes in-container and fails at the
#      host gate's smoke ~30 min into make ci.
#  28. no unescaped backtick inside a double-quoted t_ok/t_fail/t_skip message
#      (REL-0160d): the shell runs the text as a command while it builds the
#      message. FreeBSD sh stops the whole driver on `done ...` (harness_repin
#      aborted at 19 of 23 checks); dash runs it silently and drops the text.
#  29. the tooth for 28: its rule still catches a real backtick pair and
#      passes an escaped one.
#
# EXEMPT: _smoke.sh (the lib itself), run.sh (the runner), this file.
. "$(dirname "$0")/_smoke.sh"

t_plan 29

drivers=""
for f in "$SMOKE_DIR"/*.sh; do
    case "$(basename "$f")" in
        _smoke.sh|run.sh|smoke_lint.sh) continue ;;
    esac
    drivers="$drivers $f"
done

if [ -z "$drivers" ]; then
    t_fail "no drivers found to lint"
    t_fail "-"
    t_fail "-"
    t_fail "-"
    t_fail "-"
    t_done
fi

bad=""
for f in $drivers; do
    grep -q '_smoke\.sh"' "$f" || bad="$bad $(basename "$f")"
done
if [ -z "$bad" ]; then
    t_ok "every driver sources _smoke.sh"
else
    t_fail "not sourcing _smoke.sh:$bad"
fi

bad=""
for f in $drivers; do
    grep -q 't_fail' "$f" || bad="$bad $(basename "$f")"
done
if [ -z "$bad" ]; then
    t_ok "every driver can actually fail (has a t_fail path)"
else
    t_fail "no t_fail path:$bad"
fi

# The property is that the tier does not RUN these -- that is what lets it pass
# on a 256 MB board and on four kernels, and what CONTRIBUTING.md advertises.
# `python3` was matched as flat text while `nc`/`curl` beside it were already
# matched in COMMAND POSITION, and the difference bit at M674: a lint that
# enumerates the assignment toolchains had to name python3 in an ERE to see the
# Python track's four graders, and naming it is not running it. Tightened to
# command position, which is what the rule means and what its other half already
# said. What separates the two is the TRAILING context, not the leading one: an
# invocation is followed by whitespace or end of line (`python3 x`,
# `$(python3 -c ...)`, `| python3 -`, `/usr/bin/python3 x`), while a mention
# inside an ERE alternation is followed by `)` or `|`. The first draft of this
# excluded a leading `(` instead, and check 21 caught within the minute that it
# would let `out=$(python3 -c ...)` through -- a rule relaxed one character too
# far, found by its own tooth rather than in six months by a board with no
# Python on it.
# Check 21 below is the tooth: it proves this still catches a real invocation,
# because a rule relaxed without one is a rule nobody can tell is still working.
bad=""
for f in $drivers; do
    if grep -E -q '/dev/tcp' "$f" \
       || grep -E -q '(^|[^A-Za-z_#"])(python3|nc|curl)([ \t]|$)' "$f"; then
        bad="$bad $(basename "$f")"
    fi
done
if [ -z "$bad" ]; then
    t_ok "no python3/nc/curl//dev/tcp RUN anywhere in the tier"
else
    t_fail "forbidden tool:$bad"
fi

# `local` is matched in command position only (line start / after ; or
# &&), so prose in a comment cannot trip it -- but a commented-out
# `# local x=1` still slips by; keep comments free of code.
bad=""
for f in $drivers; do
    if grep -E -q '(^|;|&&)[[:space:]]*local [A-Za-z_]' "$f" \
       || grep -E -q '\[\[([^:]|$)' "$f"; then
        bad="$bad $(basename "$f")"
    fi
done
if [ -z "$bad" ]; then
    t_ok "no bashisms (local, [[)"
else
    t_fail "bashism:$bad"
fi

bad=""
for f in $drivers; do
    case "$(basename "$f")" in
        # pure lints scan files, not the binary (docs_flags keeps its
        # e2e-era name rather than the *_lint.sh convention); teeth_restore
        # tests tests/teeth.sh, the red-first tool, and runs no jichi (M770);
        # release_mode (M1073, L-01) builds and INSPECTS its own throwaway
        # RELEASE=1 jichi in a temp copy -- it tests the release mode, not the
        # pre-built $BIN, so it never runs it (same shape as teeth_restore);
        # static_mode (M1075, E-07) builds and INSPECTS its own throwaway
        # STATIC=1 jichi in a temp copy -- it tests the static mode, not the
        # pre-built $BIN, so it never runs it (same shape as release_mode);
        # snprintf_fallback (M1079, A-10) compiles the C89 fallback from
        # src/platform/jc_snprintf.c into a throwaway program -- it tests the
        # fallback, not the pre-built $BIN (which never selects it on this
        # host); SV:1201: its _bin="$BIN" code line made mutant-sweep select
        # it and it passed hollow, so it is exempt here, not excluded there
        # hooks_docs / lease_advisory_docs (SV:1737, M1118-b): the two docs
        # drivers whose only "$BIN" was the skip-guard check 5 asks for -- they
        # read src/ and docs/ only and never run the binary (same shape as
        # docs_flags.sh), so they are exempt here, not excluded in the sweep
        # ci_32bit_probe (M1184, run 0049): it runs the ci 32-bit stage's
        # multilib probe (a compiler under a PATH-shadow gcc) and scans the
        # Makefile -- no $BIN (same shape as o2_unit_stage, which also runs a
        # compiler, not jichi); the stage itself is the host gate's.
        # deferred_platform_rows (M1185, run 0049): a pure docs-scan
        # (PLATFORMS.md vs DEFERRED.md), no $BIN (same shape as docs_flags).
        # o2_unit_stage (M1160-a, run 0039): it builds the gate's whole -O2
        # universe of 353 TUs (make -n extraction, gcc, -o /dev/null) -- it
        # runs a COMPILER, not jichi -- so the "$BIN" rule does not apply
        # convert_output (2026-11-23, SV:1942): it runs the pre-built
        # jichi-convert, the second program, and never jichi -- so the "$BIN"
        # rule does not apply (same shape as o2_unit_stage)
        *_lint.sh|docs_flags.sh|hooks_docs.sh|lease_advisory_docs.sh|teeth_restore.sh|release_mode.sh|static_mode.sh|snprintf_fallback.sh|o2_unit_stage.sh|ci_32bit_probe.sh|deferred_platform_rows.sh|convert_output.sh) continue ;;
    esac
    grep -q '"\$BIN"' "$f" || bad="$bad $(basename "$f")"
    # M270: the ABSENCE side, which this check's own message has always
    # claimed. Presence of "$BIN" does not prove a driver never ALSO invokes a
    # PATH-resolved jichi -- one stray call would silently validate whatever
    # binary happens to be installed instead of the one just built (failure
    # mode 7 in docs/TEST_INTEGRITY.md, as an invariant rather than a habit).
    # Command position only, and comments stripped first: every current hit was
    # prose naming the client ("the shipped `jichi control` client"), never a
    # call. Backtick substitution is deliberately NOT a command-position marker
    # here -- this tier uses $( ) throughout, and accepting it made three
    # comments look like invocations. A longer word (.jichi, jichi-supervisor)
    # never matches.
    if sed 's/#.*//' "$f" \
        | grep -qE '(^|;|&&|\|\|?|\$\()[[:space:]]*(\./)?jichi(-convert)?([[:space:]]|$)'
    then
        bad="$bad $(basename "$f")(bare)"
    fi
done
if [ -z "$bad" ]; then
    t_ok 'every non-lint driver runs "$BIN" (never a PATH jichi)'
else
    t_fail 'not running "$BIN" / calls a bare jichi:'"$bad"
fi

# A `tool $var` directive (kinetic.sh, sound.sh) is conservatively treated
# as non-core: the variable may name one.
core=" read_file write_file edit_file apply_patch list_files search_code \
run_terminal_command load_skill "
bad=""
for f in $drivers; do
    _tools=$(grep '^[[:space:]]*tool ' "$f" | awk '{print $2}' | sort -u)
    [ -z "$_tools" ] && continue
    _need=0
    for _t in $_tools; do
        case "$core" in *" $_t "*) ;; *) _need=1 ;; esac
    done
    [ "$_need" -eq 0 ] && continue
    if ! grep -q 'toolProfile' "$f" && ! grep -q 'write_config' "$f"; then
        bad="$bad $(basename "$f")"
    fi
done
if [ -z "$bad" ]; then
    t_ok "every non-core scripted tool runs under a pinned tool profile"
else
    t_fail "non-core tool, unpinned profile (auto-lite will fence it):$bad"
fi

bad=""
for f in $drivers; do
    grep -q '"models"' "$f" || continue
    grep -q 'lowResource' "$f" || bad="$bad $(basename "$f")"
done
if [ -z "$bad" ]; then
    t_ok "every inline driver config pins lowResource false"
else
    t_fail "inline config without a lowResource pin (auto-lite will reshape it):$bad"
fi

bad=""
for f in $drivers; do
    # A *_lint.sh scans files and never spawns a PTY (check 5's rule); a mention
    # of ptydrive in its prose is not an invocation. assertexit_lint.sh, which is
    # ABOUT waitexit/assertexit, tripped this until it was exempted (M776).
    case $(basename "$f") in *_lint.sh) continue ;; esac
    grep -q 'ptydrive' "$f" || continue
    if ! grep -q -- '--config' "$f" && ! grep -q -- '--no-lite' "$f"; then
        bad="$bad $(basename "$f")"
    fi
done
if [ -z "$bad" ]; then
    t_ok "every config-less PTY driver pins --no-lite"
else
    t_fail "config-less PTY driver without --no-lite (the auto-lite notice will break its expects):$bad"
fi

bad=""
_ntools=0
for f in "$SMOKE_ROOT"/tests/tools/*.c; do
    grep -q -- '--deadline' "$f" || continue
    _ntools=$((_ntools + 1))
    grep -q 'tt_timeout_mult' "$f" || bad="$bad $(basename "$f")"
done
if [ "$_ntools" -eq 0 ]; then
    t_fail "no tool with a --deadline found -- the scan is broken, not clean"
elif [ -z "$bad" ]; then
    t_ok "all $_ntools tools with a --deadline scale it by tt_timeout_mult"
else
    t_fail "unscaled deadline (slow silicon will fail a healthy run):$bad"
fi

# --- 10b (M465): the FOURTH deadline layer -- the shell one -- also scales ----
# tt_mult.c states the invariant: "Every deadline in this tier must scale by the
# same knob, or the knob is a lie", and records three layers found one at a time
# (M220 run.sh's outer limit; M272 ptydrive's expect/waitexit; M273 mockmodel's
# self-watchdog, found "the hard way" because the layer that died was not the one
# being raised). Check 10 above enforces it for tests/tools/*.c. `with_deadline`
# in _smoke.sh was the fourth and was NOT covered: 210 call sites across 124
# drivers, every one a fixed wall-clock bound, guarding exactly the slowest calls
# in the tier (its own comment: "this guards direct jichi runs").
#
# Tested FUNCTIONALLY rather than by grepping for the variable name, because what
# matters is that the deadline actually gets longer. Two-sided: the same command
# must fail at mult 1 and pass at a mult that covers it. ~3s.
# `export` in a subshell rather than an assignment prefix: that prefix form is
# what check 12 below forbids, and a lint that exempts itself is a lint nobody
# believes. (It would in fact work here -- with_deadline reads the value as a shell
# variable, not from a child's environment -- but "it happens to be safe" is exactly
# the reasoning check 12 exists to remove.)
_wd_short=$( export JC_SMOKE_TIMEOUT_MULT=1; with_deadline 1 sleep 3 >/dev/null 2>&1; echo $? )
_wd_long=$(  export JC_SMOKE_TIMEOUT_MULT=9; with_deadline 1 sleep 3 >/dev/null 2>&1; echo $? )
if [ "$_wd_short" -eq 0 ]; then
    t_fail "with_deadline 1 did not stop a 3s command at mult 1 -- this check cannot fail, so it proves nothing"
elif [ "$_wd_long" -eq 0 ]; then
    t_ok "with_deadline scales by JC_SMOKE_TIMEOUT_MULT (rc $_wd_short at mult 1, 0 at mult 9)"
else
    t_fail "with_deadline does NOT scale: a 3s command still dies under 'with_deadline 1' at mult 9 (rc $_wd_long). 210 fixed deadlines across 124 drivers will fail healthy runs on slow targets -- the knob is a lie for the shell layer"
fi

bad=""
for f in $drivers "$SMOKE_DIR/smoke_lint.sh"; do
    _n=$(basename "$f" .sh)
    [ -f "$SMOKE_ROOT/tests/e2e/$_n.py" ] && bad="$bad $_n"
done
if [ -z "$bad" ]; then
    t_ok "one driver, one tier: no name exists in both smoke and e2e"
else
    t_fail "in BOTH tiers (delete the Python original):$bad"
fi

# NO ORPHANS: every driver on disk must be named in run.sh. rig_lint.py has had
# this check for the e2e tier since M213, when a port dropped a driver from the
# list without deleting the file and silently ended its coverage. The smoke tier
# never got the equivalent -- and had one: faults_net_midstream.sh, added in the
# M269/M272 wave beside faults_net.sh, was never listed, so it had never run
# (found in M297 while MEASURING the driver count for PROJECT_TIMELINE: `ls` said
# 104, `make smoke` said 103). A file that looks like a test is the worst kind of
# missing coverage, because it reads as present.
bad=""
_norph=0
for f in $drivers; do
    _n=$(basename "$f" .sh)
    _norph=$((_norph + 1))
    # Whitespace before, a non-word character (or end of line) after: the name
    # may be followed by ' ', '\' or ';' in the for-list. The trailing
    # non-word-char requirement is what keeps `faults_net` from matching inside
    # `faults_net_midstream` -- which is the very pair this check was added for.
    grep -qE "[[:space:]]$_n([^A-Za-z0-9_]|\$)" "$SMOKE_DIR/run.sh" \
        || bad="$bad $_n"
done
if [ "$_norph" -eq 0 ]; then
    t_fail "no drivers enumerated -- the orphan scan is broken, not clean"
elif [ -z "$bad" ]; then
    t_ok "no orphans: all $_norph drivers are named in run.sh"
else
    t_fail "on disk but never run (add to run.sh, or delete the file):$bad"
fi

# --- 12 (M465): no assignment PREFIXED to with_deadline -- it misses the child --
# THE DEFECT THIS EXISTS FOR, and it is invisible on every shell this project is
# developed on. A variable assignment prefixing a SHELL FUNCTION is visible inside
# that function as a shell variable everywhere, but whether it is EXPORTED to the
# processes that function runs is shell-dependent. Measured 2026-08-17:
#
#   dash (Linux /bin/sh)  FOO=bar f  ->  in the child's env: YES
#   bash                  FOO=bar f  ->  in the child's env: YES
#   FreeBSD /bin/sh       FOO=bar f  ->  in the child's env: NO
#
# with_deadline ALWAYS runs a child process, so the prefix form silently loses the
# variable on FreeBSD. That is the whole of the `setup_keyfile` check 6 mystery
# which stood open since M460: prefixing JICHI="$BIN" to the with_deadline call left
# JICHI unset in run.sh, whose `${JICHI:-jichi}` fell back to a bare `jichi` that is
# not on PATH -- so $out was the 22 bytes "exec: jichi: not found", contained no
# "api key" line, and the driver reported "the key did not reach jichi" with an
# empty tail. Every element passed by hand because a prefix on an EXTERNAL command
# does export correctly.
#
# Five more sites had the same shape and were worse than a failure: two lost HOME
# isolation (so they would run against the real $HOME), one lost a fault-injection
# variable (so the fault never fired and the driver asserted nothing), and two lost
# TERM/LC_ALL. All would have PASSED on FreeBSD while testing something else.
#
# The fix is `with_deadline N env NAME=value cmd ...`: env is POSIX and puts the
# variable in the child's environment unambiguously. Reading a value that
# with_deadline itself consumes (the timeout multiplier) is legitimate, but use an
# explicit `export` in a subshell -- this file does -- so the rule stays total and
# needs no exception list.
#
# The value class excludes ; & | deliberately: `NAME=1; with_deadline ...` is a
# SEQUENCE, not a prefix, and the two mean different things. Without that exclusion
# this check's own two calls matched it -- a false positive found by running it.
bad=""
for f in $drivers "$SMOKE_DIR/_smoke.sh" "$SMOKE_DIR/smoke_lint.sh"; do
    [ -f "$f" ] || continue
    if sed 's/#.*//' "$f" \
        | grep -qE '(^|[[:space:]&(])[A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+with_deadline([[:space:]]|$)'
    then
        bad="$bad $(basename "$f")"
    fi
done
if [ -z "$bad" ]; then
    t_ok "no assignment prefixed to with_deadline (FreeBSD's sh would not export it)"
else
    t_fail "an assignment prefixed to with_deadline -- FreeBSD's /bin/sh does NOT export it to the child, so the variable is silently lost (write it as: with_deadline N env NAME=value cmd):$bad"
fi

# ---- 14: every driver dispatch honours keep-going ---------------------------
# run.sh has TWO driver loops plus a named-subset path, and JC_SMOKE_KEEP_GOING
# (M466) only works if all of them route failure through driver_failed. A third
# loop written as `run_driver "$t" 60 || exit 1` would silently opt its drivers
# out of keep-going, and the symptom would be a remote platform row that stops
# early again -- the exact thing this replaced, and invisible from a green tier.
#
# Floor first: if the dispatch shape moves, this must fail loudly rather than
# count zero calls and pass. (The slash_commands_lint lesson, M295.)
_rs="$SMOKE_DIR/run.sh"
_calls=$(grep -c 'run_driver "\$t"' "$_rs" 2>/dev/null || echo 0)
_routed=$(grep -c 'run_driver "\$t" [0-9]* || driver_failed "\$t"' "$_rs" 2>/dev/null || echo 0)
if [ "$_calls" -lt 3 ]; then
    t_fail "run.sh has $_calls run_driver dispatch(es), expected at least 3 -- the dispatch shape moved and this check is measuring nothing"
elif [ "$_calls" -eq "$_routed" ]; then
    t_ok "all $_calls run_driver dispatches route failure through driver_failed (keep-going works)"
else
    t_fail "$((_calls - _routed)) of $_calls run_driver dispatch(es) bypass driver_failed -- those drivers silently ignore JC_SMOKE_KEEP_GOING:
$(grep -n 'run_driver "\$t"' "$_rs" | grep -v 'driver_failed' | head -n 4)"
fi

# ---- 15: a backgrounded subshell whose $! is captured must exec ------------
# MEASURED, both shells, same script (M467):
#
#   ( cd /tmp && sleep 20 ) &  p=$!   ->  dash: $! is `sleep`   (implicit exec)
#                                        bash: $! is `sleep`   (implicit exec)
#                                        OpenBSD ksh: $! is `sh` -- THE SUBSHELL
#
# So on ksh the captured pid is a shell, and the command under test is its
# GRANDCHILD. Every `kill`, `kill -INT` and `wait` on that pid then hits the
# wrong process. parallel_abort SIGINTs what it believes is jichi and reports
# "parent did not exit within 15s of SIGINT -- abort/reaping deadlocked", which
# accuses the agent of a defect the harness caused; stop_reason_capped leaves a
# daemon running, and a timeout(1) that waits for the process group then fails a
# driver whose every check passed.
#
# `exec` makes the subshell BECOME the command, so $! is the command on every
# shell. signals.sh has done this since it was written -- its whole subject is
# signal delivery, so it could not have worked otherwise -- and the idiom was
# never generalised to the five other sites. This check generalises it.
#
# Scope: only backgrounded subshells (`) &`) -- a synchronous `(cd X && cmd)`
# needs nothing, and there are a dozen of those. A `$!` capture is not required
# for the finding: if a subshell is backgrounded at all, something later waits
# for or signals it.
_bg_bad=$(for f in $drivers; do
    [ -f "$f" ] || continue
    awk -v F="$f" '
      /^\(/ { inb = 1; blk = ""; }
      inb   { blk = blk $0 " "; }
      inb && /\) *&[ \t]*$/ {
          if (blk !~ /exec /) print F ":" NR;
          inb = 0; blk = "";
      }
      inb && /\)[ \t]*$/ { inb = 0; blk = ""; }
    ' "$f"
done)
# Emptiness is tested directly, NOT via `grep -c . || echo 0`: on an empty input
# that emits "0" AND exits 1, so the `||` appends a second "0" and the numeric
# test then sees "0 0". That exact construct picked the wrong branch twice in one
# day (docs/analysis/2026-08-17-instruments-not-systems.md).
if [ -z "$_bg_bad" ]; then
    t_ok "every backgrounded subshell execs, so \$! is the command and not a shell"
else
    _bg_n=$(printf '%s\n' "$_bg_bad" | grep -c .)
    t_fail "$_bg_n backgrounded subshell(s) without exec -- on OpenBSD ksh \$! is the SUBSHELL, so kill/wait hits the wrong process:
$(printf '%s\n' "$_bg_bad" | head -n 6)
write it as ( cd DIR && exec CMD ... ) &"
fi

# ---- 16: every FAULT-gated driver is named in the Makefile's smoke-faults ----
# WHY (M482). A driver that skips unless a special build exists is invisible
# coverage: `faults`, `faults_net` and `faults_net_midstream` each declined on
# EVERY platform and in every run of this tier, including the development box,
# because no stage of `make ci` ever built FAULT=1. They ran only when somebody
# typed it by hand. When they were finally run they found a real product defect
# and three of their own checks vacuous -- so the cost of that invisibility was
# not hypothetical.
#
# This is the orphan check (above) one level up: that one asserts every driver is
# named in run.sh, and these WERE. Being listed and being reachable are different
# properties when a driver gates itself on a build flag.
_fault_drivers=""
for f in $drivers; do
    # ANY special-build gate, not just FAULT=1 (M694). leak_turn.sh gates on a
    # SAN=1 binary and would have been invisible in exactly the M482 way: listed
    # in run.sh, skipping in every ordinary run, named by nothing.
    # M1088: key the detector on the GATE (the --version FAULT/SAN probe) rather
    # than on one skip-wording phrase. A driver is build-gated iff it greps its
    # binary for a sanitizer or fault-build marker (__asan_, LeakSanitizer or
    # FAULT=1). The old single-phrase match ('needs a FAULT=1 binary') missed
    # the F-02 driver, which says "requires the FAULT=1 build" -- that is what
    # let GAP 1 ride past this check to batch 9's gate.
    if grep -qE 'grep -q[ e]*"?(__asan_|LeakSanitizer|FAULT=1)' "$f" 2>/dev/null; then
        _fault_drivers="$_fault_drivers $(basename "$f")"
    fi
done
# $SMOKE_DIR is what this driver has (there is no $ROOT here); the Makefile is
# two levels up from it. Naming the wrong file made this check report every
# driver missing from a Makefile it had never opened -- a false RED, which is
# the safe direction, and it was obvious on the first run.
_mk="$SMOKE_DIR/../../Makefile"
_missing=""
_nfd=0
for d in $_fault_drivers; do
    _nfd=$((_nfd + 1))
    grep -q "tests/smoke/$d" "$_mk" 2>/dev/null || _missing="$_missing $d"
done
if [ "$_nfd" -eq 0 ]; then
    t_fail "no driver requires a special build -- either the skip wording moved \
(so this check is scanning for something it cannot find) or the tier was deleted"
elif [ -n "$_missing" ]; then
    t_fail "$_nfd build-gated driver(s), but the Makefile names none of:$_missing \
-- they will SKIP in every build and nothing will say so (M482). Add them to the \
smoke-faults target."
else
    t_ok "all $_nfd build-gated drivers (FAULT=1, SAN=1) are named in the Makefile gate"
fi

# ---- 17: `make` with no target must build the BINARIES -----------------------
# WHY (M495). make takes the FIRST target in the makefile as its default goal, so
# adding a rule near the top silently redefined what `make` does: for one commit
# `make` built a generated header and nothing else -- no binary, exit 0, no error.
# `make clean && make` then left no binary at all, and the only reason it surfaced
# was the operator asking for a clean install.
#
# A TEXT check, not `make -p`: this driver runs on BSDs where /bin/make is BSD make,
# and resolving GNU make just to ask about a default goal is more machinery than the
# invariant needs. The invariant is that the makefile SAYS which goal is default,
# rather than leaving it to the order rules happen to be written in.
_mk="$SMOKE_DIR/../../Makefile"
if grep -q '^\.DEFAULT_GOAL[[:space:]]*:=[[:space:]]*all' "$_mk" 2>/dev/null; then
    t_ok "the Makefile pins .DEFAULT_GOAL, so rule order cannot redefine \`make\`"
else
    t_fail "no '.DEFAULT_GOAL := all' in the Makefile -- the default goal is then \
whichever target happens to come first, and adding a rule above \`all\` makes bare \
\`make\` build something else while exiting 0 (M495)"
fi

# --- 18: every headless -p run pins stdin ------------------------------------
# UNIVERSE: every "$BIN" invocation carrying the -p flag in tests/smoke/*.sh
# (continuation lines joined; _smoke.sh and run.sh are harness, not drivers,
# and invoke no "$BIN"). A headless `-p "text"` run with a non-TTY stdin READS
# STDIN TO EOF as piped context (src/main.c, --no-stdin's own help text) -- so
# under a harness whose stdin is a held-open socket, a bare run blocks FOREVER
# in unix_stream_data_wait. ANECDOTES #64 recorded exactly this in prose; the
# M623 gate hang (an hour at `--- smoke: read_truncated_total`, timeout(1)'s
# TERM absorbed by the driver shell's deferred trap) is what it costs when the
# prose is not a lint. A run satisfies this check with `< /dev/null`, a
# heredoc, a `< file` redirect, a pipe into the run, or --no-stdin.
_pl="$(smoke_tmp)/pruns"
awk '
FNR==1{f=FILENAME}
/\\$/ {buf = buf substr($0, 1, length($0)-1); next}
{
    line = buf $0; buf = ""
    if (line ~ /^[ \t]*#/) next  # comments document runs; only code runs them
    if (line !~ /"\$BIN"/) next
    if (line !~ / -p[ "]/) next
    pinned = (line ~ /< ?\/dev\/null/ || line ~ /<</ || line ~ /< ?"/ ||
              line ~ /\| *"\$BIN"/ || line ~ /--no-stdin/)
    printf "%s %s:%d: %.110s\n", (pinned ? "ok" : "BARE"), f, FNR, line
}' "$SMOKE_ROOT"/tests/smoke/*.sh > "$_pl"
_np=$(grep -c . "$_pl")
if [ "$_np" -ge 183 ]; then
    t_ok "extracted $_np headless -p runs (floor 183; extraction is alive)"
else
    t_fail "only $_np -p runs extracted (floor 183) -- the joiner or pattern broke"
fi
if grep -q '^BARE' "$_pl"; then
    t_fail "headless -p run(s) with unpinned stdin -- these BLOCK FOREVER under a held-open stdin:"
    grep '^BARE' "$_pl" | sed 's/^/# /' | head -6
else
    t_ok "every headless -p run pins stdin (< /dev/null, heredoc, file, pipe, or --no-stdin)"
fi

# ---- 20: a driver decides whether it can RUN before it declares a plan ------
# THE DEFECT (M672). `t_plan 4` followed by `t_skip` emits **two** TAP plan
# lines -- `1..4` and then `1..0` -- and a runner reading that sees malformed
# output and calls the driver FAILED even though it exited 0.
# `progress_write_fails` was the last red driver on an otherwise complete
# OpenBSD row for exactly this: OpenBSD has no `/dev/full`, the driver took its
# skip path, and a correct skip was reported as a failure.
#
# It is invisible on the bench that has the thing. Every driver in this tier
# runs its skip path only where the platform lacks something, so the shape is
# discovered by a platform row or not at all -- which is the argument for a lint
# rather than a fix.
#
# THE RULE: decide first, declare second. A `t_skip` that can fire must come
# BEFORE `t_plan`.
#
# ONE EXEMPTION, and it is a design rather than an oversight:
# bibliography_lint.sh reports `t_fail` for a missing page and only then skips
# the rest. Hoisting that above the plan would turn a genuine failure into a
# skip, and the run is already red in that state.
#
# THE LEADING `(` IS LOAD-BEARING (M685). Written `bibliography_lint.sh)`, this
# case pattern's closing paren is UNBALANCED inside the enclosing `$( )`, and a
# parser that counts parentheses closes the substitution there. OpenBSD's ksh
# does exactly that: `smoke_lint.sh[538]: syntax error: ';;' unexpected`, after
# nineteen checks had already passed -- so the driver died mid-run and the whole
# OpenBSD row went red on a file nobody had touched since it was written.
#
# POSIX allows the optional `(` before a case pattern for this reason. Verified
# in sh, dash, bash and busybox ash here, and the population was counted before
# deciding not to lint it: this is the ONLY case arm inside a command
# substitution in the tier, and a gate for a population of one is the trade this
# project has already declined once (1 verbatim quote in 110 blocks).
_ps=$(for f in $drivers; do
        case "$(basename "$f")" in
            (bibliography_lint.sh) continue ;;
        esac
        awk -v F="$f" '
            /^[ \t]*t_plan /             { p = FNR }
            /t_skip[ \t]+"/              { if (p && FNR > p) {
                                                   printf "  %s: t_plan line %d, t_skip line %d\n", F, p, FNR
                                                   exit } }' "$f"
      done)
if [ -z "$_ps" ]; then
    t_ok "every driver decides it can run before it declares a plan"
else
    t_fail "driver(s) whose t_skip follows t_plan -- a skip there emits a SECOND
TAP plan line, and the runner reads the driver as failed although it exited 0:
$_ps
Move the skip test above t_plan."
fi

# --- 21: the forbidden-tool rule still catches a real invocation -------------
# THE TOOTH FOR CHECK 3, added when check 3 was relaxed from a flat text match
# to a command-position one (M674). Relaxing a rule is the moment it can go
# hollow without anybody noticing, because the tier stays green either way --
# a green line proves the rule ran, never that it can still fail. So this
# rebuilds check 3's pattern against four synthetic drivers that DO run the
# tool, and one that only names it in a pattern, and asserts the verdict on
# each. If someone widens the exclusion set until an invocation slips past,
# this goes red here rather than silently in six months.
_probe() { printf '%s\n' "$1" | grep -E -q '(^|[^A-Za-z_#"])(python3|nc|curl)([ \t]|$)'; }
_t21=""
_probe 'python3 -m unittest x'            || _t21="$_t21 bare-invocation"
_probe 'out=$(python3 -c "print(1)")'     || _t21="$_t21 command-substitution"
_probe 'cat f | python3 -'                || _t21="$_t21 pipeline"
_probe 'cat f |python3 -'                 || _t21="$_t21 pipeline-no-space"
_probe '/usr/bin/python3 script.py'       || _t21="$_t21 absolute-path"
_probe 'grep -E "(zig|python3)([ ;)]|$)"' && _t21="$_t21 pattern-mention-FALSE-POSITIVE"
if [ -z "$_t21" ]; then
    t_ok "check 3's rule still catches 5 real invocations and no pattern mention"
else
    t_fail "check 3 has gone hollow -- it no longer decides these correctly:$_t21
The rule must catch a tool that is RUN and ignore one that is merely named.
Fix the pattern above; do not adjust this probe to match it."
fi

# --- 22: only _smoke.sh and run.sh assign the BIN variable -------------------
# THE DEFECT (setup_jsonc_preserved, mutant stage): a driver overrode
# BIN="$SMOKE_ROOT/jichi", shadowing _smoke.sh's BIN=${JC_SMOKE_BIN:-...}. The
# mutant sweep (make mutant) swaps the BINARY via JC_SMOKE_BIN to prove a driver
# fails against a hollow build; a driver that reassigns BIN itself is immune, so
# its check stays green against a hollow binary and the mutant stage cannot see
# it. The BIN variable has ONE owner (the ${JC_SMOKE_BIN:-...} default in
# _smoke.sh, exported to the child by run.sh). A word-boundary match: JC_TRACE_BIN
# and the like do NOT count, because before their BIN is a '_' (no word boundary).
_bin_owners=$(grep -rlE '(^|[^A-Za-z_])BIN=' "$SMOKE_ROOT"/tests/smoke/*.sh 2>/dev/null \
    | grep -v 'smoke_lint.sh' | sed 's|.*/||' | sort)
_bin_floor=$(printf '%s\n' '_smoke.sh' 'run.sh')
if [ "$_bin_owners" = "$_bin_floor" ]; then
    t_ok "only _smoke.sh and run.sh assign BIN (the mutant sweep can swap the binary)"
else
    t_fail "a smoke driver assigns BIN itself -- the mutant sweep cannot swap the
binary it runs, so its checks stay green against a hollow build:
  $(printf '%s' "$_bin_owners" | tr '\n' ' ')
BIN must come from _smoke.sh's \${JC_SMOKE_BIN:-...}; delete the driver's
assignment. (Floor: exactly those two files, proven red on the old line.)"
fi

# --- 23: a driver named on the command line gets its tier's budget -------------
# THE DEFECT (the threadwork review, 2026-11-26). run.sh gave EVERY driver named
# on its command line 120 s, whatever the tier's own list gives it. harness_page
# is in the 600 s list because it needs 147 s on a warm host, so
# `sh tests/smoke/run.sh harness_page` was KILLED at 120 s on a tree where the
# whole tier is green -- and the runner's own KILLED message tells the reader to
# "re-run this driver alone before believing any of it", which could not pass.
# The check is on the text, because the behaviour needs two minutes to show:
# the 600 s loop and the subset branch must read ONE list, by name.
_slow_def=$(grep -c '^SLOW_600=' "$SMOKE_DIR/run.sh")
_slow_loop=$(grep -c '^for t in \$SLOW_600; do' "$SMOKE_DIR/run.sh")
_slow_sub=$(grep -c 'case "\$SLOW_600" in' "$SMOKE_DIR/run.sh")
if [ "$_slow_def" -eq 1 ] && [ "$_slow_loop" -eq 1 ] && [ "$_slow_sub" -eq 1 ]; then
    t_ok "a named driver gets its tier budget: the 600 s list is one variable, read by the tier loop and by the subset branch"
else
    t_fail "run.sh gives a named driver 120 s whatever its tier budget is (SLOW_600 defined $_slow_def time(s), tier loop over it $_slow_loop, subset branch reads it $_slow_sub; want 1/1/1)"
fi


# --- 24: only the two state-root drivers take HOME away ------------------------
# THE DEFECT (the threadwork review, 2026-11-26, finding F23). The tier runs every
# driver with an isolated HOME (run.sh, M198). A driver that UNSETS HOME leaves
# that sandbox: jichi then asks the password database, which answers with the
# real home of whoever runs the tier, and `doctor` makes its state directory
# there and creates and removes a probe file in it. Two drivers must do that,
# because an unset HOME is what they test (state_root.sh, and on a FAULT=1 build
# state_root_pid_fallback.sh). A third, transport_posture.sh, did it for no
# reason its checks needed: all eight pass with HOME left alone, and the real
# ~/.jichi.d then stays untouched (measured by its modification time).
# UNIVERSE: tests/smoke/*.sh except this lint; a line counts when `unset HOME`
# stands in code, not in a comment. Floor: exactly the two names below.
_unset_home=$(grep -lE '^[^#]*unset HOME' "$SMOKE_DIR"/*.sh 2>/dev/null \
    | grep -v 'smoke_lint.sh' | sed 's|.*/||' | sort | tr '\n' ' ')
if [ "$_unset_home" = "state_root.sh state_root_pid_fallback.sh " ]; then
    t_ok "only the two state-root drivers unset HOME (every other driver stays in the tier's isolated HOME)"
else
    t_fail "driver(s) that unset HOME and so write into the real home of whoever runs the tier: $_unset_home(want exactly: state_root.sh state_root_pid_fallback.sh). Leave HOME alone, or add the driver here with the reason it must leave the sandbox."
fi


# --- 25: the runner refuses its own name as a driver ---------------------------
# THE DEFECT (the threadwork review; it happened twice, on 2026-11-24 and on
# 2026-11-26). A list of driver names made by a search over tests/smoke/*.sh
# contains `run`, because run.sh lives there. Named as a driver, the runner ran
# the WHOLE TIER inside itself until its deadline killed it: twenty minutes of
# load on a host that was meant to run one job, reported as "1 driver failed".
# The same holds for `_smoke`, the helper every driver sources. Both are refused
# before anything runs. The check is on the text: the behaviour, unrefused,
# costs a tier.
if grep -q '^[[:space:]]*run|_smoke) *$' "$SMOKE_DIR/run.sh" \
        && grep -q 'is not a driver' "$SMOKE_DIR/run.sh"; then
    t_ok "run.sh refuses 'run' and '_smoke' as driver names before it runs anything"
else
    t_fail "run.sh takes its own name as a driver: \`sh tests/smoke/run.sh run\` runs the whole tier inside itself. Refuse 'run' and '_smoke' in the subset branch's first loop (exit 2, 'is not a driver')."
fi

# --- 26: no driver builds what it tests ------------------------------------------
# THE DEFECT (the threadwork review, F34, 2026-11-27). Five harness drivers
# began with `(cd "$SMOKE_ROOT" && $_mk jichi-harness -s)`, and one with the
# same for `jichi` and `smoke-tools`. `make smoke` already builds all three
# before the runner starts, so in the tier the line does nothing -- as long as
# nothing changed. In the leak stage the binaries are a SANITIZER build, and
# the driver's make passes no SAN=1: when one untracked file appeared in the
# tree after that build, the build's revision stamp changed, the plain make
# relinked sanitizer objects without the sanitizer, the link failed, and the
# linker removed jichi-harness. The driver then reported "got 127" fifty
# times and every later driver had no binary. In the ordinary tier the same
# line relinks with default flags whatever the tier's binary was built with.
# A test that builds its subject can change its subject. A driver refuses
# when its binary is missing, and says how to build it.
# UNIVERSE: tests/smoke/*.sh except this lint; a line counts when, outside a
# comment, it runs make (`$_mk`, `$(smoke_make)`, `make`, `gmake`) in
# "$SMOKE_ROOT" for one of the tier's own subjects: jichi, jichi-harness,
# jichi-convert, run_tests, smoke-tools. A make in a COPY of the tree (a
# worktree, a temp tree) is a driver building its own subject and is not
# counted: the pattern asks for "$SMOKE_ROOT".
_builds=$(grep -nE '^[^#]*cd "\$SMOKE_ROOT" && (\$_mk|\$\(smoke_make\)|g?make) (jichi|jichi-harness|jichi-convert|run_tests|smoke-tools)( |\))' "$SMOKE_DIR"/*.sh 2>/dev/null \
    | grep -v 'smoke_lint.sh' | cut -d: -f1,2 | sed 's|.*/||' | tr '\n' ' ')
if [ -z "$_builds" ]; then
    t_ok "no driver runs make for the tier's own binaries in the tree under test"
else
    t_fail "driver(s) that build what they test (file:line): $_builds-- make smoke builds jichi, jichi-harness and the tools before the runner starts; a driver's own make can relink them with other flags, or delete them. Refuse when the binary is missing."
fi

# --- 27: run.sh's smoke_home isolation carries the ambient-identity scrub -----
# THE DEFECT (card 23, instance harness_gate_watch :211 at f563e976). This
# container supplies a git identity in two places -- the harness's
# GIT_AUTHOR_*/GIT_COMMITTER_* env vars and /etc/gitconfig -- and run.sh's
# smoke_home isolation sets a fresh HOME but left both, so a smoke fixture
# that commits without an explicit -c user.name/-c user.email and without a
# repo-level `git config user.*` passes in-container and fails at the host
# gate's smoke, ~30 min into make ci, with "Author identity unknown" (rc 128).
# The host's smoke has neither identity source, so the tier must match it for
# EVERY driver (the keep-going population, notes/M1237.md: 594 drivers, 0
# identity reds). A future refactor that trims the scrub lines from run.sh
# would re-introduce the divergence silently; this presence lint catches it
# here, not at the next host gate. Presence only -- the t_fail path is the
# teeth (revert the scrub, go red; restore, green).
_s27_unset=$(grep -cE '^[^#]*unset GIT_AUTHOR_NAME[[:space:]]+GIT_AUTHOR_EMAIL[[:space:]]+GIT_COMMITTER_NAME[[:space:]]+GIT_COMMITTER_EMAIL[[:space:]]+EMAIL' "$SMOKE_DIR/run.sh")
_s27_nosystem=$(grep -cE '^[^#]*export[[:space:]]+GIT_CONFIG_NOSYSTEM=1' "$SMOKE_DIR/run.sh")
if [ "$_s27_unset" -eq 1 ] && [ "$_s27_nosystem" -eq 1 ]; then
    t_ok "run.sh's smoke_home isolation scrubs the ambient git identity (unset of the five identity vars + GIT_CONFIG_NOSYSTEM=1)"
else
    t_fail "run.sh's smoke_home isolation block is missing the ambient-identity scrub: unset of GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL EMAIL found $_s27_unset time(s), export GIT_CONFIG_NOSYSTEM=1 found $_s27_nosystem time(s) (want 1/1). A fixture that relies on the inherited identity then passes here and fails ~30 min into the host's make ci with Author identity unknown."
fi

# --- 28: no unescaped backtick in a double-quoted check message ---------------
# THE DEFECT (REL-0160d, 2026-12-09). harness_repin.sh's cell 20 said, inside
# a double-quoted t_ok message, "the `done $S8, doctors clean` last line".
# Inside double quotes a backtick pair is a command substitution: the shell
# RUNS the text while it builds the message. dash runs `done ...` in a
# subshell, fails silently and drops the words; FreeBSD's sh stops the whole
# driver with 'Syntax error: "done" unexpected' -- harness_repin ended at 19 of
# its 23 checks there, which read as "19 ok, 0 not ok" until the plan was
# counted. Five more messages ran `exit 3`, `ci: OK`, `cr -ne 0 || -z okl`,
# `erase`, `ls-remote` and `--` as commands. A message names a command with
# \` (escaped), never a bare backtick.
# UNIVERSE: tests/smoke/*.sh except this lint (its tooth below holds the
# forbidden shape on purpose); a line counts when, outside a comment, it calls
# t_ok, t_fail, t_skip_one or t_skip with a double-quoted message. $( ... )
# segments are removed first: a backtick inside one sits in that command's
# own quoting (tool_loop.sh's grep pattern 'NOTE: `...'). One line at a time:
# a message continued on the next line is read only on its first line.
# FLOOR: 9,731 message lines at REL-0160d; the extraction must reach at least
# that many, or the rule is reading less than it claims.
_bt_rule='
/^[ \t]*#/ { next }
{
    if (!match($0, /(^|[ \t;&|(])(t_ok|t_fail|t_skip_one|t_skip)[ \t]+"/)) next
    n++
    m = substr($0, RSTART)
    gsub(/\$\([^)]*\)/, "", m)
    gsub(/\\`/, "", m)
    if (index(m, "`")) hits = hits " " FILENAME ":" FNR
}
END { printf "%d%s\n", n, hits }'
_bt_out=$(awk "$_bt_rule" $(ls "$SMOKE_DIR"/*.sh | grep -v '/smoke_lint\.sh$') 2>/dev/null)
_bt_n=${_bt_out%% *}
case "$_bt_out" in *" "*) _bt_hits=$(printf '%s\n' "${_bt_out#* }" | sed 's|[^ ]*/||g') ;; *) _bt_hits="" ;; esac
if [ -z "$_bt_n" ] || [ "$_bt_n" -lt 9731 ]; then
    t_fail "check 28 read ${_bt_n:-no} message lines, under its floor of 9,731 -- the extraction is reading less than it claims, so a green here would mean nothing"
elif [ -n "$_bt_hits" ]; then
    t_fail "unescaped backtick(s) in a double-quoted check message (file:line):$_bt_hits -- the shell runs the text as a command while it builds the message (FreeBSD sh aborts the driver on a reserved word). Write \\\` instead."
else
    t_ok "no unescaped backtick in $_bt_n double-quoted check messages"
fi

# --- 29: check 28's rule still catches a real backtick pair -------------------
# The tooth for check 28, in the shape of check 21: the same rule over five
# synthetic lines whose verdict is known.
_bt_probe() { printf '%s\n' "$1" | awk "$_bt_rule" | sed -n 's/^1 .*/HIT/p'; }
_t29=""
[ "$(_bt_probe '    t_ok "the `done x` line"')" = HIT ]          || _t29="$_t29 bare-pair-in-t_ok"
[ "$(_bt_probe '    || t_fail "x `--` y"')" = HIT ]                || _t29="$_t29 bare-pair-after-or"
[ -z "$(_bt_probe '    t_ok "the \`done x\` line"')" ]            || _t29="$_t29 escaped-pair-FALSE-POSITIVE"
[ -z "$(_bt_probe '    t_fail "seen: $(grep -o '"'"'N: `x'"'"' f)"')" ] || _t29="$_t29 inside-substitution-FALSE-POSITIVE"
[ -z "$(_bt_probe '# t_ok "a comment `x`"')" ]                     || _t29="$_t29 comment-FALSE-POSITIVE"
if [ -z "$_t29" ]; then
    t_ok "check 28's rule still catches 2 real backtick pairs and passes an escaped pair, a substitution and a comment"
else
    t_fail "check 28 has gone hollow -- it no longer decides these correctly:$_t29
Fix the rule; do not adjust this probe to match it."
fi

t_done
