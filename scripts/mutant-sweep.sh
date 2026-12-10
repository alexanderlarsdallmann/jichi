#!/bin/sh
# mutant-sweep.sh -- prove a smoke driver can notice a binary that does nothing.
#
# WHAT IT DOES. Replaces $BIN with a shell script that prints nothing and exits 0 --
# the purest "hollow green" a binary can offer -- and runs each driver against it.
# Every driver that exercises the binary MUST go red. One that stays green is
# measuring something other than jichi: its own fixtures, the shell, or nothing.
#
# WHY IT EXISTS. Vacuous checks are this project's most persistent defect class:
# a check that passes while covering less than its header claims. Six instances in
# one session (docs/analysis/2026-08-22-learning-from-errors.md), and the only
# instruments that ever caught them were a floored extraction and the red-before-
# green ritual -- both of which depend on the author remembering. A syntactic lint
# was tried first and ABANDONED after measurement: three successive formulations
# ("assert-zero with no floor", "assert-zero over a swallowed stderr", "no numeric
# floor anywhere") each produced false positives on the first files inspected,
# because the vulnerable unit is a CHECK and grep can only see a FILE. That result
# is the reason this script exists in its place: it needs no per-check authoring at
# all, and it asks the only question that matters -- if the product vanished, would
# this driver notice?
#
# WHAT IT FOUND. Sweeping all 211 drivers: 202 red, 9 green, of which 8 are the
# legitimate exclusions below and ONE was a real defect -- parallel_abort.sh
# asserted only that a process "exited promptly" after SIGINT, which a binary that
# does nothing satisfies perfectly, while its header claimed it verified that two
# forked children were reaped. Fixed at M540 by giving it a denominator.
#
# SCOPE. By default it sweeps only the drivers git reports as added or modified,
# because that is when a vacuous check is INTRODUCED and the cost is seconds.
# MUTANT_ALL=1 sweeps everything (~9 minutes, and worth running before a release).
# MUTANT_BASE=<commit> also sweeps every driver changed since that commit, which
# is how a batch of commits gated by one `make ci` gets all of its new drivers
# swept, not only the last commit's (M842).
set -e

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

# Drivers that legitimately stay green against a hollow binary, each with the
# reason. NOT a convenience list: every entry is a driver whose checks are
# structural (they read source or docs) or which skips without a special build.
# A driver added here that does exercise the binary is a coverage hole hidden by
# an exclusion, so tests/smoke/smoke_lint.sh checks this table for stale entries.
#
#   faults, faults_net, faults_net_midstream -- SKIP without a FAULT=1 binary
#   smoke_lint, project_records_lint, doc_commands_lint, argv_nullterm_lint --
#       source/doc lints that mention "$BIN" in passing but assert over files,
#       not over behaviour (argv_nullterm_lint: M1264's argv NULL-termination
#       census; it never invokes $BIN, it scans src/ and its own fixtures)
#   harness_repin_san -- builds its OWN sanitizer jichi-harness from the tree in
#       its OWN git worktree (its header: 'its OWN git worktree of the tree, its
#       OWN objects, its OWN build'), so the sweep's do-nothing binary swap
#       (JC_SMOKE_BIN/JC_SMOKE_HBIN) never reaches the subject it exercises --
#       it stays green against the hollow binary BY DESIGN. Its evidence that it
#       can fail: the wave-A red-first at c97691e3 (not ok 2 and not ok 3 on the
#       unfixed head, ASan stack-use-after-scope in child_apply_env), which the
#       gate's red-first stage replays.
#   harness_push_truncation -- builds its OWN lowered-cap jichi-harness from the
#       tree in its OWN git worktree (its header: 'its OWN git worktree of the
#       tree, its OWN objects, its OWN build'), so the sweep's do-nothing binary
#       swap never reaches the subject it exercises -- it stays green against the
#       hollow binary BY DESIGN. Its evidence that it can fail: the red-first at
#       the commit carrying this driver (not ok 1 on the unfixed head, the
#       refusal assertion).
#   san_memory_safety -- builds its OWN sanitizer jichi from the tree in its
#       OWN git worktree (the harness_repin_san shape, M1210), so the sweep's
#       do-nothing binary swap never reaches the subject it exercises -- it
#       stays green against the hollow binary BY DESIGN. Its evidence that it
#       can fail: the red-first at the pre-fix head (not ok 2/3/3b/5 on the
#       unfixed tree, the pinned heap-buffer-overflow / heap-use-after-free /
#       stack-buffer-overflow frames), re-measured by the lead at the commit
#       carrying this driver.
#   harness_checkin_san -- M1228's leak tooth: builds its OWN sanitizer
#       jichi-harness in its OWN git worktree (line 'git worktree add -q "$WT"
#       HEAD', 'make -j8 SAN=1 WERROR=1 jichi-harness') and runs $SANBIN, its
#       own build, so the sweep's do-nothing binary swap
#       (JC_SMOKE_BIN/JC_SMOKE_HBIN) never reaches the subject it exercises --
#       it stays green against the hollow binary BY DESIGN. Its evidence that
#       it can fail: the host gate's leakcheck at 5980ffe2 (2026-11-26, the
#       22-byte Direct leak the driver was written for) and its red-first in
#       run 0129 (check 3 red on the unfixed tree, green after the three
#       keep-all frees).
#   git_commit_trailers_san -- builds its OWN sanitizer jichi in its OWN git
#       worktree (its header: 'its OWN git worktree of HEAD, its OWN objects,
#       its OWN `make -j8 SAN=1 WERROR=1 jichi`'), so the sweep's do-nothing
#       binary swap (JC_SMOKE_BIN/JC_SMOKE_HBIN) never reaches the subject it
#       exercises -- it stays green against the hollow binary BY DESIGN. Its
#       evidence that it can fail: M1251's red-first (the unfixed head ABORTS,
#       rc 1, the tool's error undelivered -- the pinned heap-buffer-overflow
#       frame jc_utf8_trunc_len <- commit_with_trailers <- commit_run), which
#       the gate's red-first stage replays. It went STAYS GREEN against the
#       hollow binary in the host gate sweep of 2026-12-02 09:52 on BATCH HF2
#       (MUTANT_BASE=12018842), which is what this entry records.
#   smoke_identity -- runs a THROWAWAY copy of the real run.sh against its own
#       fake jichi in a scratch root (its header: 'a THROWAWAY copy of the real
#       run.sh in a scratch dir, with a fake jichi and ONE fake driver'), and
#       clears the inherited JC_SMOKE_BIN for that inner run, so the sweep's
#       do-nothing binary swap (JC_SMOKE_BIN) never reaches the subject it
#       exercises -- its $BIN guards check the tier binary's PRESENCE only,
#       never its behaviour. It stays green against the hollow binary BY
#       DESIGN. Its evidence that it can fail: M1259's red-first on the
#       unfixed head (not ok 3 -- no 'smoke: identity changed' line -- and the
#       tier verdict 'smoke: OK (0 drivers, 0 checks)' where a driver swapped
#       the binary), which the gate's red-first stage replays. It went STAYS
#       GREEN against the hollow binary in the host gate sweep of 2026-12-04
#       00:13 on BATCH M1259+...+M1260 (MUTANT_BASE=d839b39a), which is what
#       this entry records.
#   smoke_timing -- runs a THROWAWAY copy of the real run.sh against its own
#       fake jichi in a scratch root (the smoke_identity shape, M1262, three
#       fake drivers of known durations) and clears the inherited
#       JC_SMOKE_BIN/JC_SMOKE_EXTRA for both inner runs, so the sweep's
#       do-nothing binary swap never reaches the subject it exercises -- its
#       $BIN guards check the tier binary's PRESENCE only, never its
#       behaviour. It stays green against the hollow binary BY DESIGN. Its
#       evidence that it can fail: its red leg is its own throwaway-copy
#       design -- at M1262's red commit the copy it runs is the UNFIXED
#       run.sh, which prints no `smoke-time:` line, so not ok 2/3/8 fail on
#       the unfixed head (one smoke-time line per driver, the ten-slowest
#       section, the failed driver's timing line), green after the fix,
#       which the gate's red-first stage replays.
# this_bench_lint (M1264 batch, SV:0945): a pure tree lint over docs/
# (a line ceiling on this machine's bench notes + its four red legs); it
# never invokes the tier binary, so it stays green against the hollow
# binary by construction -- the M1251 RED-gate shape, excluded like the
# other tree lints above.
# fuzz_deep_lint + fuzz_keep_lint (M1265 batch, P133-P136): self-build
# drivers -- they compile the planted fuzz targets and a libFuzzer shim with
# ${CC:-cc} / clang directly and replay BINARY = a self-built fuzz driver
# (replay() at fuzz_keep_lint), never the tier $BIN. Against the sweep's
# do-nothing $BIN their teeth are unaffected, so they stay green by
# construction -- the M1251 self-build shape, excluded like smoke_timing.
# runner_sigpipe_lint (M1265 batch, P132): a self-build driver -- it copies the
# tree's run.sh + tests/tools into a scratch tier and hardwires the tier binary
# into that scratch run (JC_SMOKE_BIN="$BIN" at its own line 84), which is the
# sweep's hollow override being bypassed by design: the subject is the runner's
# SIGPIPE disposition and sigdfl's contract, not the binary. Against the sweep's
# do-nothing $BIN its teeth are unaffected, so it stays green by construction --
# the M1251 self-build shape, excluded like smoke_timing.
EXCLUDE='faults faults_net faults_net_midstream smoke_lint project_records_lint doc_commands_lint harness_repin_san harness_push_truncation san_memory_safety harness_checkin_san git_commit_trailers_san smoke_identity smoke_timing argv_nullterm_lint this_bench_lint fuzz_deep_lint fuzz_keep_lint runner_sigpipe_lint'

tmp=${TMPDIR:-/tmp}/jc_mutant.$$
mkdir -p "$tmp"
trap 'rm -rf "$tmp"' EXIT INT TERM
mutant="$tmp/jichi"
printf '#!/bin/sh\nexit 0\n' > "$mutant"
chmod +x "$mutant"

# The driver list: changed-only by default, everything under MUTANT_ALL=1.
#
# M579: THE SELECTOR IGNORES COMMENTS. It used to `grep -l '"$BIN"'` over whole
# files, which matched a driver whose ONLY mention of the binary was a sentence
# ABOUT it -- project_records_lint's header says "...driver to invoke \"$BIN\")".
# It was swept, could not possibly notice a mute binary because it never runs
# one, and was reported as a failure. A selector that reads prose selects the
# wrong set, which is the same defect this sweep exists to catch, one level up.
uses_bin() {   # does this driver INVOKE the binary, not merely mention it?
    sed -e 's|#.*$||' "$1" | grep -q '"\$BIN"'
}
if [ -n "${MUTANT_ALL:-}" ]; then
    list=""
    for f in tests/smoke/*.sh; do
        uses_bin "$f" || continue
        list="$list $f"
    done
else
    changed=$(git status --porcelain tests/smoke 2>/dev/null \
              | awk '{print $NF}' | grep '\.sh$' || true)
    # HEAD's own diff too, so a driver committed a moment ago is still covered.
    head_diff=$(git diff-tree --no-commit-id --name-only -r HEAD 2>/dev/null \
                | grep '^tests/smoke/.*\.sh$' || true)
    # M842: MUTANT_BASE=<commit> adds every driver changed since that commit. A
    # batch of milestones gated by one `make ci` on a clean checkout has no
    # working-tree changes, and HEAD's diff is only the batch's LAST commit, so a
    # driver added two commits earlier was never swept -- measured on the
    # M840-M841 batch, whose two new drivers the gate reported as "no changed
    # drivers to sweep". Pass the last pushed master to cover the whole batch.
    base_diff=""
    if [ -n "${MUTANT_BASE:-}" ]; then
        if ! git rev-parse --verify --quiet "$MUTANT_BASE^{commit}" > /dev/null; then
            printf 'mutant: MUTANT_BASE=%s is not a commit here\n' "$MUTANT_BASE" >&2
            exit 2
        fi
        base_diff=$(git diff --name-only "$MUTANT_BASE" HEAD -- tests/smoke 2>/dev/null \
                    | grep '^tests/smoke/.*\.sh$' || true)
    fi
    list=""
    for f in $changed $head_diff $base_diff; do
        [ -f "$f" ] || continue
        uses_bin "$f" || continue
        case " $list " in *" $f "*) continue ;; esac
        list="$list $f"
    done
fi

nrun=0; nskip=0; bad=""
for f in $list; do
    b=$(basename "$f" .sh)
    # _smoke.sh is the harness and run.sh is the tier RUNNER, not drivers --
    # excluded structurally, exactly as tests/smoke/smoke_lint.sh excludes them,
    # rather than by name in the table below. run.sh in particular runs the whole
    # tier, so a hollow binary makes its own children fail while it reports their
    # failures and exits 0, which is correct behaviour for a runner and would have
    # been a permanent false positive here.
    case "$b" in _smoke|run) continue ;; esac
    case " $EXCLUDE " in *" $b "*) nskip=$((nskip + 1)); continue ;; esac
    out=$(JC_SMOKE_BIN="$mutant" JC_SMOKE_HBIN="$mutant" timeout "${MUTANT_TIMEOUT:-120}" sh "$f" 2>&1 || true)

    # A SKIP IS NOT A PASS (M698), and counting it as one is this sweep making
    # the very mistake it exists to catch, one level up.
    #
    # MEASURED: `pdf` and `docs_pdf` skip on any host without a working
    # pdftotext -- the bench has none -- so they never invoke the binary at all.
    # A driver that runs nothing cannot notice that what it did not run is
    # hollow, and reporting it as "STAYS GREEN against a binary that does
    # nothing" accuses it of measuring its own fixtures when it measured
    # nothing whatsoever. Both were swept for the first time when M698 edited
    # them, and the sweep failed the gate over a property they had always had.
    #
    # DELIBERATELY NOT A STATIC EXCLUSION. On a host that HAS a working
    # pdftotext those drivers do exercise the binary and must be swept; this
    # file's own header says a driver excluded while it does exercise the binary
    # is "a coverage hole hidden by an exclusion". The question therefore
    # belongs to the HOST and to the moment of sweeping, not to a list.
    #
    # And it is asked TWICE, because the two skips are different facts: a driver
    # that skips only under the mutant has NOTICED it, which is a pass for this
    # sweep, while one that skips either way was never in a position to notice.
    if printf '%s' "$out" | grep -q '^1\.\.0'; then
        real=$(timeout "${MUTANT_TIMEOUT:-120}" sh "$f" 2>&1 || true)
        if printf '%s' "$real" | grep -q '^1\.\.0'; then
            nskip=$((nskip + 1))
            printf 'ok - %s skips on this host with or without the product, so it was not swept\n' "$b"
            printf '#   %s\n' "$(printf '%s' "$out" | grep '^# skip' | cut -c1-160)"
            continue
        fi
        nrun=$((nrun + 1))
        printf 'ok - %s notices a hollow binary (it skips rather than passing)\n' "$b"
        continue
    fi

    nrun=$((nrun + 1))
    if printf '%s' "$out" | grep -q '^not ok'; then
        printf 'ok - %s notices a hollow binary\n' "$b"
    else
        printf 'not ok - %s STAYS GREEN against a binary that does nothing\n' "$b"
        printf '#   %s\n' "$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"
        bad="$bad $b"
    fi
done

if [ "$nrun" = "0" ]; then
    printf 'mutant: no changed drivers to sweep (%d excluded)\n' "$nskip"
    exit 0
fi
if [ -n "$bad" ]; then
    printf 'mutant: FAILED --%s stayed green (%d swept, %d excluded)\n' \
        "$bad" "$nrun" "$nskip" >&2
    printf 'mutant: a driver that passes without the product is measuring its own\n' >&2
    printf 'mutant: fixtures. Give it a denominator -- see scripts/mutant-sweep.sh.\n' >&2
    exit 1
fi
printf 'mutant: OK (%d drivers swept, %d excluded)\n' "$nrun" "$nskip"
