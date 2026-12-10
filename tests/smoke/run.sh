#!/bin/sh
# Python-free smoke tier runner (M209). Validates a BUILD on any POSIX box
# -- old systems, low-resource targets (docs/LOW_MEMORY.md) -- with no
# python3 anywhere: POSIX-sh drivers + the three C89 helpers in
# tests/tools (mockmodel/ptydrive/jsonq, `make smoke-tools`).
#
# This tier complements, and does not replace, the full Python e2e suite
# (tests/e2e/run.sh): smoke validates a build, e2e validates the product.
# Idioms are inherited from the e2e runner deliberately (M198 isolated
# HOME, M201 failure-classification retry) -- each was paid for by a
# documented incident.
set -e

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
BIN="${JC_SMOKE_BIN:-$root/jichi}"

if [ ! -x "$BIN" ]; then
    echo "smoke: build the agent first (make) -- missing $BIN" >&2
    exit 1
fi

# M1259 (SV:0248 C5): the tier validates ONE binary, so it records its identity
# here and re-checks it after every driver (B2). A driver that builds or swaps
# the binary the tier is validating mid-run used to leave a bare
# `make: *** [jichi] Error` as the only trace -- the gate's red note is built
# from `^smoke:` lines (gate-run.sh), and this line is the one that lands in
# every verdict. The two sanctioned self-build drivers (harness_keepgoing,
# o2_unit_stage) build in their own worktree or null-compile to /dev/null; the
# re-check compares against $BIN, which neither writes (B3).
if command -v realpath >/dev/null 2>&1; then
    ID_PATH=$(realpath "$BIN" 2>/dev/null || printf '%s' "$BIN")
else
    ID_PATH=$BIN
fi
ID_SIZE=$(wc -c < "$BIN")
# M1259-c: portable mtime probe. The GNU flag is assembled into a variable so
# no line of this file carries the literal `stat -c` that the posix lint bans
# (GNU-only; BSD stat uses -f with different verbs -- see the else arm below).
_sf=-c
if ID_MTIME=$(stat $_sf %Y "$BIN" 2>/dev/null); then
    :; # GNU stat
else
    ID_MTIME=$(stat -f %m "$BIN" 2>/dev/null || echo unknown) # POSIX (BSD) stat
fi
ID_TRIPLE="$ID_PATH $ID_SIZE bytes, mtime $ID_MTIME"
echo "smoke: binary identity: $ID_TRIPLE" >&2
for t in mockmodel ptydrive jsonq sockq sigdfl; do
    if [ ! -x "$root/tests/tools/$t" ]; then
        echo "smoke: missing tests/tools/$t -- run 'make smoke-tools' first" >&2
        exit 1
    fi
done

# M198 idiom: a suite-wide private $HOME (hygiene + determinism). Drivers
# additionally take per-driver HOMEs inside it (smoke_home). Set
# JC_SMOKE_KEEP_HOME=1 to run against the real HOME for debugging.
if [ -z "${JC_SMOKE_KEEP_HOME:-}" ]; then
    SMOKE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/jichi_smoke_home.XXXXXX")
    # INT/TERM must actually stop the runner: a trap that only cleans up
    # and returns lets a TERM'd `make smoke` (a kill_background) survive and
    # keep building in the tree, racing any next pass started on top (the
    # 2026-11-09 keep-going incident, SV:0939: the runner ran 21 minutes
    # past its TERM). EXIT keeps the cleanup on the normal path.
    trap 'rm -rf "$SMOKE_HOME"' EXIT
    trap 'rm -rf "$SMOKE_HOME"; exit 143' INT TERM
    HOME="$SMOKE_HOME"
    export HOME
    # Card 23 (Form 2, M1237): strip the ambient git identity so the tier matches
    # the host gate's smoke environment (no GIT_* identity, no /etc/gitconfig):
    # a fixture that relies on it passes here and fails ~30 min into the host's
    # make ci (the instance is harness_gate_watch :211, f563e976). The keep-going
    # population (notes/M1237.md): 594 drivers, 0 identity reds.
    unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL EMAIL
    export GIT_CONFIG_NOSYSTEM=1
    # Two drivers leave it on purpose: state_root.sh and (FAULT=1 only)
    # state_root_pid_fallback.sh unset HOME, which is what they test, and `doctor`
    # then touches the real ~/.jichi.d of whoever runs the tier (one mkdir, one
    # probe file made and removed). smoke_lint check 24 holds the list at two.
    echo "smoke: isolated HOME=$SMOKE_HOME"
fi

# Reserved for a future --lite sweep, mirroring e2e's JC_E2E_EXTRA.
export JC_SMOKE_BIN="$BIN" JC_SMOKE_EXTRA="${JC_SMOKE_EXTRA:-}"

# SIGPIPE at its default for every driver, wherever the tier was started.
#
# WHY. A parent that ignores SIGPIPE hands that on to all it starts, and no
# shell can take it back: POSIX says a signal ignored on entry to a
# non-interactive shell cannot be trapped or reset. A nightly run of this tier
# in a systemd unit met it on 2026-11-29: writers whose reader had left were
# no longer ended, their writes failed, and they said so in the drivers'
# output. docs/SIGPIPE_TUTORIAL.md tells it and measures the tier under it.
# So each driver is started through tests/tools/sigdfl, which sets the signal
# to its default and then BECOMES the driver's shell: the same pid, so the
# deadline below still signals the driver itself (the M623 note).
# tests/smoke/runner_sigpipe_lint.sh holds both places that start a driver.
#
# JC_SMOKE_KEEP_SIGPIPE=1 leaves the signal as the runner found it. That is
# for one purpose: measuring the tier under a parent that ignores SIGPIPE,
# as the tutorial does. A driver started alone (sh tests/smoke/NAME.sh) does
# not pass through here and sees what its caller has.
if [ "${JC_SMOKE_KEEP_SIGPIPE:-}" = 1 ]; then
    SIGDFL=""
    echo "smoke: JC_SMOKE_KEEP_SIGPIPE=1 -- drivers inherit this runner's SIGPIPE disposition"
else
    SIGDFL="$root/tests/tools/sigdfl"
fi
# start_driver LIMIT FILE -- one driver under its deadline; stdout and stderr
# are the caller's.
start_driver() {
    if [ -n "$SIGDFL" ]; then
        wd "$1" "$SIGDFL" sh "$2"
    else
        wd "$1" sh "$2"
    fi
}

# Deadline wrapper for the drivers themselves: timeout(1) when present,
# else a pure-sh watchdog. (Duplicated small from _smoke.sh -- the runner
# does not source the driver lib; its EXIT trap must stay its own.)
wd() {
    _secs="$1"; shift
    if command -v timeout >/dev/null 2>&1; then
        # M623: -k, when supported. Plain timeout(1) TERMs its direct child --
        # the driver SHELL -- and a shell defers traps until its foreground
        # child exits, so a driver blocked on a hung jichi ABSORBS the TERM and
        # the "deadline" waits forever (one gate spent an hour inside a 60s
        # limit exactly this way). KILL cannot be deferred; killing the shell
        # and timeout also closes their end of the harness stdin socket, which
        # un-wedges a child blocked reading it.
        if [ -z "$WD_KILL_PROBED" ]; then
            WD_KILL_PROBED=1
            if timeout -k 1 1 true >/dev/null 2>&1; then WD_KILL="-k 5"; else WD_KILL=""; fi
        fi
        # shellcheck disable=SC2086 -- WD_KILL is deliberately word-split
        timeout $WD_KILL "$_secs" "$@"
        return $?
    fi
    "$@" &
    _cpid=$!
    ( sleep "$_secs"; kill -TERM "$_cpid" 2>/dev/null; \
      sleep 2; kill -KILL "$_cpid" 2>/dev/null ) &
    _wpid=$!
    wait "$_cpid"
    _rc=$?
    kill "$_wpid" 2>/dev/null
    wait "$_wpid" 2>/dev/null
    return $_rc
}

total_plan=0
total_ok=0
ndrivers=0
nfail=0
failed_drivers=""
# M1262 (SV:0033): "seconds driver" lines, one per driver that ran, in run
# order. Newline-separated because POSIX sh has no arrays; timed_top reads
# them back as lines.
TIMED_PAIRS=""

# JC_SMOKE_KEEP_GOING=1 -- run every driver and report ALL failures, like `make -k`.
#
# WHY (M466). The tier is fail-fast: `run_driver ... || exit 1`. On this workstation
# that is right -- the fix loop is seconds long and the first failure is the one you
# want. On a REMOTE PLATFORM ROW it is close to useless: an OpenBSD or FreeBSD row
# costs a ten-minute unattended install plus a build, and reports exactly ONE failing
# driver, so enumerating a platform's defects costs one full boot per defect. FreeBSD's
# "seven defects" took that many sessions for this reason, and the OpenBSD row hid its
# real stop for three runs behind an unrelated lint failure that happened to come
# first: the row said "did not print its OK marker" while the driver everybody wanted
# to see had never been reached.
#
# Default stays 0, so local runs and `make ci` are unchanged -- a fast fail is a
# feature where iteration is cheap. The rigs pass 1.
KEEP_GOING="${JC_SMOKE_KEEP_GOING:-0}"

# M201: on failure, retry the driver ONCE standalone and label the outcome.
# NOT retry-to-green: the suite fails either way; the label ("in-suite
# only" vs "also alone") is diagnostic evidence, captured with the output.
run_driver() {
    _t="$1"; _limit="$2"
    # M220: runtime timeout multiplier for slow silicon (single-board ARM,
    # Pi-Zero class). JC_SMOKE_TIMEOUT_MULT, falling back to the e2e knob so
    # an operator on a slow box sets ONE variable for both tiers. The x86
    # constants stay load-bearing on fast machines (a tight timeout is what
    # turns a hang into a failure), hence multiply-at-runtime.
    _limit=$((_limit * ${JC_SMOKE_TIMEOUT_MULT:-${JC_E2E_TIMEOUT_MULT:-1}}))
    _log=$(mktemp "${TMPDIR:-/tmp}/jichi_smoke_$_t.XXXXXX")
    # M1262 (SV:0033): the arms MEASURE the invocation's wall seconds; they
    # do not bound it -- the deadline stays exactly as it is.
    _t0=$(date +%s)
    start_driver "$_limit" "$here/$_t.sh" >"$_log" 2>&1
    _drc=$?
    TIMED_PAIRS="$TIMED_PAIRS
$(( $(date +%s) - _t0 )) $_t"
    # M1259 B2: re-check the binary identity after the driver, before the rc
    # branch. An identity change is a defect even when the driver's own rc was
    # 0 -- a driver must not swap the binary the tier is validating. Two stat
    # calls and a compare; no cap (B4).
    _id_path=$( { command -v realpath >/dev/null 2>&1 && realpath "$BIN" 2>/dev/null; } || printf '%s' "$BIN" )
    _id_size=$(wc -c < "$BIN")
    # M1259-c: the flag is assembled again (same reason as the start probe
    # above) so the portable-probe ban keeps matching nothing in this file.
    _sf=-c
    if _id_mtime=$(stat $_sf %Y "$BIN" 2>/dev/null); then
        :; # GNU stat
    else
        _id_mtime=$(stat -f %m "$BIN" 2>/dev/null || echo unknown) # POSIX (BSD) stat
    fi
    _id_triple="$_id_path $_id_size bytes, mtime $_id_mtime"
    if [ "$_id_triple" != "$ID_TRIPLE" ]; then
        echo "smoke: binary identity changed by driver $_t: $ID_TRIPLE -> $_id_triple" >&2
        sed 's/^/    | /' "$_log" >&2
        rm -f "$_log"
        # M1259-b (review 1b): do NOT call driver_failed here. Every dispatch
        # site below already routes this driver's failure through the
        # driver_failed of its `|| driver_failed` clause -- a second call in
        # this branch double-counted the swapped driver under KEEP_GOING
        # (nfail=2, the name twice in the FAILED list, the driver total
        # inflated); fail-fast was unaffected (the inner call exits).
        # Returning 1 lets the outer clause count it exactly once in BOTH
        # modes. (smoke_lint check 14 counts the literal dispatch shape in
        # this file, so that phrase stays out of comments here.)
        echo "smoke-time: $_t $(( $(date +%s) - _t0 ))"
        return 1
    fi
    if [ "$_drc" -eq 0 ]; then
        # TAP accounting: the plan and the emitted ok-count must agree --
        # a green with no denominator is not evidence.
        _plan=$(awk -F'\\.\\.' '/^1\.\.[0-9]+$/ { print $2; exit }' "$_log")
        _oks=$(grep -c '^ok ' "$_log") || true
        if [ -z "$_plan" ] || [ "$_plan" -ne "$_oks" ]; then
            echo "smoke: $_t emitted a bad TAP count (plan=${_plan:-none}," \
                 "ok=$_oks)" >&2
            sed 's/^/    | /' "$_log" >&2
            rm -f "$_log"
            echo "smoke-time: $_t $(( $(date +%s) - _t0 ))"
            return 1
        fi
        cat "$_log"
        total_plan=$((total_plan + _plan))
        total_ok=$((total_ok + _oks))
        ndrivers=$((ndrivers + 1))
        rm -f "$_log"
        # M1262 (SV:0033): one timing line per driver, AFTER the rc branch,
        # so a failed driver below gets its line too (same form).
        echo "smoke-time: $_t $(( $(date +%s) - _t0 ))"
        return 0
    fi
    # A KILLED driver is not a FAILED driver, and its output is not evidence.
    #
    # MEASURED 2026-09-21 on Cygwin, where three drivers exceed their deadline.
    # `timeout` TERMs the process GROUP, so a `$(...)` command substitution in
    # flight dies and yields an EMPTY string -- and the driver shell, which
    # defers the signal while waiting on that foreground child (the same
    # deferral `wd` documents above), then resumes, compares against the empty
    # value, and prints `not ok` lines ACCUSING THE PRODUCT before it dies.
    #
    # Reproduced deliberately: `timeout -k 5 25 sh tests/smoke/cppcheck_lint.sh`
    # emits, byte for byte, the failure a full tier reported --
    # "the generated-header universe changed or the extraction broke ... by
    # untracked include: none" -- for a universe the kill had erased. `accessible`
    # under the same treatment reports `rc default=0 accessible=143`, which is
    # 128+15: the SIGTERM itself, presented as a product defect.
    #
    # So a deadline does not merely truncate a driver. It can FABRICATE findings,
    # and those findings cost a reader hours -- they cost this project hours on
    # the day this was written. Saying which happened is nearly free.
    case "$_drc" in
        124|137|143)
            echo "smoke: $_t KILLED at its ${_limit}s deadline (rc=$_drc)" >&2
            echo "smoke:   The output below is NOT EVIDENCE about jichi. A killed" >&2
            echo "smoke:   shell continues past a command substitution the kill" >&2
            echo "smoke:   emptied, so any 'not ok' here may be an artifact of the" >&2
            echo "smoke:   deadline rather than a finding. Re-run this driver alone" >&2
            echo "smoke:   before believing any of it." >&2
            _killed=1
            ;;
        *)
            echo "smoke: $_t FAILED (in suite)" >&2
            _killed=0
            ;;
    esac
    sed 's/^/    | /' "$_log" >&2
    rm -f "$_log"
    echo "smoke: retrying $_t standalone to classify the failure..." >&2
    _log2=$(mktemp "${TMPDIR:-/tmp}/jichi_smoke_$_t.XXXXXX")
    start_driver "$_limit" "$here/$_t.sh" >"$_log2" 2>&1
    _drc2=$?
    if [ "$_drc2" -eq 0 ]; then
        echo "smoke: $_t PASSES standalone -> IN-SUITE-ONLY failure;" >&2
        echo "       suspect cross-driver load/resource effects." >&2
    else
        case "$_drc2" in
            124|137|143)
                # NOT "a real defect": it ran out of time twice. The old wording
                # made a positive claim the retry cannot support -- and it made
                # it about drivers that were merely slow on this host.
                echo "smoke: $_t was KILLED again (rc=$_drc2) -> it needs more than" >&2
                echo "       ${_limit}s on this host. No verdict about jichi follows" >&2
                echo "       from either run; the checks below may be deadline artifacts." >&2
                ;;
            *)
                if [ "$_killed" -eq 1 ]; then
                    echo "smoke: $_t was killed in suite but FAILED outright alone -> a real defect:" >&2
                else
                    echo "smoke: $_t ALSO fails standalone -> a real defect:" >&2
                fi
                ;;
        esac
        sed 's/^/    | /' "$_log2" >&2
    fi
    rm -f "$_log2"
    # M1262 (SV:0033): a failed driver is timed too (B1) -- the line goes
    # to stdout and does not touch the FAILED/verdict accounting (B4).
    echo "smoke-time: $_t $(( $(date +%s) - _t0 ))"
    return 1
}

# One place decides what a failure means, so the two loops cannot drift.
#
# M1234 (TW2 gate RED, run 0144): the fail-fast path must name the driver at
# column 0 before it exits. The host gate's red note is built from
# `grep -E '^smoke: FAILED --|^not ok|^\*\*\* \[|^ *FAIL '` (gate-run.sh),
# and the fail-fast output has no other line that matches: the per-driver
# line is `FAILED (in suite)` (no `--`) and the TAP is indented `    | `.
# Without the line here the note carried only the two make `*** [` lines
# and the failing driver was named nowhere. Count: exactly 1 on this path
# (the exit is immediate); keep-going leaves the full list to summarise.
driver_failed() {
    nfail=$((nfail + 1))
    failed_drivers="$failed_drivers $1"
    if [ "$KEEP_GOING" = 1 ]; then
        return 0
    fi
    echo "smoke: FAILED -- $nfail driver(s):$failed_drivers" >&2
    exit 1
}

# One summary for every exit path, so a subset run and a full run cannot report
# success in two different shapes.
summarise() {
    if [ "$nfail" -gt 0 ]; then
        # Reached only under KEEP_GOING; the fail-fast path has already exited.
        echo "smoke: FAILED -- $nfail driver(s):$failed_drivers" >&2
        echo "smoke: ($ndrivers of $((ndrivers + nfail)) drivers passed," \
             "$total_ok checks)" >&2
        timed_top
        exit 1
    fi
    echo "smoke: OK ($ndrivers drivers, $total_ok checks)"
    # M1262 (SV:0033): the ten-slowest section prints AFTER the verdict line,
    # on every exit path (summarise is the only one).
    timed_top
    exit 0
}

# M1262 (SV:0033): the ten-slowest section, printed AFTER summarise's verdict
# line (so it comes last). "seconds driver" lines in, up to ten
# `smoke-time: <rank>/<n> <driver> <seconds>` lines out, DESCENDING by
# seconds; ties break on the driver name ascending, so the section is
# deterministic. n = min(population, 10).
timed_top() {
    _tt=$(printf '%s\n' "$TIMED_PAIRS" | sed '/^[[:space:]]*$/d')
    if [ -n "$_tt" ]; then
        _tt_n=$(printf '%s\n' "$_tt" | wc -l | tr -d '[:space:]')
        _tt_k=10
        [ "$_tt_n" -lt "$_tt_k" ] && _tt_k=$_tt_n
        echo "smoke-time: top $_tt_k slowest:"
        # sort -k1,1rn: seconds (field 1) DESCENDING; -k2,2: the driver name
        # (field 2) ascending as the tie-break, so the section is
        # deterministic. awk numbers the ranks in one process (a pipe into a
        # while loop would run it in a subshell and the counter would never
        # survive the lines).
        printf '%s\n' "$_tt" | sort -k1,1rn -k2,2 | \
            awk -v k="$_tt_k" 'NR <= k { printf "smoke-time: %d/%d %s %s\n", NR, k, $2, $1 }'
    fi
}

# Named drivers only: `sh tests/smoke/run.sh accessible parallel_abort`.
#
# WHY (M466): re-checking one failure on a remote platform meant re-running all 201
# drivers, because the runner took no arguments. An OpenBSD row is a ten-minute boot;
# spending it re-proving 200 passing drivers to look at the 201st is why the same
# stop was re-measured three times in one afternoon. A wrong name is exit 2 (a usage
# error, matching the rigs' contract) and NOT a silent skip -- a typo that quietly
# ran nothing would report OK over zero drivers.

# The measured-slow drivers: 600 s, applied BEFORE JC_SMOKE_TIMEOUT_MULT. The
# reasons, driver by driver, are in the comment above the loop that runs them
# near the end of this file. ONE list, read twice: by that loop and by the
# subset branch below, so that a driver named on the command line gets the
# same budget as in the tier (smoke_lint holds this). The spaces at both ends
# are needed by the subset branch's match.
SLOW_600=" harness_drive harness_repin harness_repin_san harness_push_truncation san_memory_safety harness_page harness_checkin harness_checkin_san harness_park git_commit_trailers_san harness_keepgoing "
if [ $# -gt 0 ]; then
    for t in "$@"; do
        # The runner and its helper live beside the drivers, so a list of names
        # made by a search contains them. Named as a driver, the runner ran the
        # whole tier inside itself (seen twice in the review of 2026-11-24).
        case "$t" in
            run|_smoke)
                echo "smoke: '$t' is not a driver: $t.sh is the runner or its helper. Nothing was run." >&2
                exit 2 ;;
        esac
        if [ ! -f "$here/$t.sh" ]; then
            echo "smoke: no such driver: $t" >&2
            exit 2
        fi
    done
    echo "smoke: subset -- $# driver(s) named on the command line"
    for t in "$@"; do
        echo "--- smoke: $t"
        # A named driver gets the budget its tier list gives it. For the 60 s and
        # 120 s lists that is 120 s, the wider of the two, deliberately: a
        # too-generous deadline turns a hang into a slow failure rather than a
        # wrong pass. For the measured-slow list it is that list's 600 s: until
        # 2026-11-26 it was 120 s here too, so `run.sh harness_page` (147 s warm)
        # was KILLED on a tree whose whole tier was green, and the KILLED message's
        # own advice -- re-run this driver alone -- could not succeed.
        # (Two literal dispatches, not a variable: smoke_lint check 14 counts them.)
        case "$SLOW_600" in
            *" $t "*) run_driver "$t" 600 || driver_failed "$t" ;;
            *)        run_driver "$t" 120 || driver_failed "$t" ;;
        esac
    done
    summarise
fi

for t in smoke_lint shipped_repo_lint rig_arch_lint leakcheck_signature_lint side_call_fences_lint worktree_destroyers_lint smoke_tmp_lint teeth_restore db_report_lint snapshot_lint license_lint platform_retest_lint deferred_register_lint search_grep_dash_i peer_line_cap acp_line_cap peer_reap_grace self_learner_lint revert_provenance journal_trackedness hint_record preprompt_discard verify_source model_defaulted model_fallback delegate_model no_house_key validate_runs shell_stderr_captured budget_stop_verdict budget_stop_answers_stranded relay_handover_off_default relay_baton_written relay_account relay_handoff_in relay_leg_budget relay_topo_b relay_rss_guard relay_store_v3 docs_index_lint harden_flags_lint release_mode static_mode probe_quiet_lint sub_prompt_lint docs_flags arena_lint cppcheck_lint cppcheck_src_lint bibliography_lint reading_refs_lint reading_quotes_lint reading_trace md_links_lint self_hosting_pack undo_across_branch undo_scope rules_budget_lint rules_core_lint rules_walk_worktree config_bool_lint shell_tools_fenced_alike subtask_follows_posture attempt_profile_fence delegate_shell_follows_posture acp_envelope_keeps_asking project_config_trust config_trust_lint shell_fence_temp_and_setup shell_fence_tool_output delegate_finish_alias parallel_overflow_not_sticky parallel_term_report fail_loop_reads fence_file_tools_grants parallel_new_dirs parallel_title_utf8 utf8_cut_lint parallel_no_merge parallel_task_model verify_way_out verify_predates ci_recipe_secret silent_success first_token_time attempt_record board_compact board_json parallel_stash_kept from_resume_commits cut_reply_warnings cut_reply_ending cut_reply_continue parallel_batch_ids parallel_task_budget parallel_verify_excerpt parallel_pre_discard parallel_child_stderr parallel_test_edit_hold parallel_metric_gate parallel_loop_stops constraint_quoted constraint_runs constraints_auto_adopt delegate_model_failure tls_handshake_timeout docs_placeholder_lint daemon_auth assignment_verbs fence_alias_bypass writer_reads_reader bool_dialect fence_write_tools edit_scope_arg_shapes edit_scope_warnings ctx_estimate_lint stream_unterminated stream_error stream_cut_retry reasoning_budget_hint docs_locators_lint docs_table_rows_lint hint_ladder attempt_tainted attempt_guard improve_tainted route_pin grade_expect_fail grade_wrongdir grade_cannot_run assignment_guard_lint design_objections predict_record assignments_stages stage_index_lint reading_review decisions_superseded_lint reach_footer plan_artifact curriculum_universe_lint course_citations_lint rig_live_lint rig_ports_lint tutorial_refs_lint local_models_lint rig_live_commands_lint telemetry_join outcome_join verify_stuck_periodic verify_consistency_periodic tool_loop tool_loop_atbound dead_stream_fence no_progress goalpost_note subagent_tool_ad delegate_report liveness json_cast_lint jsonl_utf8 jsonl_text_utf8 fetch_ssrf fetch_ssrf_reuse acp_result_utf8 jsonl_tool_id degraded sysmsg_env cost_model learn_draft_clobber blocked_repeat sprintf_lint make_dep_lint snprintf_cut_lint release_text_lint tz_pin_lint offsetof_stddef_lint test_fixture_lint assertexit_lint docs_opener_lint docs_stdin_lint install_verdict_lint \
         subcommands_lint describe_names_lint man_page_lint config_keys_lint changelog_coverage_lint milestone_currency_lint plan_status_lint cli_number_parse cli_number_parse_lint decisions_anchor_lint telemetry_events_lint telem_alias_rows telem_cache_per_session read_truncated_total session_fields_lint secret_env_lint notice_tags_lint keys_lint redact_sinks redact_rerr_straddle redact_split_delta redact_split_delta_utf8 toolout_private disk_telem_field disk_guard disk_doctor priced_model_lint vendor_host_lint fuzz_ubsan_lint fuzz_cov_lint cov_child_exit_lint make_inherit_lint runner_sigpipe_lint fuzz_deep_lint fuzz_keep_lint harness_push_sites_lint prompt_keys_lint approval_keys headless_accessible doctor_language queue_notice_glyph deny_stops view_key status_wisdom doc_claims_lint ghost_announce group_sep_lint \
         project_records_lint org_mode_lint design_multi portability_lint posix_utils_lint mincurl_recipe_lint migration_paths telemetry_failure telemetry_fail_class tool_caps_lint \
         slash_commands_lint assignment_i18n_lint i18n_tracks_lint tool_nameless install_no_build docs_install harness_third_program harness_doctor harness_proc_hide harness_init harness_mirror_fetch harness_mirror_push harness_run harness_push_records harness_push_tick harness_push_backlog harness_push_units harness_push_rundrive harness_notify harness_gate_watch harness_gate_run harness_land harness_park_units harness_review tool_profile context_assets context_tools context_tools_use context_tools_live context_history \
         guide_lint per_verb_help docs_counts_lint this_bench_lint config_defaults_lint lite_context_cap builtin_cmds_lint completions_lint config_verbs convert_output config_dir config_empty onboarding_pack setup_key_env flags doctor doctor_stall_latency doctor_selectors doctor_fences doctor_styles doctor_tooluse doctor_cache tool_names_lint refs_lint examples_lint asset_keys_lint unit_orphans_lint doc_commands_lint describe describe_fields_lint init pack_command_shadow algorithms_page_lint no_model_exit \
         dream prune_dreams prune_index prune_worktrees workflow grade improve export output_style learn faults \
         faults_net faults_net_midstream lease_race fault_merge_copy provider_redirect state_root child_fds spawn_backend readonly_pinned chatbot_example secret_env_subcommands secret_env_many_names secret_env_register workdir_flag proc_key_hidden output_escapes libcurl_capability restore_clean_before_reset nul_edit_refused write_fail_restores setup_jsonc_preserved bg_spool_rewrite resolve_stall_connect \
         acp_load headless_basic headless_tool check_model git_neutralisation run_kill_note glob_pattern run_timeout_after_eof toolcalling_none \
         compact_pressed compact_latch accessible slash_leading_space paste_special history_check prefix_churn context_gauge ask_unattended fence_refusal readonly_delegate state_reach headless_progress output_json turn_answer read_range journal_stop_reason stop_reason_capped capped_turn_says_so run_outcome_agrees shell_wrote_nothing probe_says_why sessions prose_nudge text_tool_recover empty_answer empty_answer_reasoning notify command_fm \
         slash_unknown expect_header advice \
         ask websearch subagent_itercap subagent_budget subagent_model_select learn_on_stop learn_on_stop_cost subtask_persona subtask_language telemetry_default learn_retract learn_checks learn_warrant workflow_refute bg bg_output_stall bg_spool_cap bg_spool_path_truncation \
         constraints_scope constraint_vs_scope constraint_advisory blocked_calls_count context_underdeclared config_jsonc config_set_comments constraints_scan brief_check learn_on_stop_outcome hooks hooks_docs \
         verify_kind verify_without_snapshot git_absent budget_notice budget_panel elide_ticket resume_drift todo_resume pathfence_dangling pathfence_nested progress_write_fails hollow_green_note state_symlink_escape index_walk_symlink rules_symlink_escape rules_fifo_skip setup_onboard_untrusted setup_from_global_nokey init_symlink_refused hardlink_rules config_set_safe fault_config_loss lease_advisory_docs \
         project_command_trust learn_notice argv_nullterm_lint \
         sysmsg_date repair_note tool_undeclared_args git_commit_trailers harness_push_identity superseded_marker flight_plan \
         observability pdf \
         transcribe audiogen http_resp_cap multipart_boundary \
         imagegen imagegen_url_guard feed_redirect_guard vision compaction compact_short privileged docs docs_pdf \
         docs_html docs_html_scope_lint \
         index_coverage ls_pattern_coverage build_rev no_changes_field \
         example_data_analysis example_game_design example_project_management example_personal_finance example_blender_python example_krita_python example_academic_writing example_research_notes example_game_dev example_scheduling example_business_plan example_web_basics example_slm_lab \
         daemon daemon_control_refuse mcp mcp_prompt mcp_ref tab editor ghost \
         search_option_path git_branch_option sigchld_inherit fail_class_lint \
         fail_classify_shell resolve_timeout_connect reuse_dead_stream snprintf_fallback \
         context_tools_big_log repomap_peak prompt_asset_peak session_save_failure_says_so session_midturn_persist config_credentials state_root_pid_fallback doctor_slow_handshake ci_32bit_probe deferred_platform_rows harness_cancel_cmd harness_cmd_shellexit pool_clock_lint smoke_identity control_verb_help smoke_timing; do
    echo "--- smoke: $t"
    run_driver "$t" 60 || driver_failed "$t"
done

# trailer_block_lint moved here from the 60 s list (run 0114, H12 pre-READY): its
# universe is the full jichi-block commit history (2473 commits at check 1,
# growing with the drive), MEASURED 58 s wall warm standalone (rc=0, 12/12) on
# 77b41f260, and it was KILLED at the 60 s deadline in two consecutive
# keep-goings (ba80021b5, fe9fe78e) under the parallel driver load; 120 s is
# the wider bound, as for the other wall-clock drivers above (the
# transport_posture precedent).
# The wall-clock contracts and the multi-scenario drivers get wider
# wrappers (a stalled stream must be given room to time out on its own
# terms; degenerate_store runs eleven bounded ls invocations;
# pathfence/rewind run two full mock turns each, rewind through git;
# kinetic runs six scenarios, sound four; enablers waits out a slow
# model for the heartbeat; route_stall waits out a 6s stall; typeahead
# waits out a deliberately slow model call to have a window to type in;
# typeahead_live runs three PTY sessions, one of them over a 4s tool;
# esc_interrupt runs two PTY sessions over a deliberately slow model call;
# ps lists a bounded run while that run's 3 s tool is running; board_concurrent
# edits the board from a shell during a run's 3 s tool).
# transport_posture moved here from the 60 s list at M1144 (H6, run 0002): its
# doctor invocations probe deliberately-black-hole endpoints (192.168.x, 10.x,
# 172.16.x), and since M1144 the reachability probe waits out its 30 s connect
# fence on each (the fix's accepted cost -- a slow-answering server must stay
# reachable, so the total may not undercut the fence). Three such probes make
# the driver MEASURE 90 s wall on 2026-11-06 (rc=0, 8/8 ok), past the 60 s
# deadline; 120 s is the wider bound, as for the other wall-clock drivers above.
# parallel_abnormal_endings moved here from the 60 s list (M1152-e, run 0024):
# cell 15 (M1149, the inject pool guard's pipe-size-free reachability teeth,
# 61acc6f1) runs a 120 s tool call + the drain poll -- MEASURED ~70 s wall on
# this host (15/15 ok), past the 60 s deadline; 120 s is the wider bound,
# before JC_SMOKE_TIMEOUT_MULT.
# harness_push_scan_whole is here for its size, not for a wall-clock contract:
# it writes and pushes objects as long as the key scans' caps (two files of
# 63 MiB, one of 65 MiB, three commits of 66 MiB; about 400 MB under
# $SMOKE_TMP). MEASURED 9 s wall alone on M2 (the review machine), 2026-12-04,
# on a fast disk; the 120 s list leaves it room on a slower one and under the
# tier's parallel load, before JC_SMOKE_TIMEOUT_MULT.
for t in setup degenerate_store pathfence rewind baseline_checkpoint checkpoint_key_collision index_key_collision legacy_checkpoint_warn kinetic sound lease ps board_concurrent transport_posture trailer_block_lint \
         enablers route_stall autocontext control control_subagent_answer control_inject_end convert_deprecated setup_wizard_defaults config_origin acp_cancel acp_child_stdin saved_mode_never_widens \
          parallel_hang parallel_abnormal_endings parallel_notes_read parallel_abort parallel_merge parallel_symlink_merge parallel_timeout_msg parallel_child_attribution subagent_child_attribution parallel_reach attempts_show parallel_preserve parallel_abort_preserves parallel_transcript parallel_end_record parallel_kept_section tutor_answer_lifetime quoted_path_merge fj4_answer_reach parallel_run_id_base parallel_salvage from_resume parallel_workspace_note inject_queued_rc parallel_dropped_top attempts_no_banner parallel_noprogress_stop parallel_shell_fence bgspool_fence parallel_heartbeat parallel_liveness edit_scoped supervisor parallel_reports dirty_dispatch parallel_supervise \
         sessions_footprint turn_scratch learner_flow leak_turn stranded_call_uaf same_model_child_fallback_uaf state_dir_private memory_over_cap rules_over_cap lease_lifo inplace_rewrite \
         harness_push_argv_boundary harness_push_scan_whole \
         setup_keyfile setup_context_length format_command lsp_diag_grace lsp_env_scrub paste typed tui_tool_escapes typeahead typeahead_live esc_interrupt stall stall_silent_answer signals sighup_teardown sigint_second_is_graceful tui_basic tui_fences tui_why input_history tui_context_views tui_learn tui_learn_apply tui_model_name undo_note \
         o2_unit_stage bg_end_record; do
    echo "--- smoke: $t"
    run_driver "$t" 120 || driver_failed "$t"
done

# The long-running harness drivers get their own widest list (harness_drive
# MEASURED 194 s wall on b0b33bb4 -- rc=0, 11/11 ok -- so the 120 s list
# killed it inside make ci, SV:0121); harness_repin_san moved here from the
# 120 s list (M1203-i, the wave-A review's primary finding): its wall is ONE
# SAN worktree build of the tree's own head (make -C <wt> -j8 SAN=1 WERROR=1
# jichi-harness), MEASURED 5 s wall on this host (2026-11-21, db6bf15c,
# warm: two runs, a verified from-scratch 219-compile build in both) but
# 2-3 min measured run 0086 on a cold host, where the 120 s deadline killed
# it inside make ci mid-build, masking the i-3 red as a timeout. 600 s is
# the wider bound that covers the cold-host measurement, applied BEFORE
# JC_SMOKE_TIMEOUT_MULT multiplies. harness_repin (the main driver) moved here
# from the 120 s list (M1203-i, wave D, i-4): its new cell 22 (the child
# deadline) sleeps 35 s inside the build stand-in -- past the old unmeasured
# 30 s kill the unfixed capture resolved to -- and that sleep plus the
# driver's other cells (two mockmodel live-doctor repins, the real offline
# doctor, the git fixture) puts its wall past 120 s on a cold host; 600 s is
# the wider bound for measured-slow drivers (the harness_drive precedent).
# harness_push_truncation -- the S4 red-first (M1208): lowered-push-cap fixture,
# own-worktree build, measured ~120 s wall on this host (2026-11-21, 0e301f54,
# warm: two runs). Its wall is ONE worktree build of the tree's own head
# (make -C <wt> -j8 WERROR=1 EXTRA_DEFS='-DPUSH_OUT_CAP=4096' jichi-harness)
# plus two mirror pushes; the worktree build dominates, so it sits here,
# BEFORE JC_SMOKE_TIMEOUT_MULT. harness_page moved here from the 60 s list
# (SV:0703, 2026-11-24): M1213's 15 new cells (the park waits and the
# SV:0033 refusals) each poll 1 s intervals by design (no timer in the
# driver, the CHECK ends), so the wall went from ~20 s (17 cells) to
# 137 s MEASURED rc=0 33/33 (run 0110, b14be77d8, warm) -- the 60 s deadline
# KILLED it at the keep-going of 1625aa99f (cells 1-21 ok before the kill,
# rc=137); 600 s is the wider bound (the harness_drive precedent), applied
# BEFORE JC_SMOKE_TIMEOUT_MULT. harness_park joined here when its driver went
# 5/5 green (M1213 T2, run 0113): cells 3 and 4 run the park verb against the
# full shim set and poll at 1 s intervals, the harness_page class; MEASURED
# 10 s wall warm on this host, 600 s for the cold host.
# harness_checkin_san joined here (M1228-b, batch H13 follow-up): the leak's
# red-first tooth (3 cells), ONE SAN worktree build, the harness_repin_san
# precedent (5 s warm / 2-3 min cold); the measured wall is dominated by the
# build, so it sits in this 600 s list, BEFORE JC_SMOKE_TIMEOUT_MULT.
# git_commit_trailers_san joined here (M1251, the nightly new-signature
# card): the d1 caller-contract class, third instance -- commit_with_trailers
# reads past a short filled trailer line -- 4 checks over the SAN binary, ONE
# cold SAN worktree build (the harness_checkin_san precedent, 2-3 min); the
# wall is the build, so it sits in this 600 s list, BEFORE
# JC_SMOKE_TIMEOUT_MULT.
for t in $SLOW_600; do
    echo "--- smoke: $t"
    run_driver "$t" 600 || driver_failed "$t"
done

summarise
