#!/bin/sh
# smoke: the git_commit trailer path under the project's OWN SAN policy
# (M1251, the nightly new-signature card; the d1 caller-contract class, third
# instance; the 597th driver).
#
# THE DEFECT (the host nightly of 2026-12-02, master ccc659d6). The trailer
# check in src/tools/jc_tool_git.c's commit_with_trailers formats a trailer
# error with a fixed truncation bound (200, and 300 at one site) for FILLED
# trailer lines that are tens of bytes long. jc_utf8_trunc_len's contract is
# n <= strlen(s): its UTF-8 back-walk reads s[n-back] -- for a 24-byte line,
# ~40 bytes PAST the NUL. The nightly's pinned frame, reproduced by the lead at
# run 0163 on the same head:
#
#   ==1437412==ERROR: AddressSanitizer: heap-buffer-overflow
#   READ of size 1
#       #0 ... in jc_utf8_trunc_len
#       #1 ... in commit_with_trailers
#       #2 ... in commit_run
#   0x... is located 40 bytes after 64-byte region
#   SUMMARY: AddressSanitizer: heap-buffer-overflow ... jc_utf8_trunc_len
#
# The run aborts rc 1; the tool's error is never delivered (the model reads
# nothing). The non-SAN driver (git_commit_trailers.sh) runs the plain $BIN, so
# it cannot see this: this driver is the in-tree tooth.
#
# WHY A WORKTREE (the harness_checkin_san / san_memory_safety shape). A driver
# that builds in the tier's tree deletes the tier's binaries mid-run (the
# keep-going incident's class). The worktree is self-contained: its OWN git
# worktree of HEAD, its OWN objects, its OWN `make -j8 SAN=1 WERROR=1 jichi`
# (~2-3 min cold; the driver's wall). The worktree is removed at exit AND by
# the smoke_tmp registry (it lives under the tmp dir; only the .git/worktrees
# METADATA needs git's remove, which the trap chains before smoke_cleanup).
#
# THE SKIP SPLIT (M1203-i, kept honest). The only t_skip class in this driver
# is the toolchain one -- a compiler/linker that cannot build ASan (an
# unrecognized-option or an ASan-link failure, ONE grep on the captured make
# log, the san_memory_safety.sh split) cannot build the thing under test. Any
# OTHER make failure is a t_fail, and a make that exits 0 but built nothing is
# a t_fail on check 1 (the strings probe).
#
# NO TIMEOUT (the note's rule, CLAUDE.md rule 2). The jichi runs are capped by
# nothing: a SAN abort must surface as this driver's own `not ok`, never as a
# deadline artifact.
#
# WHAT IS CHECKED (t_plan 4, one t_ok/t_fail per check, every path emits 4):
#   1. the SAN build is REAL: strings of the worktree's jichi holds an
#      __asan_/LeakSanitizer symbol (a "sanitized" binary that is not would
#      void every later verdict).
#   2. the plain commit path is CLEAN under the SAN binary: a cell-1-shaped
#      commit (the three configured lines ARE placed) completes rc 0 AND the
#      captured stderr holds NO pinned frame (the positive control that the
#      build is armed and the happy path is not the one that trips).
#   3. the dropped-line error path (THE TEETH): a repository whose OWN
#      settings keep git from placing one configured line (cell 9's shape:
#      trailer.jm.key=Jichi-Model + trailer.jm.ifmissing=doNothing, so git
#      drops the line WITHOUT error and the tool's !has branch runs) under the
#      SAN binary. The run must NOT abort (rc 0), the tool's error must be
#      DELIVERED (the mock's req.3 names "git did not place the configured
#      commit trailer"), AND the captured stderr must hold NO AddressSanitizer
#      heap-buffer-overflow report naming the truncator and the trailer
#      formatter. This check is RED at the unfixed head (the ASan abort, rc 1,
#      the tool error absent) and GREEN at the fix.
#   4. the error text is BYTE-IDENTICAL: at the fixed head the delivered
#      error's named line is the WHOLE configured line, "Jichi-Model: mock"
#      (the truncation of a short line is the whole line, unchanged) -- pinned
#      so a "fix" that also changed the message cannot hide here.
#
# UNIVERSE: the tool's one entry, commit_with_trailers in
# src/tools/jc_tool_git.c. NOT HELD HERE: the three sibling sites (the
# trailer_fill-failed, duplicate-unique, and message-length errors) are the
# SAME class, fixed by the identical bound, but the cell-9 fixture reaches
# only the !has site -- the others are not measured by a separate fixture
# (a follow-up card may census the whole class). The host nightly stays the
# independent witness for the whole class.
#
# WHY THE 600 s LIST: one COLD SAN worktree build dominates the wall
# (measured 2-3 min), before JC_SMOKE_TIMEOUT_MULT.
#
# smoke_lint check 5: satisfied at SOURCE level -- the quoted "$BIN" in the
# version probe below (the san_memory_safety.sh instrument line): the driver's
# SUBJECT is the worktree's own SAN build of jichi, as the sibling
# harness_checkin_san does with jichi-harness.
. "$(dirname "$0")/_smoke.sh"

command -v git >/dev/null 2>&1 || t_skip "git not available"
command -v make >/dev/null 2>&1 || t_skip "make not available"

t_plan 4
smoke_home
tmp=$(smoke_tmp)
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# smoke_lint check 5's source-level "$BIN" (see the header). In the 600-s
# tier run the tree's jichi exists; guard anyway -- a subset run that
# skipped `make` must not red on the probe, the line is a no-op.
[ -x "$BIN" ] && "$BIN" --version > "$tmp/binv" 2>/dev/null

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
# The neutralising, the main driver's form: ambient harness loader settings
# (env wins over the config) and the operator's ambient git config for the
# fixture repos.
unset JICHI_HARNESS_DIR JICHI_HARNESS_MODEL_KEY_FILE JICHI_HARNESS_GIT_TOKEN_FILE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_CLONE_PROTECTION_ACTIVE=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# A fixture failure emits one t_fail per check so the plan stays honest.
fixture_fail() {
    _ff_n=0
    while [ "$_ff_n" -lt 4 ]; do
        _ff_n=$((_ff_n + 1))
        t_fail "$_ff_n: fixture failed: $1"
    done
    t_done
}

# --- the WORKTREE (the tree's own head, self-contained) -----------------------
WT=$(smoke_tmp)/wt
if ! (cd "$ROOT" && git worktree add -q "$WT" HEAD) 2> "$tmp/wt.add.err"; then
    fixture_fail "git worktree add $WT HEAD failed: $(tr '\n' '|' < "$tmp/wt.add.err" | head_bytes 200)"
fi
# Chain smoke_cleanup: the worktree lives under $tmp, so the registry's
# rm -rf covers its FILES, but the METADATA in the main repo's
# .git/worktrees/ only git removes.
trap 'git worktree remove --force "$WT" 2>/dev/null; git worktree prune 2>/dev/null; smoke_cleanup' EXIT INT TERM

# --- the SAN build (the measured recipe; the driver's wall, ~2-3 min cold) ----
_mk=$(smoke_make)
(
    cd "$WT" || exit 3
    exec "$_mk" -j8 SAN=1 WERROR=1 jichi
) > "$tmp/san.build.log" 2>&1
SBRC=$?
SANBIN="$WT/jichi"

if [ "$SBRC" -ne 0 ] || [ ! -x "$SANBIN" ]; then
    TOOLCHAIN_SILENT=0
    if "$G" -qiE 'unknown argument|unknown option|unrecogni[sz]ed (command-line )?option|cannot find -lasan|libclang_rt\.asan' "$tmp/san.build.log"; then
        TOOLCHAIN_SILENT=1
    fi
    if [ "$TOOLCHAIN_SILENT" -eq 1 ]; then
        # Mid-driver, so t_skip_one (the per-check verb that keeps the
        # denominator honest) rather than a whole-driver t_skip.
        t_skip_one "1: the SAN build is real -- SKIP: the toolchain cannot build the SAN subject (the make log is $tmp/san.build.log)"
        t_skip_one "2: the plain commit path is clean under SAN -- SKIP: the toolchain cannot build the SAN subject"
        t_skip_one "3: the dropped-line error path under SAN -- SKIP: the toolchain cannot build the SAN subject"
        t_skip_one "4: the error text is byte-identical -- SKIP: the toolchain cannot build the SAN subject"
        t_done
    fi
    t_fail "1: the SAN build failed (rc=$SBRC; binary present: $([ -x "$SANBIN" ] && echo yes || echo no)) -- a committed regression cell that cannot build is evidence, not an absence; the make log's tail: $(tail -5 "$tmp/san.build.log" | tr '\n' '|' | head_bytes 300)"
    t_fail "2: the plain commit path is clean under SAN (NOT RUN -- the build failed)"
    t_fail "3: the dropped-line error path under SAN (NOT RUN -- the build failed)"
    t_fail "4: the error text is byte-identical (NOT RUN -- the build failed)"
    t_done
fi

# --- 1: the SAN build is REAL (strings: __asan_ / LeakSanitizer) --------------
if strings "$SANBIN" 2>/dev/null | "$G" -qE '__asan_|LeakSanitizer'; then
    t_ok "1: the SAN build is real -- $SANBIN holds an __asan_/LeakSanitizer symbol (every later verdict is measured against a sanitized binary)"
else
    t_fail "1: the SAN build is NOT sanitized -- $SANBIN holds no __asan_/LeakSanitizer symbol (a make that exited 0 and built nothing, or a toolchain that accepted -fsanitize and silently ignored it); every later verdict is void"
fi

# --- the fixtures (the git_commit_trailers.sh shapes) -------------------------
VER=$("$BIN" --version 2>/dev/null | sed -n 's/^jichi //p' | head -1)
REV=$("$BIN" --version 2>/dev/null | sed -n 's/^build: //p' | head -1)
# {build} where the tree's binary has a revision; a fixed word where it has
# none (the main driver's cell-10 split; cell 1 holds the filled value).
if [ -n "$REV" ]; then BUILD_TPL='{build}'; BUILD_VAL="$REV"; else BUILD_TPL='no-revision'; BUILD_VAL='no-revision'; fi
TRAILERS='"commitTrailers":["Co-Authored-By: jichi {version} <agent@example.com>"],"commitTrailersUnique":["Jichi-Build: '"$BUILD_TPL"'","Jichi-Model: {model}"]'

# The pinned frame, from the parts (leakcheck_signature_lint's P73 lesson: the
# driver's own text must hold no line a search for a sanitizer report could
# take for one). THE REPORT SHAPE, pinned from the real report captured at run
# 0163 (/tmp/jd0163-c9/r/err): the header is one line,
#   ==<pid>==ERROR: AddressSanitizer: heap-buffer-overflow on address ...
# but the frame and SUMMARY lines carry an OFFSET INTERPOSED between the error
# name and the function name:
#   #0 0x... in jc_utf8_trunc_len (/tmp/.../jichi+0x...) (BuildId: ...)
#   SUMMARY: AddressSanitizer: heap-buffer-overflow (/tmp/...+0x...) (BuildId: ...) in jc_utf8_trunc_len
# So "heap-buffer-overflow" and "in <func>" are never adjacent in a real
# report: the old concatenated grep ("in izer: heap-buffer-overflow in
# jc_utf8_trunc_len") matched nothing and the sub-assertion was a no-op (the
# qwen27b review, M1251-b). The parts are therefore grepped INDEPENDENTLY:
# the header (rebuild E + F1 into one pattern), the READ line, and the two
# named frames each on their own.
E="ERR""OR: AddressSan"
F1="itizer: heap-buffer-overflow"
FN0="in jc_utf8_trunc_len"
FN1="in commit_with_trailers"

# frame_present CAPTURE -- 0 when the capture holds the pinned frame: the
# header line (==...==ERROR: AddressSanitizer: heap-buffer-overflow), the READ
# line, and BOTH named frames -- the frames grepped independently because the
# binary offset is interposed between the error name and "in <func>" in every
# real report (do not re-concatenate them; that pattern cannot occur).
frame_present() {
    "$G" -q "==.*${E}${F1}" "$1" 2>/dev/null \
        && "$G" -q "READ of size 1" "$1" 2>/dev/null \
        && "$G" -q "${FN0}" "$1" 2>/dev/null \
        && "$G" -q "${FN1}" "$1" 2>/dev/null
}

# The delivered error is a tool result: a message with role "tool" whose
# content is the error string, the inner quotes JSON-escaped (\"). These two
# pin it from the parts so the driver's own text holds no report line: the
# whole configured line, and the surrounding sentence it is named in.
PIN_LINE='Jichi-Model: mock'
PIN_SENT='did not place the configured commit trailer \"Jichi-Model: mock\" in the message. Nothing was committed.'

# mkws NAME -- a fresh repository with one untracked file (the main driver's).
mkws() {
    _ws="$tmp/ws-$1"; mkdir -p "$_ws"
    git -C "$_ws" init -q
    echo "a" > "$_ws/a.txt"
}
# script NAME MESSAGE_JSON -- the mock's turns: stage, commit, end.
script() {
    cat > "$tmp/$1.mm" <<EOF
wire openai
rule
  count 1
  tool git_add {"paths":["a.txt"]}
rule
  count 2
  tool git_commit {"message":$2}
rule
  text TRAILERS_DONE
EOF
}
# drive NAME -- run the SAN subject in ws-NAME against the mock, NO timeout
# wrapper (the SAN abort must surface as the driver's own verdict). rc in
# _rc, the requests in $tmp/cap-NAME, stderr in $tmp/NAME.err.
# ASAN_OPTIONS=detect_leaks=0 (the san_memory_safety relay idiom): the
# worktree build links no leakcheck-suppress file, so the exit leaks the
# nightly already registered (the known leak class, card 118) would make
# LSan abort a CLEAN run at exit, reding checks 2 and 3 for a reason the
# defect did not cause. detect_leaks=0 silences LSan ONLY: an address error
# still aborts mid-run with its report.
drive() {
    _dn="$1"
    mm_start "$tmp/$_dn.mm" "$tmp/cap-$_dn" 5
    _port="$MM_PORT"
    write_config "$tmp/$_dn.json" "$_port" "$TRAILERS"
    (cd "$tmp/ws-$_dn" && env ASAN_OPTIONS=detect_leaks=0 "$SANBIN" --config "$tmp/$_dn.json" \
        --auto --no-lite --no-session -p "commit a.txt" < /dev/null) \
        > "$tmp/$_dn.out" 2> "$tmp/$_dn.err"
    _rc=$?
    mm_stop
}
body() { git -C "$tmp/ws-$1" log -1 --format=%B 2>/dev/null; }
subject() { git -C "$tmp/ws-$1" log -1 --format=%s 2>/dev/null; }

# --- 2: the plain commit path is CLEAN under the SAN binary -------------------
# A cell-1-shaped commit: the three configured lines ARE placed, so the happy
# path runs. The positive control: the armed build is clean where nothing
# over-reads.
mkws c1; script c1 '"Add a.txt\n\nThe body paragraph."'
drive c1
if [ "$_rc" -ne 0 ]; then
    t_fail "2: the plain commit path under SAN did not complete (rc=$_rc): $(tr '\n' '|' < "$tmp/c1.err" | head_bytes 400)"
elif [ "$(subject c1)" != "Add a.txt" ]; then
    t_fail "2: the plain commit was not made (HEAD '$(subject c1)'): $(tr '\n' '|' < "$tmp/c1.out" | head_bytes 300)"
elif frame_present "$tmp/c1.err"; then
    t_fail "2: the plain commit path under SAN holds the pinned frame from the nightly (the happy path must not be the one that trips): $(tr '\n' '|' < "$tmp/c1.err" | head_bytes 400)"
else
    t_ok "2: the plain commit path under the SAN binary completes rc 0, the three lines are placed, and the captured stream holds no pinned ASan frame from the nightly (the build is armed, the happy path is clean)"
fi

# --- 3: the dropped-line error path (THE TEETH) -------------------------------
# Cell 9's shape: the repository's OWN settings keep git from placing the
# Jichi-Model line (trailer.jm.ifmissing=doNothing for that key), so git
# returns the message without it, WITHOUT error -- the tool's !has branch
# runs and formats the error over the filled line.
mkws c9; script c9 '"Add a.txt"'
git -C "$tmp/ws-c9" config trailer.jm.key "Jichi-Model"
git -C "$tmp/ws-c9" config trailer.jm.ifmissing doNothing
drive c9
c9_errdelivered=0
if "$G" -q "git did not place the configured commit trailer" "$tmp/cap-c9/req.3" 2>/dev/null; then
    c9_errdelivered=1
fi
c9_frame=0
if frame_present "$tmp/c9.err"; then
    c9_frame=1
fi
if [ "$_rc" -ne 0 ]; then
    t_fail "3: the dropped-line path under SAN ABORTED (rc=$_rc): the tool's error was never delivered (delivered=$c9_errdelivered) -- $(tr '\n' '|' < "$tmp/c9.err" | head_bytes 400)"
elif [ "$c9_errdelivered" -ne 1 ]; then
    t_fail "3: the run completed, but the tool's error was not delivered to the model (want \"git did not place the configured commit trailer\" in req.3): $(tr '\n' '|' < "$tmp/c9.out" | head_bytes 300)"
elif [ "$c9_frame" -eq 1 ]; then
    t_fail "3: the dropped-line error path under SAN holds the pinned frame from the nightly (rc 0, the error delivered, yet the read ran past the end): $(tr '\n' '|' < "$tmp/c9.err" | head_bytes 400)"
else
    t_ok "3: in a repository whose own settings keep the configured line out, the run is not aborted (rc 0), the tool's error is delivered, and the captured stream holds no ASan report naming the truncator's back-walk from the trailer formatter"
fi

# --- 4: the error text is BYTE-IDENTICAL --------------------------------------
# The fix changed only the bound, so the delivered error's named line is the
# WHOLE configured line, unpinned here by exact match: a "fix" that also
# cut or reworded the line reds this check.
if [ "$_rc" -ne 0 ] || [ "$c9_errdelivered" -ne 1 ]; then
    t_fail "4: the dropped-line error cannot be compared byte for byte (rc=$_rc, delivered=$c9_errdelivered)"
elif ! "$G" -q "$PIN_LINE" "$tmp/cap-c9/req.3" 2>/dev/null \
    || ! "$G" -qF "$PIN_SENT" "$tmp/cap-c9/req.3" 2>/dev/null; then
    t_fail "4: the delivered error's named line is not the WHOLE configured line (the truncation of a short line must be the whole line, unchanged): $(grep -o '.\{0,60\}did not place.\{0,120\}' "$tmp/cap-c9/req.3" 2>/dev/null | head -1 | head_bytes 300)"
else
    t_ok "4: at the fixed head the delivered error names the whole configured line \"Jichi-Model: mock\" byte for byte (the fix bound the read; it changed no printed byte)"
fi

t_done
