# _smoke.sh - shared lib for the Python-free smoke tier (M209).
#
# Sourced (not executed) by every tests/smoke/*.sh driver. Strict POSIX sh:
# no `local`, no `[[`, no bashisms -- enforced by smoke_lint.sh. The tier's
# _e2e.py analog: TAP emission, temp/HOME isolation, mockmodel lifecycle,
# config heredocs, and a timeout fallback for boxes without timeout(1).
#
# Drivers: call t_plan FIRST, one t_ok/t_fail per check, t_done LAST.
# Run jichi as "$BIN" with stdin closed (< /dev/null) -- an open stdin on a
# non-TTY is read as prompt context and blocks a headless run forever.

# --- paths / env -------------------------------------------------------------
# $0 is the sourcing driver's path; drivers live beside this file.
SMOKE_DIR=$(cd "$(dirname "$0")" && pwd)
SMOKE_ROOT=$(cd "$SMOKE_DIR/../.." && pwd)
BIN="${JC_SMOKE_BIN:-$SMOKE_ROOT/jichi}"
SMOKE_TOOLS="$SMOKE_ROOT/tests/tools"

# Deterministic output; the caller's terminal must not leak into asserts.
LANG=C; LC_ALL=C; NO_COLOR=1
export LANG LC_ALL NO_COLOR

# A make ABOVE the tier must not reach the makes a driver starts (F46,
# 2026-12-03). make hands the variables of its command line down TWICE: as
# MAKEFLAGS, which a make below reads as its own command line, and as plain
# environment variables of the same names. So a driver that asks `make -n ...`
# for "the gate's flags", or builds in a copy, judged something else when the
# tier was started by `make SAN=1 ... smoke` (a nightly: o2_unit_stage red on
# the sanitizer's flags), by `make cov-smoke FAULT=1`, or by `make ci`, which
# runs `$(MAKE) WERROR=1 smoke` -- and something else again when run alone.
# Every driver sources this file first, so this is the one place. What goes:
# every variable the make above was given on ITS command line (their names are
# in MAKEFLAGS, after ` -- `), then MAKEFLAGS, MFLAGS and MAKELEVEL themselves.
# What stays: the toolchain's names, CC, LD and AR. `make CC=gcc smoke` is how a
# system without a `cc` runs this tier at all (M458), nine drivers compile a
# fixture with ${CC:-cc}, and CC then reaches a driver's make as an environment
# default, which the driver's own `CC=...` still overrides. WERROR stays too:
# how strict a run is, is the caller's word about the whole run, as the
# compiler is. `make ci` runs the tier as `$(MAKE) WERROR=1 smoke`, and a driver
# that builds in a copy (release_mode builds the whole agent) passes no WERROR
# of its own: it compiled with -Werror in the gate only because the gate's
# reached it. The first form of this block took that away with the rest
# (measured: 195 of release_mode's 199 compiles had -Werror before, 2 after),
# so a warning in the release build would have failed nothing. A rig that runs
# `make check-target` gives no WERROR, and its drivers build without it, as
# before. MAKE stays: make
# exports it, and smoke_make below reads it (M661). A variable a person exports
# by hand before starting the tier is not make's doing and is left alone.
# Clearing MAKEFLAGS alone was the first form of this, and it changed nothing
# a driver's make saw: tests/smoke/make_inherit_lint.sh showed that at once.
_jc_mf=${MAKEFLAGS-}
case "$_jc_mf" in
    *' -- '*) _jc_mf=${_jc_mf#* -- } ;;
    *) _jc_mf= ;;
esac
if [ -n "$_jc_mf" ]; then
    # An escaped character (a space inside a value) must not start a new word.
    for _jc_n in $(printf '%s\n' "$_jc_mf" | sed -e 's/\\./_/g' | tr ' ' '\n' \
                   | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p'); do
        case "$_jc_n" in
            CC|LD|AR|WERROR) ;;
            *) unset "$_jc_n" ;;
        esac
    done
fi
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES _jc_mf _jc_n

# --- TAP ---------------------------------------------------------------------
T_PLAN=0; T_N=0; T_FAILED=0

t_plan() {
    T_PLAN=$1
    echo "1..$1"
}

# smoke_plain FILE -- the file with ANSI escape sequences removed, portably.
#
# WHY THIS EXISTS (M471). Five drivers stripped escapes with
# `sed 's/\x1b[\[][0-9;?]*[a-zA-Z]//g'`, and **`\xNN` is a GNU sed extension**.
# POSIX sed has no such escape, so on OpenBSD the pattern matches nothing and every
# escape survives into the text the driver then searches.
#
# MEASURED OUTCOME, because the first guess was too tidy. This was predicted to be
# all three of OpenBSD's remaining smoke failures and it was ONE of them:
#
#   setup_keyfile       FIXED -- 28/28 after this change. Its width check counted the
#                       surviving escapes as columns and reported "3 line(s) over 76
#                       columns: [J  test command ... [31C[?2004h" -- a quoted line
#                       made mostly OF escapes, which is the tell that the stripper
#                       had silently done nothing.
#   sessions_footprint  STILL FAILS ("could not read the /context arena gauge")
#   turn_scratch        STILL FAILS ("could not read the turn-scratch gauge")
#
# So those two have a DIFFERENT cause, still undiagnosed. Both greps look POSIX-clean
# (`grep -o 'Arenas: session [0-9]* KB'`), so the text is likely absent or wrapped in
# the PTY transcript rather than mis-parsed. Recorded rather than guessed at again.
#
# The escape itself is nonetheless the same family as the `\b` of M466 and the GNU
# `\|` before it: a construct that is correct on every machine this project is
# developed on and matches nothing on a BSD.
#
# A literal ESC byte from printf is POSIX and works everywhere. One
# implementation, so the next driver that needs it cannot reintroduce the bug.
smoke_plain() {
    _sp_esc=$(printf '\033')
    sed "s/${_sp_esc}\[[0-9;?]*[a-zA-Z]//g" "$1" 2>/dev/null
}

# printf, never echo, for anything carrying a message. `echo` expands backslash
# escapes in dash (Linux /bin/sh) and in ksh (OpenBSD /bin/sh), so a diagnostic
# quoting the code it just rejected was CORRUPTED BY that code: a finding about a
# stray \b printed as a backspace and vanished from its own report, which cost a
# few minutes of believing a lint had matched a line that did not contain the
# pattern (2026-08-17). The message is an argument to %s here, so backslashes and
# percent signs both survive verbatim.
t_ok() {
    T_N=$((T_N + 1))
    printf 'ok %s - %s\n' "$T_N" "$1"
}

t_fail() {
    T_N=$((T_N + 1))
    T_FAILED=$((T_FAILED + 1))
    printf 'not ok %s - %s\n' "$T_N" "$1"
}

# Skip the whole driver (exit 0, empty TAP plan): for a check that this
# build legitimately cannot run (e.g. faults.sh without FAULT=1). Assert
# nothing rather than weaken the assertion -- mirrors _e2e.skip.
# smoke_bgrep FILE [grep args...] -- grep a capture that contains control bytes.
#
# `grep -a` ("treat binary as text") is GNU-only. illumos's grep rejects it
# outright -- `grep: illegal option -- a`, exit 2 -- which is how three pty
# drivers failed there after M661 fixed the pty itself (tui_learn,
# tui_learn_apply, tui_model_name). The reason -a was wanted is that a pty
# capture contains NUL bytes, and that is the ONLY thing making grep call the
# file binary; stripping them is POSIX and does the same job everywhere.
#
# FILE comes first because the file is what needs transforming, and putting it
# last would mean parsing argv in sh to find it.
smoke_bgrep() {
    _bg_f="$1"; shift
    tr -d '\000' < "$_bg_f" | grep "$@"
}

t_skip() {
    echo "1..0"
    printf '# skip: %s\n' "$1"
    exit 0
}

# Skip ONE check and keep going: emits the TAP SKIP directive and COUNTS toward
# the plan, so the checks after it still run and t_done's denominator stays
# honest. Use where a single check needs something this host lacks (a locale, a
# device) while the rest of the driver remains meaningful.
#
# This exists because t_skip above is a WHOLE-DRIVER verb and was being called
# mid-driver (M450). Found on Guix, whose glibc 2.33 predates C.UTF-8 (glibc
# 2.35): accessible.sh planned 8, passed 5, hit `t_skip` at check 6 and
# exited 0 -- silently abandoning checks 7 and 8, then failing the tier on
# "plan said 8 but 6 ran". Both halves are bad: coverage vanished without a
# word, and the red named a count rather than the missing locale. Any glibc
# older than 2.35 does this, which includes CentOS 7 (2.17) and Debian 9
# (2.24) -- two of this project's own Tier V rows.
t_skip_one() {
    T_N=$((T_N + 1))
    echo "ok $T_N - $1 # SKIP"
}

# The per-driver denominator: emitted checks must equal the plan, and none
# may have failed. run.sh re-checks the same sums suite-wide.
t_done() {
    if [ "$T_N" -ne "$T_PLAN" ]; then
        echo "not ok - plan said $T_PLAN checks but $T_N ran" >&2
        exit 1
    fi
    [ "$T_FAILED" -eq 0 ] || exit 1
    exit 0
}

# --- temp dirs + cleanup -------------------------------------------------------
SMOKE_TMPDIRS=""
# THE REGISTRY IS A FILE, because the variable above cannot carry it. Every driver
# calls `tmp=$(smoke_tmp)`; a command substitution runs in a subshell, and what a
# subshell assigns is gone when it returns. So from M209 on, smoke_cleanup looped
# over an empty list and every temp dir of every driver stayed behind. Nobody saw
# it because /tmp is a tmpfs a reboot empties -- until 2026-09-24 on threadwork:
# 20,284 of them since the last boot, all 1,048,576 of the tmpfs's inodes used
# with 102 GB of its space free, and every tool that made a temp file failing
# with "No space left on device" (M739). `$$` is the driver's pid in a subshell
# too, which is what lets smoke_tmp's subshell and the driver's trap agree on the
# file. The variable stays for a caller that does not use a subshell.
# M817 (Dima Mellnik, macOS): CANONICALISE the temp root once. macOS sets
# TMPDIR=/var/folders/.../T/ -- with a trailing "/", and under /var, which is a
# symlink to /private/var. A driver builds a fixture under this root and then
# compares a path jichi REPORTS (jichi canonicalises with realpath, so it says
# /private/var/...) against the raw fixture path (/var/...): they differ only by
# the symlink, and six drivers went red for that reason alone. `cd … && pwd -P`
# resolves the symlink and drops the trailing slash, in POSIX sh, with no realpath(1)
# (which macOS lacks). A no-op where TMPDIR is already canonical (Linux /tmp).
SMOKE_TMPROOT=$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P) || SMOKE_TMPROOT=""
[ -n "$SMOKE_TMPROOT" ] || SMOKE_TMPROOT="${TMPDIR:-/tmp}"
SMOKE_TMPREG="$SMOKE_TMPROOT/jichi_smoke_reg.$$"

# smoke_md_corpus OUT DIR... -- concatenate every *.md under DIR(s) into OUT.
#
# `grep --include=` / `--exclude=` / `--exclude-dir=` are GNU extensions. BSD
# grep does not reject them: it treats the argument as a FILENAME, reports
# "No such file or directory", and carries on searching WITHOUT the filter.
# That is two failure modes in one. Where the grep is wrapped in `!` (the
# "is this documented anywhere?" shape) its error status inverts every answer
# -- docs_flags reported 146 of 153 flags "documented nowhere" on OpenBSD with
# the docs untouched. Where it is not, the filter is silently dropped and the
# lint quietly searches more than it claims to.
#
# Building the corpus once is also what the loop shape wants: 153 flags across
# 611 files is ~93,000 greps, against one pass and 153 cheap ones. (M461)
smoke_md_corpus() {
    _out=$1; shift
    : > "$_out"
    find "$@" -type f -name '*.md' -exec cat {} + >> "$_out" 2>/dev/null
}

# head_bytes N [FILE] -- the first N bytes, of FILE or of stdin.
#
# `head -c` is a GNU/FreeBSD extension. OpenBSD's head has ONLY -n
# ("head: unknown option -- c"), which POSIX is the whole of what it requires.
# 139 uses of `head -c` had accumulated here; 137 were inside t_fail messages,
# so on OpenBSD a failing test would have printed head's usage string INSTEAD
# of the diagnostic that says what went wrong -- the instrument breaking
# exactly when it is needed. Found by the OpenBSD row (M461).
head_bytes() {
    if [ $# -ge 2 ]; then dd if="$2" bs="$1" count=1 2>/dev/null
    else dd bs="$1" count=1 2>/dev/null; fi
}

smoke_tmp() {
    _st_d=$(mktemp -d "$SMOKE_TMPROOT/jichi_smoke.XXXXXX") || {
        echo "not ok - mktemp failed" >&2
        exit 1
    }
    SMOKE_TMPDIRS="$SMOKE_TMPDIRS $_st_d"
    printf '%s\n' "$_st_d" >> "$SMOKE_TMPREG"
    printf '%s\n' "$_st_d"
}

# Can this host make a directory unreadable TO ITS OWNER?
#
# A driver that builds a negative fixture with `chmod 000` -- an unreadable
# session store, an unlistable index root -- has to ASK this rather than assume
# it, because two entirely different hosts answer no:
#
#   * root ignores permission bits, so a 000 directory stays listable; and
#   * on WINDOWS the OWNER keeps access whatever the mode records. Measured on
#     both Cygwin and MSYS2, and still true with MSYS2 mounted `acl`, where
#     chmod 600/644/700 ARE honoured -- so "modes work here" and "modes fence
#     the owner here" are different questions, and only the second one matters
#     for these fixtures.
#
# `sessions.sh` used to gate on `id -u` = 0 while asserting in a comment that
# "every platform can check it". MSYS2 disproved that
# (docs/analysis/2026-08-19-msys2-first-row.md). It is the same shape as M477's
# pid-1 and VmHWM assumptions: a fact about the hosts the author happened to run
# on, written down as a fact about POSIX. "Am I root" was one instance of the
# general question, so the general question is what this asks.
#
# Echoes "yes" or "no", and never fails, so it is safe inside a gate.
smoke_can_fence_owner() {
    _cfo_d=$(mktemp -d "$SMOKE_TMPROOT/jichi_fence.XXXXXX" 2>/dev/null) || {
        printf 'no\n'
        return 0
    }
    : > "$_cfo_d/probe" 2>/dev/null
    chmod 000 "$_cfo_d" 2>/dev/null
    if ls "$_cfo_d" >/dev/null 2>&1; then
        _cfo_ans=no
    else
        _cfo_ans=yes
    fi
    # Restore before removing: where the fence DOES work, rm needs the bits back.
    chmod 755 "$_cfo_d" 2>/dev/null
    rm -rf "$_cfo_d" 2>/dev/null
    printf '%s\n' "$_cfo_ans"
}

# smoke_rm_tmp DIR -- remove one directory smoke_tmp made, and nothing else: the
# registry is a file on a shared /tmp, so the name is checked rather than trusted.
# chmod first, because a fixture left mode 000 -- an unreadable store, an
# unlistable index root -- makes rm -rf fail on everything beneath it.
smoke_rm_tmp() {
    case ${1##*/} in
        jichi_smoke.??????)
            chmod -R u+rwx "$1" 2>/dev/null
            rm -rf "$1" ;;
    esac
}

smoke_cleanup() {
    # EVERY mock this driver started, not just the last one (M459).
    #
    # MM_PID holds only the most recent, so a driver calling mm_start twice
    # orphaned the first, and five drivers call mm_start and never mm_stop at
    # all. On Linux that is invisible: GNU timeout returns when its direct
    # child exits and the orphan dies on its own --deadline 120. On FreeBSD,
    # timeout waits for the whole group, so a 2.19-second driver returned 124
    # -- a "timeout" 118 seconds before any deadline, reported as a driver
    # failure though all five of its checks had passed.
    #
    # Fixed in the trap rather than in the five drivers: a cleanup that depends
    # on every author remembering is the kind of discipline that has already
    # failed five times here.
    for _sc_p in ${MM_PIDS:-} ${MM_PID:-}; do
        kill "$_sc_p" 2>/dev/null
        wait "$_sc_p" 2>/dev/null
    done
    MM_PIDS=""
    if [ -f "$SMOKE_TMPREG" ]; then
        while IFS= read -r _sc_d; do
            smoke_rm_tmp "$_sc_d"
        done < "$SMOKE_TMPREG"
        rm -f "$SMOKE_TMPREG"
    fi
    for _sc_d in $SMOKE_TMPDIRS; do
        smoke_rm_tmp "$_sc_d"
    done
    SMOKE_TMPDIRS=""
}
trap smoke_cleanup EXIT INT TERM

# smoke_b64 -- stdin to unwrapped base64 on stdout, on every row.
# `base64` is not POSIX and OpenBSD 7.9 has no such command: there
# chatbot_example (16 checks) and http_resp_cap (3) failed for the tool alone
# (the threadwork review's row of 2026-11-26). `uuencode -m` is the older
# spelling of the same encoding; measured in that guest, its body with the
# first and last line removed equals `base64`'s output on Linux, byte for byte.
# A row with neither says so (exit 2): a silent empty string would make the
# caller's request malformed and read as a product failure.
smoke_b64() {
    if command -v base64 > /dev/null 2>&1; then
        base64 | tr -d '\n'
    elif command -v uuencode > /dev/null 2>&1; then
        uuencode -m x | sed '1d;$d' | tr -d '\n'
    else
        echo "smoke_b64: neither base64 nor uuencode on this system" >&2
        return 2
    fi
}

# Give this driver a private HOME (inside the runner's suite-wide one).
smoke_home() {
    HOME=$(smoke_tmp)
    export HOME
    # M376: neutralize the AMBIENT project config too. HOME isolation covers
    # ~/.jichi, but ./local/config.json outranks it (jc_config.c) and holds
    # real endpoints on a dev box -- M375's born-red run made live model
    # calls through exactly that channel from this tier. $JC_CONFIG outranks
    # the local file, and a driver's explicit --config outranks $JC_CONFIG,
    # so pinning it here changes nothing for config-passing drivers.
    printf '%s' '{}' > "$HOME/smoke-null-config.json"
    JC_CONFIG="$HOME/smoke-null-config.json"
    export JC_CONFIG
}

# --- mockmodel lifecycle -------------------------------------------------------
# mm_start SCRIPT CAPDIR [MAX_REQUESTS] -> exports MM_PORT, MM_PID.
# MM_KEEPALIVE=1 (M882) starts the mock with --keep-alive: its replies keep the
# connection open, as a real provider's do, and CAPDIR/conns records how many
# requests each connection carried.
# The port arrives via an atomically renamed port file; poll it coarsely
# (plain `sleep 1` -- fractional sleep is not POSIX).
mm_start() {
    _mm_script="$1"; _mm_cap="$2"; _mm_max="${3:-}"
    mkdir -p "$_mm_cap"
    _mm_pf="$_mm_cap/.port"
    rm -f "$_mm_pf"
    if [ -n "$_mm_max" ]; then
        "$SMOKE_TOOLS/mockmodel" --script "$_mm_script" \
            --capture "$_mm_cap" --port-file "$_mm_pf" \
            --deadline "${MM_DEADLINE:-120}" ${MM_KEEPALIVE:+--keep-alive} \
            --max-requests "$_mm_max" >/dev/null &
    else
        "$SMOKE_TOOLS/mockmodel" --script "$_mm_script" \
            --capture "$_mm_cap" --port-file "$_mm_pf" \
            --deadline "${MM_DEADLINE:-120}" ${MM_KEEPALIVE:+--keep-alive} >/dev/null &
    fi
    MM_PID=$!
    MM_PIDS="${MM_PIDS:-} $MM_PID"
    _mm_i=0
    while [ ! -s "$_mm_pf" ]; do
        kill -0 "$MM_PID" 2>/dev/null || {
            echo "not ok - mockmodel exited before announcing a port" >&2
            exit 1
        }
        _mm_i=$((_mm_i + 1))
        if [ "$_mm_i" -gt 10 ]; then
            echo "not ok - mockmodel did not announce a port" >&2
            exit 1
        fi
        sleep 1
    done
    MM_PORT=$(cat "$_mm_pf")
}

mm_stop() {
    if [ -n "${MM_PID:-}" ]; then
        kill "$MM_PID" 2>/dev/null
        wait "$MM_PID" 2>/dev/null
    fi
    MM_PID=""
}

# mm_start_unbounded SCRIPT CAPDIR -- like mm_start but with no
# --max-requests, for the spawn_parallel drivers that make an
# indeterminate number of calls (parent + N children + follow-ups). The
# sequential accept loop is faithful even here: a stalled child's
# connection is unblocked in bounded time by the watchdog/abort closing
# it, and the merge drivers' calls are quick (verified 9/9; M216 found
# D4's "needs concurrent accepts" assumption to be false). Runs until
# mm_stop / --deadline.
mm_start_unbounded() {
    MM_DEADLINE="${MM_DEADLINE:-120}" mm_start "$1" "$2"
}

# --- config ---------------------------------------------------------------------
# write_config PATH PORT [TOP_EXTRA] [MODEL_EXTRA]
# The throwaway config every mock driver uses (the shape the Python drivers
# built): one openai-wire model at the mock's port, resource features off,
# no retries. TOP_EXTRA / MODEL_EXTRA are raw JSON fragments (no leading
# comma), e.g.:  write_config c.json 8080 '' '"toolCalling":"none"'
write_config() {
    _wc_path="$1"; _wc_port="$2"; _wc_top="${3:-}"; _wc_model="${4:-}"
    cat > "$_wc_path" <<EOF
{"models":[{"name":"m","provider":"openai","model":"mock",
"apiBase":"http://127.0.0.1:$_wc_port/v1","apiKey":"x",
"roles":["chat"]${_wc_model:+,$_wc_model}}],
"snapshots":false,"repoMap":false,"references":false,
"toolProfile":"full","lowResource":false,
"maxRetries":0${_wc_top:+,$_wc_top}}
EOF
}

# --- fixtures --------------------------------------------------------------------
# smoke_srcfiles DIR EXT... -- list files under DIR with those extensions.
#
# WHY (2026-09-19, OpenBSD). `grep -r --include='*.c'` is a GNU extension, and a
# BSD grep does not reject it -- it reads the argument as a FILENAME, warns, and
# keeps searching WITHOUT the filter. So the scan silently widens to the whole
# tree, including built objects: `ctx_estimate_lint` reported
# `src/chat/jc_compact.o` as a SOURCE using a symbol, and the failure looked like
# a design violation rather than a portability one. posix_utils_lint check 8
# bans the flag; this is what to use instead.
#
# Pipe it into `xargs <grep> <pattern> /dev/null`. The /dev/null is not
# decoration: it guarantees at least one operand, so an empty list cannot make
# grep read stdin and hang, and it forces the `file:` prefix that a caller
# counting with -c relies on.
smoke_srcfiles() {
    _sf_dir=$1
    shift
    for _sf_ext in "$@"; do
        find "$_sf_dir" -type f -name "*.$_sf_ext" 2>/dev/null
    done | sort
}

# smoke_make -- the name of GNU make on THIS system, for a driver that shells
# out to a make target.
#
# WHY (2026-09-18, FreeBSD). cppcheck_lint check 3 ran `make cpp-check` and
# reported rc=2 on FreeBSD, where it had nothing to do with cpp-check: FreeBSD's
# `make` is **bmake**, which cannot parse this GNU Makefile. Run by hand with
# `gmake` the same target printed "cpp-check: OK". PLATFORMS.md has said "needs
# gmake" since the row was opened; the drivers had no way to say it.
#
# Resolution order, and each step is there for a case that happened:
#   $MAKE     -- GNU make exports this, so a driver run from `gmake smoke`
#                inherits the right name without probing.
#   gmake     -- for a driver run STANDALONE on a BSD, where $MAKE is unset and
#                bare `make` is the wrong program. This is the case the rig hits
#                when it re-runs a failing driver on its own to classify it.
#   make      -- Linux, where they are the same thing.
#
# This is ONE site of a family: a tier-wide sweep counted bare `make` in the
# drivers (install 15, clean 11, test 9, ci 7, info 6, smoke 4). The others are
# recorded in DEFERRED.md and NOT converted here -- a blind sweep across sites
# whose behaviour on four kernels has not been measured is how a portability fix
# becomes a portability bug.
smoke_make() {
    if [ -n "${MAKE:-}" ]; then printf '%s' "$MAKE"; return; fi
    if command -v gmake >/dev/null 2>&1; then printf 'gmake'; return; fi
    printf 'make'
}

# smoke_make_pdf PATH TEXT -- a minimal one-page PDF carrying TEXT. All
# content is ASCII and LC_ALL=C, so ${#var} counts bytes and the xref
# offsets are exact by construction (M212; shared by pdf.sh/docs_pdf.sh).
# smoke_pdftotext_works -- can pdftotext actually READ A FILE HERE?
#
# WHY THIS IS NOT `command -v pdftotext` (M698, measured on Cygwin). The
# existence probe answers "is there something on PATH with that name", and on a
# Windows host the answer can be yes while the answer to "can it open my file"
# is no. Measured: Cygwin's PATH inherits the Windows one, so `pdftotext`
# resolved to
#
#     /cygdrive/c/Program Files/Git/mingw64/bin/pdftotext
#
# -- a NATIVE Win32 binary shipped with Git for Windows, which cannot resolve a
# Cygwin path and answers every fixture with
#
#     I/O Error: Couldn't open file '/tmp/tmp.XXXX/doc.pdf'
#
# So `pdf` and `docs_pdf` did not skip; they RAN and failed, reporting "the
# fixture PDF does not extract -- driver bug, not jichi" on a platform whose
# fixture was fine. MSYS2, which has no pdftotext at all, skipped cleanly -- so
# the tier was harsher on the host that had MORE installed.
#
# Present-but-unusable and absent must not share an answer, which is the same
# rule the layer guard in scripts/_rig_win.sh states for absence and success.
# The probe therefore does the job once, on a real file at a real path, and
# believes the result rather than the name.
#
# Git for Windows is worth naming twice: it also maps msys-2.0.dll, which made a
# DLL-based guard refuse every run (ANECDOTES #93). It is a third cygwin-family
# installation on any developer Windows box, and it leaks into both layers.
smoke_pdftotext_works() {
    command -v pdftotext >/dev/null 2>&1 || return 1
    _spw_d=$(mktemp -d) || return 1
    smoke_make_pdf "$_spw_d/probe.pdf" SMOKEPDFPROBE 2>/dev/null
    if pdftotext "$_spw_d/probe.pdf" - 2>/dev/null | grep -q SMOKEPDFPROBE; then
        rm -rf "$_spw_d"; return 0
    fi
    rm -rf "$_spw_d"; return 1
}

smoke_make_pdf() {
    _mp_stream="BT /F1 24 Tf 72 700 Td ($2) Tj ET"
    _mp_o1='<</Type/Catalog/Pages 2 0 R>>'
    _mp_o2='<</Type/Pages/Kids[3 0 R]/Count 1>>'
    _mp_o3='<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>'
    _mp_o4="<</Length ${#_mp_stream}>>stream
$_mp_stream
endstream"
    _mp_o5='<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>'
    _mp_body="%PDF-1.4
"
    _mp_off1=${#_mp_body}; _mp_body="${_mp_body}1 0 obj${_mp_o1}endobj
"
    _mp_off2=${#_mp_body}; _mp_body="${_mp_body}2 0 obj${_mp_o2}endobj
"
    _mp_off3=${#_mp_body}; _mp_body="${_mp_body}3 0 obj${_mp_o3}endobj
"
    _mp_off4=${#_mp_body}; _mp_body="${_mp_body}4 0 obj${_mp_o4}endobj
"
    _mp_off5=${#_mp_body}; _mp_body="${_mp_body}5 0 obj${_mp_o5}endobj
"
    _mp_xref=${#_mp_body}
    {
        printf '%s' "$_mp_body"
        printf 'xref\n0 6\n0000000000 65535 f \n'
        for _mp_off in $_mp_off1 $_mp_off2 $_mp_off3 $_mp_off4 $_mp_off5; do
            printf '%010d 00000 n \n' "$_mp_off"
        done
        printf 'trailer<</Size 6/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF' \
            "$_mp_xref"
    } > "$1"
}

# --- mock MCP stdio server -------------------------------------------------------
# smoke_write_mock_mcp PATH -- emit a Python-free mock MCP server (the sh
# twin of the Python trio's shared mcp.py MOCK). jichi spawns it as an MCP
# stdio server; it speaks newline-framed JSON-RPC 2.0, parsing each request
# with jsonq and replying with canned results: initialize, tools/list
# (empty), resources/list+read (mem://notes -> NOTES_BODY), prompts/list+get
# (greet, echoing the `who` argument). Notifications (no id) get no reply.
# The jsonq path is baked in so the child needs no special environment.
smoke_write_mock_mcp() {
    cat > "$1" <<EOF
#!/bin/sh
JQ="$SMOKE_TOOLS/jsonq"
EOF
    cat >> "$1" <<'EOF'
while IFS= read -r line; do
    [ -n "$line" ] || continue
    id=$(printf '%s' "$line" | "$JQ" .id 2>/dev/null)
    method=$(printf '%s' "$line" | "$JQ" .method 2>/dev/null)
    # notifications carry no id -> no reply
    [ -n "$id" ] && [ "$id" != "null" ] || continue
    case "$method" in
    initialize)
        printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18","capabilities":{},"serverInfo":{"name":"mock"}}}\n' "$id" ;;
    tools/list)
        printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[]}}\n' "$id" ;;
    resources/list)
        printf '{"jsonrpc":"2.0","id":%s,"result":{"resources":[{"uri":"mem://notes","name":"Notes","description":"team notes","mimeType":"text/plain"}]}}\n' "$id" ;;
    resources/read)
        uri=$(printf '%s' "$line" | "$JQ" .params.uri 2>/dev/null)
        printf '{"jsonrpc":"2.0","id":%s,"result":{"contents":[{"uri":"%s","text":"NOTES_BODY for %s"}]}}\n' "$id" "$uri" "$uri" ;;
    prompts/list)
        printf '{"jsonrpc":"2.0","id":%s,"result":{"prompts":[{"name":"greet","description":"a greeting","arguments":[{"name":"who","required":true}]}]}}\n' "$id" ;;
    prompts/get)
        name=$(printf '%s' "$line" | "$JQ" .params.name 2>/dev/null)
        who=$(printf '%s' "$line" | "$JQ" .params.arguments.who 2>/dev/null)
        txt="GREETING from $name"
        [ -n "$who" ] && [ "$who" != "null" ] && txt="$txt who=$who"
        printf '{"jsonrpc":"2.0","id":%s,"result":{"messages":[{"role":"user","content":{"type":"text","text":"%s"}}]}}\n' "$id" "$txt" ;;
    *)
        printf '{"jsonrpc":"2.0","id":%s,"result":{}}\n' "$id" ;;
    esac
done
EOF
    chmod +x "$1"
}

# --- deadline fallback -----------------------------------------------------------
# with_deadline SECS CMD [ARGS...] -- coreutils timeout(1) when present,
# else a pure-sh watchdog (TERM, then KILL after a grace window). The
# helpers self-watchdog via --deadline; this guards direct jichi runs on
# timeout(1)-less boxes.
with_deadline() {
    _wd_secs="$1"; shift
    # M465: scale by the same knob as every other deadline in this tier.
    # tt_mult.c states the invariant -- "Every deadline in this tier must scale by
    # the same knob, or the knob is a lie" -- and records three layers found one at
    # a time: run.sh's outer per-driver limit (M220), ptydrive's expect/waitexit
    # (M272), and mockmodel's self-watchdog (M273, found the hard way because the
    # layer that died was not the one being raised). THIS was the fourth and the
    # largest: 210 call sites across 124 drivers, each a fixed wall-clock bound,
    # guarding exactly the slowest calls in the tier (see the note above -- it
    # guards direct jichi runs, i.e. a setup wizard or a `doctor` that makes
    # network probes). On a slow target those fail a HEALTHY run and then blame
    # whatever the driver was asserting.
    #
    # Clamped the way tt_mult_parse clamps: a non-numeric or < 1 value means 1, so
    # a deadline is never SHORTENED by a malformed knob.
    _wd_mult="${JC_SMOKE_TIMEOUT_MULT:-${JC_E2E_TIMEOUT_MULT:-1}}"
    case "$_wd_mult" in
        ''|*[!0-9]*) _wd_mult=1 ;;
    esac
    [ "$_wd_mult" -lt 1 ] 2>/dev/null && _wd_mult=1
    case "$_wd_secs" in
        ''|*[!0-9]*) ;;                                  # leave non-integers alone
        *) _wd_secs=$((_wd_secs * _wd_mult)) ;;
    esac
    if command -v timeout >/dev/null 2>&1; then
        # M623: -k when supported -- a TERM-deferring child (any shell waiting
        # on a hung foreground command) absorbs the plain deadline; KILL after
        # a grace window cannot be absorbed. Probed once per process.
        if [ -z "$_WD_KILL_PROBED" ]; then
            _WD_KILL_PROBED=1
            if timeout -k 1 1 true >/dev/null 2>&1; then _WD_KILL="-k 5"; else _WD_KILL=""; fi
        fi
        # 2026-12-07 (FreeBSD 15.1): -f when supported, so the deadline returns
        # when the foreground child exits rather than after the run's process
        # group drains. FreeBSD's timeout(1) without -f waits for the group,
        # which holds a run until the very job the product ADOPTED (a
        # backgrounded sleep) finishes on its own: harness_cmd_shellexit's
        # elapsed read 31s against a < 10 bound, and bg_end_record's pgrep
        # found the adopted sleep gone because the run had outlasted it. With
        # -f the same cells return in ~1s and the job survives. Probed once
        # per process, in the shape of the -k probe above.
        if [ -z "$_WD_FORCE_PROBED" ]; then
            _WD_FORCE_PROBED=1
            if timeout -f 1 true >/dev/null 2>&1; then _WD_FORCE="-f"; else _WD_FORCE=""; fi
        fi
        # shellcheck disable=SC2086 -- _WD_FORCE and _WD_KILL are deliberately word-split
        timeout $_WD_FORCE $_WD_KILL "$_wd_secs" "$@"
        return $?
    fi
    # `<&0` (M817; Dima Mellnik, macOS, which has no timeout(1)): without job
    # control an asynchronous command's stdin is /dev/null unless redirected
    # explicitly (POSIX 2.9.3), so `flood | with_deadline 60 jichi --acp` handed
    # jichi an empty stdin and acp_line_cap measured nothing. Measured: `echo x |
    # with_deadline 5 /bin/cat` printed nothing without this, x with it.
    "$@" <&0 &
    _wd_cpid=$!
    # The watchdog's own output goes to /dev/null (same machine): `kill "$_wd_wpid"`
    # below ends the subshell but not the `sleep` inside it, and that orphaned sleep
    # inherited the caller's stdout -- so `out=$(with_deadline 30 ...)` waited on the
    # pipe and took the whole 30 s even when the command finished in 0.06 s. Measured:
    # 6 s for `$(with_deadline 6 /bin/echo x)`, 0 s with this redirect; a hung command
    # is still killed at its deadline.
    (
        sleep "$_wd_secs"
        kill -TERM "$_wd_cpid" 2>/dev/null
        sleep 2
        kill -KILL "$_wd_cpid" 2>/dev/null
    ) >/dev/null 2>&1 &
    _wd_wpid=$!
    wait "$_wd_cpid"
    _wd_rc=$?
    kill "$_wd_wpid" 2>/dev/null
    wait "$_wd_wpid" 2>/dev/null
    return $_wd_rc
}
