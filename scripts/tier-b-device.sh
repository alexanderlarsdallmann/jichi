#!/bin/sh
# tier-b-device.sh - run the hardware-testing plan's per-run runbook on a
# physical device over SSH, and write one comparable results row.
#
# WHY THIS EXISTS. docs/plans/2026-07-hardware-testing.md:1104 says the runbook
# is "identical everywhere, so rows compare", and then every board row so far
# (M272 Pi Zero 2 W, M276 the same board in armhf, M282 the UNO Q) was driven by
# hand. That identity was enforced by discipline, not by code. With four more
# device rows to add at once -- a Pi 400, a phone, a tablet, and the Zero 2
# again -- discipline is the wrong mechanism: it is exactly the "one fact, two
# reporters" shape M296 forbids, and the failure mode is silent, because two
# rows that were produced slightly differently still look like a table.
#
# So: the runbook, as one script. Steps 0-5 in order, the same on every target.
#
# THE MULTIPLIER, AND WHY IT TAKES A REFERENCE. JC_SMOKE_TIMEOUT_MULT is
# "device build time / the reference host's build time, rounded up". Every
# published multiplier (28, 26, 19, 2) was divided by *threadwork*, whose serial
# `make WERROR=1` was ~4 s -- a number that appears nowhere in the plan, which
# is why those multipliers cannot be reproduced from the document alone. This
# script therefore REFUSES to guess: --ref-secs is required (or JC_REF_SECS),
# and the row records device_secs, ref_secs and the ratio, so a change of bench
# does not silently rebase every future row.
#
# HONEST SCOPE, stated up front:
#   - Verdicts are read from POSITIVE MARKERS in the output, never from an exit
#     code (docs/BUILD.md, M368: a `grep -c '^not ok'` pipe read green over a
#     red driver for thirteen milestones).
#   - The tree is shipped with `git archive`, so a row is stamped with a commit
#     and never carries local uncommitted state. The device needs `tar`, not git.
#   - Step 3's footprint has a FALLBACK LADDER, and the row records WHICH
#     instrument produced the number. `/usr/bin/time -v` is exact. The fallback
#     polls /proc/<pid>/status VmHWM, which can MISS THE PEAK of a command that
#     exits in milliseconds (`--version`); when that rung is used the row says
#     so rather than publishing a low number as if it were measured. This is the
#     UNO Q situation (M282: no /usr/bin/time on the image).
#   - Step 5 (a live model turn) is optional and skipped cleanly. Steps 0-4 need
#     no model, no key and no network beyond the ssh hop.
#   - This is NOT part of `make ci` or `make check-target`. It needs a second
#     machine.
#
# Usage:
#   scripts/tier-b-device.sh pi400.local --ref-secs 6.19
#   scripts/tier-b-device.sh alex@192.0.2.10 --label "Pi 400 aarch64" --ref-secs 6.19
#   scripts/tier-b-device.sh phone --ref-secs 6.19 --live http://192.0.2.1:1234/v1
#   scripts/tier-b-device.sh pi400 --ref-secs 6.19 --dry-run
#
# Options:
#   --ref-secs N     reference host serial `make WERROR=1` seconds (REQUIRED)
#   --cc NAME        compiler for the device, exported as CC to every remote
#                    command. Needed where `cc` does not exist: Guix System
#                    ships gcc but neither `cc` nor `c99` (POSIX names c99, not
#                    cc). Without it the Makefile's `CC ?= cc` default makes
#                    every capability PROBE fail, so `make info` reports "no
#                    vsnprintf, no curl, no malloc_trim" -- a far more
#                    misleading row than "no compiler" (M458).
#   --label NAME     row label; defaults to the ssh target
#   --out DIR        results dir (default ./.tier-b-results)
#   --remote DIR     work dir on the device (default ~/jichi-tier-b)
#   --rev REV        git revision to ship (default HEAD)
#   --live URL       also run steps 5 and 5b against this OpenAI-compatible base
#   --live-port N    also run steps 5 and 5b against this host's 127.0.0.1:N,
#                    over the board's own tunnel if it already reaches it, else
#                    over an `ssh -R` this script holds for the turn (M677)
#   --live-model ID  the model id that endpoint serves (default "local"); an
#                    OpenAI-compatible server rejects an id it does not have
#   --live-key-env ENV  the live endpoint authenticates: the host's $ENV must be
#                    set, and the rig writes it to the board's isolated .home as
#                    a .jichi.env (mode 600, value piped over stdin -- never on a
#                    command line, so it is in no ps and no log) that every live
#                    shell sources before the config's apiKeyEnv resolves.
#                    Removed at teardown; --keep leaves it, so a kept dir with a
#                    live key env must not be shared. Needed only for keyed
#                    endpoints (the HRZ gateway); keyless servers (LM Studio over
#                    --live-port) never use it. M956b: the boards re-drive
#                    against a free jlu/* gateway model while the bench's GPU is
#                    down.
#   --keep           leave the remote work dir in place for inspection and
#                    quick follow-up tests (the board re-run recipe uses it:
#                    the built binary, the git repo, and -- with a live key
#                    env -- the sourced .jichi.env all stay, and the printed
#                    follow-up command is copy-paste ready)
#   --dry-run        print what would run, touch nothing
#
# Env: JC_REF_SECS (same as --ref-secs), JC_TB_SSH (ssh command, default "ssh").
set -eu

# The one implementation of JC_SMOKE_TIMEOUT_MULT (M464). This script's logic is
# the original; it lives there now so the other rigs cannot diverge from it again.
. "$(dirname "$0")/_rig_mult.sh"
. "$(dirname "$0")/_rig_live.sh"

REF_SECS="${JC_REF_SECS:-}"
CC_NAME=""
LABEL=""
OUT="./.tier-b-results"
REMOTE_DIR="jichi-tier-b"
REV="HEAD"
LIVE=""
LIVE_PORT=""
# The model id the endpoint serves. An OpenAI-compatible server rejects an id it
# does not have, and the id is not derivable from the URL, so it is an option.
LIVE_MODEL="local"
LIVE_KEY_ENV=""
KEEP=0
DRY=0
TARGET=""

# P6c (M1166): the unit-suite count, as a function that takes the gate log FILE.
# M1166-f (SV:0438): the extraction is the ANCHORED ANY-COUNT line -- the first
# line of the log that is exactly '<N> checks, <M> failures'. The unit summary
# is a bare printf and occupies its own line, and in a check-target run it
# prints before any smoke driver, so it is the FIRST such line, not the last.
# The old unanchored '[0-9]+ checks, 0 failures' was false-green in two ways:
# since M1164 (check-target continues to smoke when test fails) a FAILING unit
# summary ('37966 checks, 4 failures') no longer matched at all, so the
# extraction skipped it and picked up a smoke driver's ok-line that CONTAINS
# '7 checks, 0 failures' mid-line -- a row whose unit suite has 4 failures
# printed 'ok - unit suite: 7 checks, 0 failures'. Anchoring both ends removes
# the mid-line match; dropping the zero from the pattern removes the skip.
# The check-target smoke summary ('smoke: (554 of 555 drivers passed, 3470
# checks)') does not match: it ends in 'checks)' and starts with 'smoke:'.
bdev_units() {
    grep -E '^[0-9]+ checks, [0-9]+ failures$' "$1" 2>/dev/null | head -1
}

# --selftest: plant a gate log in $TMPDIR, assert what bdev_units returns, and
# exit non-zero iff any assertion failed. Runs before any ssh.
# The tooth (P6c): a gate log where the unit line '37960 checks, 0 failures'
# precedes a smoke driver's own '7 checks, 0 failures' line -- bdev_units must
# return the unit line, not the last line.
# The tooth (M1166-f, SV:0438), in the supervisor's own words: a log whose line
# 1 is the REAL failing unit summary '37966 checks, 4 failures', followed by a
# line that is a smoke driver's ok-line CONTAINING the old pattern's bait
# mid-line ('ok 1 - 7 checks, 0 failures'), plus the check-target smoke summary
# line, which must never be mistaken for a unit marker. bdev_units must return
# the failing unit line with BOTH numbers (the failed shape).
if [ "${1:-}" = "--selftest" ]; then
    selftest() {
        d=${TMPDIR:-/tmp}/tier_selftest.$$ ; mkdir -p "$d"
        N=0
        { echo "== check-target: unit suite"
          echo "37960 checks, 0 failures"
          echo "== check-target: smoke tier"
          echo "ok 1 - smoke mini driver"
          echo "7 checks, 0 failures"
          echo "smoke: OK (1 drivers, 7 checks)"
        } > "$d/gate.txt"
        U=$(bdev_units "$d/gate.txt")
        [ "$U" = "37960 checks, 0 failures" ] \
            && echo "ok 1 - bdev_units returns the UNIT line 37960 checks, 0 failures" \
            || { N=1; echo "not ok 1 - bdev_units returns '$U' as the unit count, not the unit suite's line"; }
        [ "$U" = "7 checks, 0 failures" ] \
            && { N=1; echo "not ok 2 - the smoke driver's '7 checks, 0 failures' line was taken as the unit count"; } \
            || echo "ok 2 - the smoke driver's own count is not returned"
        { echo "== smoke only"; echo "smoke: OK (1 drivers, 5 checks)"; } > "$d/gate-smoke.txt"
        S=$(bdev_units "$d/gate-smoke.txt" || true)
        [ -z "$S" ] \
            && echo "ok 3 - a log with no unit marker yields nothing" \
            || { N=1; echo "not ok 3 - no-marker log yielded '$S'"; }
        { echo "== check-target: unit suite"
          echo "37966 checks, 4 failures"
          echo "== check-target: smoke tier"
          echo "ok 1 - 7 checks, 0 failures"
          echo "smoke: (554 of 555 drivers passed, 3470 checks)"
        } > "$d/gate-fail.txt"
        F=$(bdev_units "$d/gate-fail.txt")
        [ "$F" = "37966 checks, 4 failures" ] \
            && echo "ok 4 - a FAILING unit summary is returned with both numbers (the failed shape)" \
            || { N=1; echo "not ok 4 - bdev_units returned '$F' for the failing unit summary, not '37966 checks, 4 failures' (the failed shape)"; }
        [ "$F" = "7 checks, 0 failures" ] \
            && { N=1; echo "not ok 5 - the smoke driver's mid-line '7 checks, 0 failures' bait was taken as the unit count (a row whose unit suite has 4 failures would print ok)"; } \
            || echo "ok 5 - the smoke driver's mid-line bait is not returned"
        { echo "== smoke summary only"
          echo "smoke: (554 of 555 drivers passed, 3470 checks)"
        } > "$d/gate-smokefail.txt"
        SF=$(bdev_units "$d/gate-smokefail.txt" || true)
        [ -z "$SF" ] \
            && echo "ok 6 - the check-target smoke summary line is not a unit marker" \
            || { N=1; echo "not ok 6 - the smoke summary line was matched as a unit marker: '$SF'"; }
        rm -rf "$d"
        if [ $N -eq 0 ]; then echo "b-device selftest: all assertions ok"; else echo "b-device selftest: FAILED"; fi
        exit $N
    }
    selftest
fi
SSH="${JC_TB_SSH:-ssh}"

while [ $# -gt 0 ]; do
    case "$1" in
        --ref-secs) REF_SECS="$2"; shift ;;
        --cc)       CC_NAME="$2";  shift ;;
        --label)    LABEL="$2";    shift ;;
        --out)      OUT="$2";      shift ;;
        --remote)   REMOTE_DIR="$2"; shift ;;
        --rev)      REV="$2";      shift ;;
        --live)     LIVE="$2";     shift ;;
        --live-port) LIVE_PORT="$2"; shift ;;
        --live-model) LIVE_MODEL="$2"; shift ;;
        --live-key-env) LIVE_KEY_ENV="$2"; shift ;;
        --keep)     KEEP=1 ;;
        --dry-run)  DRY=1 ;;
        -h|--help)  awk 'NR>1 && !/^#/{exit} NR>1' "$0"; exit 0 ;;
        -*)         echo "tier-b-device: unknown option: $1" >&2; exit 2 ;;
        *)          [ -n "$TARGET" ] && { echo "tier-b-device: one target only" >&2; exit 2; }
                    TARGET="$1" ;;
    esac
    shift
done

[ -n "$TARGET" ]   || { echo "tier-b-device: need an ssh target (try --help)" >&2; exit 2; }
[ -n "$REF_SECS" ] || { echo "tier-b-device: --ref-secs is required -- a multiplier without its denominator is not reproducible (see the header)" >&2; exit 2; }
[ -n "$LABEL" ]    || LABEL="$TARGET"

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
if [ -n "$CC_NAME" ]; then MAKEV="CC=$CC_NAME "; else MAKEV=""; fi
COMMIT=$(git -C "$REPO_ROOT" rev-parse --short "$REV" 2>/dev/null || echo unknown)

N_OK=0; N_FAIL=0; N_SKIP=0
say()  { echo "== $*"; }
ok()   { N_OK=$((N_OK + 1));     echo "ok - $*";     echo "ok   - $*" >> "$OUT/results.txt"; }
bad()  { N_FAIL=$((N_FAIL + 1)); echo "not ok - $*"; echo "FAIL - $*" >> "$OUT/results.txt"; }
skip() { N_SKIP=$((N_SKIP + 1)); echo "skip - $*";   echo "skip - $*" >> "$OUT/results.txt"; }
note() { echo "$*" >> "$OUT/results.txt"; }

# Run a command on the device, from inside the shipped tree, with an isolated
# HOME so the operator's own config cannot move a number (the M430 rule).
# With --live-key-env, every remote shell first sources the rig's .jichi.env
# (written at step 5) so the live config's apiKeyEnv resolves on the board.
# The [ -r ] guard makes steps 0-4 (before the key file exists) source-nothing
# and run normally; the -r test's exit is absorbed by the || true, so the guard
# never changes the command's exit code.
#
# NO BACKSLASHES in $HOME, and that is load-bearing (first VF2 jlu re-run,
# 2026-10-16): _KEYSRC is expanded by the DRIVER's shell inside dev()'s
# double quotes, where variable-expansion results are NOT reprocessed -- so
# whatever this value holds is what the board receives, verbatim. It must be
# the final-layer text: $HOME expands at the board's sh -lc, where the HOME=
# .home prefix is in effect, to the nested .home. With backslashes (\$HOME)
# the board's final parse sees an ESCAPED dollar and tests the literal path
# ./$HOME/.jichi.env relative to the run dir -- which never exists, so the
# guard silently skipped the source and every live turn 401'd with "key not
# set" while the key-write self-test (built one layer shallower, so its
# \$HOME resolved correctly) passed. A guard that fails by silence is the
# failure class this rig exists to catch. How it was found: a stub SSH that
# prints the driver-constructed board-side string -- the faithful test, since
# the bug only exists in that construction, not in the board-side script read
# in isolation. (First keyed run, VF2 jlu re-run, 2026-10-16.)
_KEYSRC=""
[ -n "$LIVE_KEY_ENV" ] && _KEYSRC='[ -r $HOME/.jichi.env ] && . $HOME/.jichi.env || true; '
dev() { $SSH "$TARGET" "cd \$HOME/$REMOTE_DIR && HOME=\$HOME/$REMOTE_DIR/.home ${MAKEV}sh -lc '$_KEYSRC$1'"; }

# devl -- dev() carrying a REVERSE forward, so the board reaches a model server
# bound to the HOST's loopback for exactly the lifetime of this one command.
#
# WHY (M677). The live step took a `--live <url>` the board had to reach on its
# own, which means the model server must listen on the LAN. Measured on this
# bench: LM Studio binds 127.0.0.1:1234 and nothing else, so that URL was
# unreachable from either Pi and the only way to drive a board was to reconfigure
# the model server to accept connections from the network. The three VM rigs had
# already refused that trade and solved it with `ssh -R`; the boards can use the
# identical trick, and then --live-port names a port on the BOARD's loopback that
# exists only while the turn runs. Proven before it was written in: both Pis
# fetched /v1/models through the forward against an unchanged, loopback-bound
# server.
# devl -- dev() carrying a REVERSE forward, used only when the board cannot
# already reach the endpoint.
#
# WHY THE PROBE BELOW EXISTS, and it is the more useful half of this (M677).
# The first version always forwarded, and `ssh -R` whose forward cannot bind
# prints "Warning: remote port forwarding failed for listen port N" and RUNS
# THE COMMAND ANYWAY, exit 0. Measured on the Pi 400: the rig's forward failed,
# the turn answered regardless, and the row reported two green live turns with
# no indication of which path carried them.
#
# The cause was NOT a stale socket. Both boards on this bench carry a
# deliberate persistent tunnel -- `ssh -N -R 1234:127.0.0.1:1234` with
# ServerAliveInterval and ExitOnForwardFailure already set -- so the port was
# already correctly forwarded and the rig was trying to bind it a second time.
# Adding ExitOnForwardFailure here alone would therefore have BROKEN a working
# bench: the rig would abort precisely where the operator had already done the
# work.
#
# So the rig asks the board first. If it can already reach the endpoint, that
# path is used and NAMED in the results; if it cannot, the rig makes its own
# forward and a bind failure is then a real failure rather than a warning that
# scrolls past. Either way the row says which transport carried it, which is
# the thing whose absence made the log unreadable.
devl() {
    $SSH -o ExitOnForwardFailure=yes -R "$LIVE_PORT:127.0.0.1:$LIVE_PORT" "$TARGET" \
        "cd \$HOME/$REMOTE_DIR && HOME=\$HOME/$REMOTE_DIR/.home ${MAKEV}sh -lc '$_KEYSRC$1'"
}

# Can the board already reach the endpoint on its own? Answered by asking IT,
# not by looking at this host's process list.
dev_can_reach() {
    $SSH "$TARGET" "curl -s -o /dev/null --max-time 5 http://127.0.0.1:$LIVE_PORT/v1/models" \
        >/dev/null 2>&1
}

if [ "$DRY" -eq 1 ]; then
    echo "tier-b-device: DRY RUN"
    echo "  target      : $TARGET"
    echo "  label       : $LABEL"
    echo "  revision    : $REV ($COMMIT)"
    echo "  ref secs    : $REF_SECS   (denominator for JC_SMOKE_TIMEOUT_MULT)"
    echo "  remote dir  : ~/$REMOTE_DIR"
    echo "  results     : $OUT/results.txt"
    if [ -n "$LIVE_PORT" ]; then
        echo "  live        : $LIVE_MODEL over a reverse forward on port $LIVE_PORT"
    elif [ -n "$LIVE" ]; then
        echo "  live        : $LIVE_MODEL at $LIVE (the board must reach this itself)"
    else
        echo "  live        : <skipped -- pass --live-port or --live>"
    fi
    echo
    echo "would run, in order:"
    echo "  0. identity     uname -a; /etc/os-release; gcc --version; ldd --version; nproc; free -m"
    echo "  1. build        make clean && make info; time make WERROR=1; make SIZE=1; size jichi"
    echo "  2. gate         JC_SMOKE_TIMEOUT_MULT=<computed> make check-target"
    echo "  3. footprint    /usr/bin/time -v  ->  else poll /proc/<pid> VmHWM (labelled)"
    echo "  4. offline      doctor; context; map | head -20; describe"
    echo "  5. live turn   the shared driven task (scripts/_rig_live.sh)   (--live/--live-port)"
    exit 0
fi

mkdir -p "$OUT"
# Clear the PER-STEP artifacts too, not just results.txt. Each is written when
# its step runs, so a run that dies partway used to leave last run's file
# sitting there looking current, and a reader -- or a monitor -- could not tell
# which run an artifact belonged to. That is the same "a stale answer is
# indistinguishable from this answer" trap this rig exists to avoid; it caught
# me reading a previous row's gate.txt during M459. Removed BY NAME rather than
# wiping $OUT, since --out may point somewhere with other content in it.
for _f in build doctor footprint gate identity info live map size; do
    rm -f "$OUT/$_f.txt"
done
: > "$OUT/results.txt"
note "# tier-b-device row: $LABEL"
note "# date        : $(date -u +%Y-%m-%dT%H:%M:%SZ)"
note "# driver host : $(uname -srm) / $(hostname)"
note "# revision    : $REV ($COMMIT)"
note "# ref_secs    : $REF_SECS (serial make WERROR=1 on the driver host)"
note ""

say "tier-b-device -- $LABEL ($TARGET), rev $COMMIT"

# ---------------------------------------------------------------- reachability
if $SSH -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" true 2>/dev/null; then
    ok "ssh reachable: $TARGET"
else
    bad "ssh not reachable: $TARGET (no row can be produced)"
    say "totals: $N_OK ok, $N_FAIL failed, $N_SKIP skipped -- $OUT/results.txt"
    exit 1
fi

# ------------------------------------------------------------------- ship tree
say "shipping tree ($COMMIT) to ~/$REMOTE_DIR"
$SSH "$TARGET" "rm -rf \$HOME/$REMOTE_DIR && mkdir -p \$HOME/$REMOTE_DIR/.home"
if git -C "$REPO_ROOT" archive --format=tar "$REV" \
     | $SSH "$TARGET" "tar xf - -C \$HOME/$REMOTE_DIR"; then
    ok "tree shipped at $COMMIT"
else
    bad "could not ship the tree"
    exit 1
fi

# `git archive` deliberately carries no .git -- that is what makes the shipped
# tree clean and commit-stamped. But tests/test_git.c returns early when the cwd
# is not a git repo ("skipping git integration"), so a device row silently ran
# FOUR CHECKS FEWER than a host run: 11,589 against 11,593, measured on the Pi
# 400 and reproduced exactly by unpacking the same archive into a non-repo
# directory on the host. An unexplained delta in a comparison table is the thing
# this whole rig exists to prevent -- and worse, it meant jichi's git tools had
# never once been exercised on ARM.
#
# So: make the shipped tree a real repository at a known state. Cheap,
# deterministic, and it restores the row's comparability to a host run.
#
# `add -A -f`: the tree holds tracked files under ignored paths (five pages
# below .jichi/). A plain `add -A` in the fresh repository leaves them out, and
# the row then reads five pages low: release_text_lint C6 said "pages 572,
# floor 576" on the Pi 500 at 0.15.1's verification. The BSD and illumos rigs
# have forced since P46; tests/smoke/shipped_repo_lint.sh holds all of them.
if $SSH "$TARGET" "cd \$HOME/$REMOTE_DIR && git init -q . >/dev/null 2>&1 && \
        git -c user.email=bench@invalid -c user.name=bench add -A -f >/dev/null 2>&1 && \
        git -c user.email=bench@invalid -c user.name=bench commit -qm 'shipped $COMMIT' >/dev/null 2>&1"; then
    ok "shipped tree made a git repo (so the git-tool checks run, as on a host)"
else
    skip "could not git-init on the device -- git-integration checks will skip (row will read 4 checks low)"
fi

# ------------------------------------------------------------- step 0 identity
say "step 0 -- identity"
note "## step 0 -- identity (verbatim)"
# Every probe is individually tolerant: identity is a RECORD, not a gate, and a
# platform that lacks one of these is exactly the platform worth recording. On
# Termux there is no /etc/os-release and no `free`, which used to fail the whole
# step and lose the rest of the block with it (M459).
# `[ -r ... ] &&` before the dot, NOT `|| true` after it: `.` is a POSIX SPECIAL
# BUILTIN, so a failed source EXITS a non-interactive shell and `|| true` cannot
# catch it. On Termux there is no /etc/os-release, and the step died there
# silently after uname, losing every probe below it (M459).
if dev 'uname -a || true; [ -r /etc/os-release ] && . /etc/os-release && echo "os: $PRETTY_NAME"; \
        { cc --version 2>/dev/null || gcc --version 2>/dev/null; } | head -1 || true; \
        ldd --version 2>&1 | head -1 || true; \
        echo "nproc: $(nproc 2>/dev/null || echo ?)"; free -m 2>/dev/null | head -2 || true; \
        echo IDENTITY_OK' \
        > "$OUT/identity.txt" 2>&1 && grep -q '^IDENTITY_OK$' "$OUT/identity.txt"; then
    sed 's/^/    /' "$OUT/identity.txt" >> "$OUT/results.txt"
    ok "identity captured"
else
    bad "identity step failed"
fi
note ""

# ------------------------------------------------------- step 1 configure+build
say "step 1 -- build (this wall clock IS the CPU signal)"
note "## step 1 -- build"
dev 'make clean >/dev/null 2>&1; make info' > "$OUT/info.txt" 2>&1 \
    && { sed 's/^/    /' "$OUT/info.txt" >> "$OUT/results.txt"; ok "make info recorded"; } \
    || bad "make info failed"

# Serial build, timed on the device, to match how ref_secs was measured.
# The subtraction is done with awk, NOT bc: bc is absent on a stock Raspberry Pi
# OS image, and its absence used to be silent and dangerous. `secs=?` flowed into
# the multiplier awk below, where `d <= 0` compared the STRING "?" against "0" --
# "?" sorts higher, so the guard passed, "?"/ref evaluated to 0, and the clamp
# turned that into JC_SMOKE_TIMEOUT_MULT=1. On the SLOWEST board in the fleet.
# A missing tool produced the tightest possible deadlines and a plausible-looking
# number instead of an error. awk is POSIX and present everywhere the gate runs.
#
# LC_ALL=C, and it is load-bearing (M657c). awk's printf "%.2f" formats through
# LC_NUMERIC, so on a device with a German locale the elapsed seconds came back
# as "30,45" -- not numeric to the shell guard below, so `jc_rig_mult` refused
# it and the whole Pi 400 row was abandoned after a clean build. The refusal was
# right; the number should never have had a comma in it. A figure produced for a
# machine is formatted in the C locale, wherever the machine happens to live.
# Every device row before this one happened to be an English-locale image, which
# is why a rig that cannot measure a German board shipped and passed.
#
# build.err goes to /var/tmp, spelled literally, for the same reason the results
# file lives outside the tree -- and the FIRST attempt wrote "$HOME/..." which
# did not survive the trip through the rig's quoting and ssh: what arrived was
# relative, so the capture landed at `<shipped tree>/.home/jichi-tb-build.err`
# and snapshot_lint check 14 reported it as an untracked file. Twice, in two
# different steps of this same edit. The check caught both; I caught neither.
# The reason: the rig makes the shipped tree a git repository so the git-tool checks
# run, and `snapshot_lint` check 14 then correctly reports the rig's own stderr
# capture as an untracked file and fails the gate. "A rig should not be able to
# dirty the tree it tests" -- this was the fourth instance in this project, and
# the first one caught by a check rather than by a person.
dev 'S=$(date +%s.%N); LC_ALL=C make WERROR=1 >/dev/null 2>/var/tmp/jichi-tb-build.err; RC=$?; E=$(date +%s.%N); \
     echo "rc=$RC"; echo "secs=$(LC_ALL=C awk -v a="$E" -v b="$S" "BEGIN{printf \"%.2f\", a-b}" 2>/dev/null)"; \
     tail -5 /var/tmp/jichi-tb-build.err' > "$OUT/build.txt" 2>&1 || true

BUILD_RC=$(sed -n 's/^rc=//p' "$OUT/build.txt" | head -1)
DEV_SECS=$(sed -n 's/^secs=//p' "$OUT/build.txt" | head -1)

if [ "${BUILD_RC:-1}" = "0" ]; then
    ok "WERROR=1 build clean on the device (${DEV_SECS}s)"
else
    bad "WERROR=1 build FAILED on the device -- this is a portability finding"
    sed 's/^/    /' "$OUT/build.txt" >> "$OUT/results.txt"
fi

# Multiplier: ceil(device / reference). Computed, never guessed.
#
# The arithmetic and its numeric validation moved to scripts/_rig_mult.sh at M464,
# unchanged, because two other rigs needed it and had each got it wrong in a
# different way (one baked a bench's 6.19 s in as a literal 6; one computed no
# multiplier at all and ran with the default of 1). The reason the validation is
# load-bearing is recorded there: awk compares a non-numeric -v operand as a
# STRING, so a `secs=?` from a failed timing passed a `d <= 0` guard, divided to
# 0, and was clamped to 1 -- the tightest deadline, on the slowest board.
MULT=$(jc_rig_mult "${DEV_SECS:-}" "$REF_SECS") || MULT=""

if [ -n "$MULT" ] && [ "$MULT" -ge 1 ] 2>/dev/null; then
    note "    build: device ${DEV_SECS}s / ref ${REF_SECS}s => JC_SMOKE_TIMEOUT_MULT=$MULT"
    ok "multiplier computed: $MULT (${DEV_SECS}s / ${REF_SECS}s)"
else
    bad "multiplier NOT derivable: device build time was '${DEV_SECS:-<empty>}'. A guessed multiplier makes every timing in this row meaningless, so no row is produced. Check that the device timed its build (date +%s.%N and awk must both work there)."
    note "    build: device time '${DEV_SECS:-<empty>}' is not numeric -- row abandoned"
    say "totals: $N_OK ok, $N_FAIL failed, $N_SKIP skipped -- $OUT/results.txt"
    exit 1
fi

dev 'make clean >/dev/null 2>&1; make SIZE=1 >/dev/null 2>&1 && { size jichi; ls -l jichi; }' \
    > "$OUT/size.txt" 2>&1 \
    && { sed 's/^/    /' "$OUT/size.txt" >> "$OUT/results.txt"; ok "SIZE=1 binary measured"; } \
    || bad "SIZE=1 build failed"
note ""

# ---------------------------------------------------------------- step 2 gate
say "step 2 -- the portable gate (JC_SMOKE_TIMEOUT_MULT=$MULT)"
note "## step 2 -- make check-target (mult $MULT)"
# TMPDIR on DISK, not /tmp (M657c). On the Pi Zero 2 W /tmp is a 213 MB tmpfs --
# half of the board's 425 MB of RAM -- and the smoke tier's own fixtures fill it
# to 100%. The failure does not read like a full disk: drivers report
# `printf: I/O error` and "cannot open .../files", and six checks announce that
# their own matcher is "meaningless", which reads as a defect in jichi. It is an
# environment limit, and the rig is what should know about it. M457 routed every
# fixture path through TMPDIR for exactly this; the rig simply never set one.
# /var/tmp, spelled literally. The first version of this line wrote
# TMPDIR=\$HOME/... and the escaping did not survive the trip through the rig's
# own double quotes and ssh: what arrived was RELATIVE, so the tier built its
# fixtures at `<shipped tree>/.home/jichi-tb-tmp/` -- inside the repository --
# and `make-snapshot` refused with "refusing a destination inside the
# repository". A rig that dirties the tree it tests, again, in the very edit
# that was fixing a rig that dirties the tree it tests. Caught by snapshot_lint
# rather than by me. /var/tmp needs no expansion, is disk-backed on every target
# in this fleet (only /tmp is tmpfs), and is POSIX's place for temporary files
# that may be large.
dev "make clean >/dev/null 2>&1; \
     TMPDIR=/var/tmp LC_ALL=C JC_SMOKE_TIMEOUT_MULT=$MULT JC_SMOKE_KEEP_GOING=1 \
     make check-target" \
    > "$OUT/gate.txt" 2>&1 || true

# Positive markers only: the unit summary line must be PRESENT, and a row is
# ok on it only when its failures are ZERO. Since M1166-f (SV:0438) a FAILING
# unit summary is recorded as a failed shape with BOTH numbers, never skipped
# to a smoke driver's mid-line 'N checks, 0 failures'.
# P6c: the unit count is extracted by bdev_units (defined above), so this line
# and the --selftest share one implementation.
UNITS=$(bdev_units "$OUT/gate.txt" || true)
# Split the anchored '<N> checks, <M> failures' line into its two numbers.
# Both are non-empty iff UNITS came from bdev_units (its pattern guarantees the
# shape), so the ok test below is: line present AND failures zero.
COUNT=$(printf '%s\n' "$UNITS" | sed -n 's/^\([0-9][0-9]*\) checks, [0-9][0-9]* failures$/\1/p')
FAILS=$(printf '%s\n' "$UNITS" | sed -n 's/^[0-9][0-9]* checks, \([0-9][0-9]*\) failures$/\1/p')
# JC_SMOKE_KEEP_GOING=1 above is what makes a count EXIST on a failing row, and
# it is the root cause of the gap this page and PLATFORM_RETEST.md both record.
# Without it the tier stops at the first failing driver and never prints its
# summary, so the rig had nothing to extract -- the Pi 400 was filed for months
# as "green without a driver count" and the Pi Zero produced neither shape of the
# marker today. The BSD rig has set it since M466 ("report EVERY failing driver
# in this one boot") and the device rig never did. Matching both shapes below is
# necessary and was not sufficient.
#
# BOTH SHAPES, because a row that FAILS is the one whose denominator a reader
# wants (2026-09-18). This matched only `smoke: OK (N drivers, M checks)`, so a
# partly-green device came back with **no driver count at all** and its coverage
# debt was not a large number, it was not a number -- which is exactly what
# PLATFORM_RETEST.md records for the Pi 400 and why that row sat uncomputable.
# The same gap was found and fixed in tier-v-bsd.sh the same day; this is the
# sibling that page said had not been checked.
SMOKE=$(grep -oE 'smoke: OK \([0-9]+ drivers, [0-9]+ checks\)|smoke: \([0-9]+ of [0-9]+ drivers passed, [0-9]+ checks\)' \
        "$OUT/gate.txt" | tail -1 || true)

# ok ONLY when the anchored unit line exists AND its failures are zero; a
# failing unit summary is the failed shape with BOTH numbers (the count and
# the failure count are exactly what the reader wants on a red row); a missing
# line is the empty shape.
if [ -n "$UNITS" ]; then
    if [ -n "$FAILS" ] && [ "$FAILS" -eq 0 ] 2>/dev/null; then
        ok "unit suite: $UNITS"; note "    $UNITS"
    else
        bad "unit suite: $UNITS"; note "    $UNITS (the unit suite FAILED)"
        grep 'FAILED (in suite)' "$OUT/gate.txt" 2>/dev/null \
            | sed 's/^/      /' >> "$OUT/results.txt" || true
    fi
else bad "unit suite: no '<N> checks, <M> failures' marker in the output (the unit suite did not produce a summary line)"; fi

# A count that is not "OK" is still a RESULT, and is recorded as one: the row
# says how much of the tier ran, and the failing drivers are named below.
case "$SMOKE" in
    "smoke: OK"*) ok "smoke tier: $SMOKE"; note "    $SMOKE" ;;
    "smoke: ("*)  bad "smoke tier did not fully pass -- $SMOKE"; note "    $SMOKE"
                  grep 'FAILED (in suite)' "$OUT/gate.txt" 2>/dev/null \
                      | sed 's/^/      /' >> "$OUT/results.txt" || true ;;
    *)            bad "smoke tier: no driver-count marker of EITHER shape in the output" ;;
esac

if [ -z "$UNITS" ] || [ -z "$SMOKE" ]; then
    note "    (last 20 lines of the gate output)"
    tail -20 "$OUT/gate.txt" | sed 's/^/      /' >> "$OUT/results.txt"
fi
note ""

# ----------------------------------------------------------- step 3 footprint
say "step 3 -- footprint"
note "## step 3 -- footprint"
if dev 'command -v /usr/bin/time >/dev/null && /usr/bin/time -v true >/dev/null 2>&1' 2>/dev/null; then
    INSTR="/usr/bin/time -v (exact peak)"
    dev 'make >/dev/null 2>&1; \
         for c in "--version" "doctor"; do \
           printf "%s: " "$c"; \
           /usr/bin/time -v ./jichi $c 2>&1 >/dev/null | sed -n "s/.*Maximum resident set size (kbytes): //p"; \
         done' > "$OUT/footprint.txt" 2>&1 || true
else
    INSTR="polled /proc/<pid> VmHWM -- MAY UNDER-REPORT a fast command; see header"
    dev 'make >/dev/null 2>&1; \
         for c in "--version" "doctor"; do \
           ./jichi $c >/dev/null 2>&1 & p=$!; hi=0; \
           while [ -d /proc/$p ]; do \
             v=$(sed -n "s/^VmHWM:[ \t]*\([0-9]*\).*/\1/p" /proc/$p/status 2>/dev/null || echo 0); \
             [ -n "$v" ] && [ "$v" -gt "$hi" ] 2>/dev/null && hi=$v; \
           done; wait $p 2>/dev/null; printf "%s: %s\n" "$c" "$hi"; \
         done' > "$OUT/footprint.txt" 2>&1 || true
fi
note "    instrument: $INSTR"
if [ -s "$OUT/footprint.txt" ]; then
    sed 's/^/    /' "$OUT/footprint.txt" >> "$OUT/results.txt"
    ok "footprint recorded via $INSTR"
else
    bad "footprint could not be measured"
fi
note ""

# ---------------------------------------------------- step 4 offline surfaces
say "step 4 -- offline surfaces (no network, no key)"
note "## step 4 -- offline surfaces"
# doctor exits 1 whenever it finds a problem, and since M709 (jichi chooses no
# model) a config-less HOME -- this step's -- always has two: no model is
# configured, so no server can be reached. Its exit code therefore says nothing
# about the platform. It RAN if it printed its summary line, which goes on the row
# (M881: every board failed here after M709; found by the Pi 400's dress rehearsal).
if dev './jichi doctor 2>&1; echo "doctor exit $?"' > "$OUT/doctor.txt" 2>&1 \
   && grep -E -q '^[0-9]+ ok, [0-9]+ warnings?, [0-9]+ problems?$' "$OUT/doctor.txt"; then
    ok "offline: doctor ran ($(grep -E '^[0-9]+ ok, ' "$OUT/doctor.txt" | tail -n 1))"
else
    bad "offline: doctor did not run to its summary line"
fi
for sub in context describe; do
    if dev "./jichi $sub >/dev/null 2>&1"; then ok "offline: $sub ran"
    else bad "offline: $sub failed"; fi
done
# A POSITIVE MARKER, like every other check here. This used to accept any
# non-empty capture -- and ssh's own "Warning: Permanently added ... to the list
# of known hosts" is non-empty, so the check passed on a device where `map` could
# not even DYNAMICALLY LINK (a Termux libcurl/openssl mismatch, M459). The rest of
# this script reads verdicts from markers precisely so a failure cannot masquerade
# as output; this one line did not, and it lied on the first device that broke.
if dev './jichi map >/dev/null 2>&1 && echo MAP_OK' > "$OUT/map.txt" 2>&1 \
   && grep -q '^MAP_OK$' "$OUT/map.txt"; then
    ok "offline: map ran"
else
    bad "offline: map failed"
fi
note ""

# --------------------------------------------------------- step 5 live turn
# The DRIVEN step. The TASK -- both prompts, the nonce, the config, the fixture
# -- is scripts/_rig_live.sh, shared with every other rig so the rows are
# comparable. Only the TRANSPORT is this rig's own: `dev`/`devl` drive a
# physical board over the LAN, cd into a run directory under a nested $HOME, so
# every path here is RELATIVE. That is why this calls the task functions rather
# than jc_rig_live, which assumes the tier-v guests' absolute layout.
say "step 5 -- live turn"
note "## step 5 -- live turn"
if [ -z "$LIVE" ] && [ -z "$LIVE_PORT" ]; then
    skip "live turn not attempted (no --live/--live-port); steps 0-4 need no model"
    note "    not attempted -- no endpoint given"
else
    # A keyed endpoint: the host's $LIVE_KEY_ENV value is written to the
    # board's isolated .home over STDIN (the rig's .jichi.env; the Athlon
    # row's method). The remote shell builds the export line from stdin
    # contents, so the secret is on no command line, in no ps, and in no
    # log. Steps 0-4 need no key, which is why it lands at step 5, not at
    # ship time.
    if [ -n "$LIVE_KEY_ENV" ]; then
        if [ -z "$(eval "printf '%s' \"\${$LIVE_KEY_ENV:-}\"")" ]; then
            bad "--live-key-env $LIVE_KEY_ENV is not set on this host -- the live turns cannot authenticate"
        else
            # mkdir -p .home: dev() assumes it (HOME=$HOME/.../.home); the rig
            # never created it before keyed endpoints existed.
            eval "printf '%s' \"\${$LIVE_KEY_ENV}\"" | $SSH "$TARGET" \
                "umask 077; v=\$(cat); mkdir -p \$HOME/$REMOTE_DIR/.home; \
                 printf 'export $LIVE_KEY_ENV=\\\"%s\\\"\\n' \"\$v\" > \$HOME/$REMOTE_DIR/.home/.jichi.env; \
                 chmod 600 \$HOME/$REMOTE_DIR/.home/.jichi.env; \
                 HOME=\$HOME/$REMOTE_DIR/.home sh -lc '. \$HOME/.jichi.env && [ -n \"\${'$LIVE_KEY_ENV':-}\" ]' \
                 && echo KEYENV_OK" \
                | grep -q '^KEYENV_OK$' \
                && ok "key env $LIVE_KEY_ENV on the board's isolated .home (mode 600, stdin-piped, sourced back OK)" \
                || bad "could not write (or source back) the key env to the board"
        fi
    fi

    # --live-port tunnels to the HOST's loopback (preferred; needs no model
    # server reconfiguration). --live takes a URL the board reaches itself.
    if [ -n "$LIVE_PORT" ]; then
        _lurl="http://127.0.0.1:$LIVE_PORT/v1"
        if dev_can_reach; then
            _run=dev
            ok "transport: the board already reaches port $LIVE_PORT (an existing forward)"
            note "    transport: existing forward on the board -- the rig made none"
        else
            _run=devl
            note "    transport: the rig's own reverse forward on port $LIVE_PORT"
        fi
    else
        _lurl="$LIVE"
        _run=dev
        note "    transport: the board reaches $LIVE itself (no forward)"
    fi

    # A RELATIVE path: `dev` already cds into the run directory, and $HOME
    # inside it is the nested .home, so `$HOME/live.json` resolved to a path
    # that did not exist and jichi reported `config file not found`.
    # A keyed endpoint uses apiKeyEnv (M698): the NAME of the variable, so the
    # secret stays out of the config file and out of ps; dev/devl source the
    # rig's .jichi.env for exactly this.
    if [ -n "$LIVE_KEY_ENV" ]; then
        jc_rig_live_config "$LIVE_MODEL" "$_lurl" "$LIVE_KEY_ENV" | $_run "cat > live.json" 2>/dev/null || true
    else
        jc_rig_live_config "$LIVE_MODEL" "$_lurl" | $_run "cat > live.json" 2>/dev/null || true
    fi

    _p_live=$(jc_rig_live_prompt_wire)
    if $_run "./jichi --config live.json --prompt-b64 $_p_live --output json" \
        > "$OUT/live.txt" 2>&1 && grep -q '"text"' "$OUT/live.txt"; then
        ok "live turn answered against $_lurl"
        sed 's/^/    /' "$OUT/live.txt" | head -5 >> "$OUT/results.txt"
    else
        bad "live turn did not produce a JSON answer against $_lurl"
        tail -10 "$OUT/live.txt" | sed 's/^/    /' >> "$OUT/results.txt"
    fi

    # ------------------------------------------------ step 5b: the AGENT LOOP
    # The turn above proves the wire and nothing else: no tool is chosen, none
    # executed, no second turn consumes a result. A row green on the text turn
    # alone can be a row where jichi executes nothing.
    _phrase=$(jc_rig_live_phrase TIER-B)
    _p_tool=$(jc_rig_live_prompt_tool)
    say "step 5b -- agentic turn (a tool the model must actually run)"
    note "## step 5b -- agentic turn"
    $_run "mkdir -p ws" >/dev/null 2>&1 || true
    jc_rig_live_fixture "$_phrase" | $_run "cat > ws/note.txt" 2>/dev/null || true
    if $_run "cd ws && ../jichi --config ../live.json --auto -q --prompt-b64 $_p_tool \
< /dev/null" > "$OUT/live-tool.txt" 2>&1 \
       && grep -q "$_phrase" "$OUT/live-tool.txt"; then
        ok "agentic turn: the model called a tool and reported $_phrase"
        note "    phrase $_phrase returned -- the tool ran and its result was used"
    else
        bad "agentic turn did NOT return the phrase -- the model may have \
described the tool call instead of invoking it (doctor --live classifies this \
as \`text\`), or the loop does not execute tools on this platform"
        tail -12 "$OUT/live-tool.txt" 2>/dev/null | sed 's/^/    /' >> "$OUT/results.txt"
    fi
fi
note ""

# ------------------------------------------------------------------- teardown
if [ "$KEEP" -eq 1 ]; then
    say "keeping ~/$REMOTE_DIR on the device (--keep)"
    if [ -n "$LIVE_KEY_ENV" ]; then
        note "    KEPT: the board's isolated .home still holds the live key env -- do not share that dir"
        # Single-quoted outer so the USER'S local shell passes the arg verbatim
        # (no local ~ or $ expansion); the board's login shell expands ~ and the
        # relative . ./.jichi.env needs no $HOME at all. Verified 2026-10-16 on
        # the VF2 with a fake key: PROBE_KEY=[sk-fake]. The 2>/dev/null makes an
        # already-cleaned key a no-op, not an error.
        say "follow-up tests on the kept board (replace <your command>; the key env sources itself):"
        say "  $SSH $TARGET 'cd ~/$REMOTE_DIR/.home && . ./.jichi.env 2>/dev/null; <your command>'"
        say "when done:  $SSH $TARGET 'rm -f ~/$REMOTE_DIR/.home/.jichi.env'"
    fi
else
    $SSH "$TARGET" "rm -rf \$HOME/$REMOTE_DIR" 2>/dev/null || true
fi

note "## totals: $N_OK ok, $N_FAIL failed, $N_SKIP skipped"
say "totals: $N_OK ok, $N_FAIL failed, $N_SKIP skipped -- $OUT/results.txt"
[ "$N_FAIL" -eq 0 ]
