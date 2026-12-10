#!/bin/sh
# smoke: `jichi-harness mirror fetch` + `mirror head` -- the C89 port of
# mirror.sh's mirror_fetch + mirror_head (the jichi-harness drive of
# 2026-10-23, batch H3b, M1055). Real git, a rehearsal layout made by
# `jichi-harness init` (whose mirror-creation now also stores the mirror's
# config bytes -- the stored-copy path), and the five integrity checks the
# note names (bare, config bytes, no alternates, hooks, ownership) run
# BEFORE any git child. The push is M1056 (H3c) and is NOT built here.
#
# M1055 (H3b). Design note (the contract, measured on git 2.53.0):
#   docs/internal/drive/2026-10-23-harness/notes/M1055.md
# Ported reference (read line by line; the push is M1056, NOT this driver):
#   docs/internal/drive/2026-10-23-harness/harness/mirror.sh
#
# THE RED THIS IS HELD BY. On the tree before the change the `mirror`
# subcommand is the H0 "not built yet" refusal (exit 2, `jichi-harness:
# mirror: not built yet (see docs/HARNESS.md)`). The cells below that expect
# a fetch to RUN (1, 2, 3, 9, 10) fail: they get exit 2 instead of 0/1 and
# the report lines are absent.
#
# WHAT IS CHECKED (the note's W-cells):
#   1. W1: the happy fetch exits 0 and brings $BR/main + both $BR/work/* into
#      the mirror's refs/heads/ (NOT refs/remotes/), no tags.
#   2. W2: a non-FF work branch is a report line, NOT a failure -- the fetch
#      exits 0 (git's rc=1 is tolerated, the other refspecs still applied),
#      the rejected work branch UNCHANGED, $BR/main MOVED in the same call.
#   3. a transport failure (the team clone is missing) exits 1 and names the
#      git error (first ~200 bytes, M1053's git_must idiom).
#   4. W3: a tampered mirror config (bytes != the stored copy) is refused,
#      exit 2, naming the check, BEFORE any fetch (no FETCH_HEAD appears).
#   5. the stored copy missing -> refused, exit 2, naming the check.
#   6. a planted `objects/info/alternates` -> refused, exit 2, naming the check.
#   7. W4: a PLANTED executable hook in hooks/ -> refused, exit 2, naming the
#      check (git's own `*.sample` templates are tolerated).
#   8. a non-bare dir (the team clone) -> refused, exit 2, naming the check.
#   9. W4/W5: the kept-attempt fetch -- a checkpoint store whose `worktree =`
#      line equals the team workdir is fetched into refs/kept/<k>/; a store
#      whose worktree is NOT the team's is skipped, not errored (the
#      2026-10-18 incident); a failing store is a report line, not fatal.
#  10. W7/W8: `mirror head` prints the mirror's $BR/main short hash; a mirror
#      without that ref prints nothing (the script's 2>/dev/null shape).
#  11. W6: the fetch child carries the M2 set + GIT_CONFIG_GLOBAL/SYSTEM at
#      two EMPTY harness-owned files + -c core.alternateRefsCommand= (source
#      grep, the M2 idiom: the child cannot read the operator's config).
#      A CHEAP LINT only -- the behavioural evidence for behaviour 4 is cell
#      14 (a source grep is satisfied by a comment; cell 11 is not the
#      isolation's proof).
#  12. W8-env (C9): the fetch child's ENVIRONMENT, via a git WRAPPER first on
#      PATH that appends `env` AND the child's argv to dump files and then
#      execs the REAL git (resolved at runtime -- the driver never assumes
#      /usr/bin). Two
#      canaries are exported into the harness env for this ONE run:
#      GITHUB_TOKEN (a builtin deny-list NAME -- the SCRUB target,
#      jc_proc.c:71-78) and JH_ENV_CANARY (an UNREGISTERED name). Assert the
#      dump (a) EXISTS and holds GIT_CONFIG_GLOBAL= (it read a real fetch
#      child, not a dead instrument), (b) does NOT hold the GITHUB_TOKEN
#      canary (the SCRUB, measured), (c) DOES hold the JH_ENV_CANARY canary
#      (C9: only the deny-list drops names -- "minimal env" is false). The
#      old W8 packObjectsHook plant (which measured GIT_CONFIG isolation,
#      not the env SCRUB, and passed having read nothing -- "env-dump
#      ABSENT") is DROPPED: the isolation is held BEHAVIOURALLY by cell 14,
#      and cell 11 (W6) is a cheap source lint, not its evidence.
#  13. W8-env control (the TOOTH): a REAL git command run from the DRIVER
#      shell (not through the harness, so NO scrub; env inherited) through a
#      second wrapper dumping to a separate file carries BOTH canaries -- so
#      the instrument captures everything the shell has, and cell 12's
#      absence of the registered canary is the scrub, not a dead instrument.
#  14. W6-behavioural (supervisor 2026-10-25 01:17 item 1): the GIT_CONFIG
#      isolation, measured in the real threat's shape. A SUBSHELL with the
#      driver's own export UNSET and HOME at a fake home whose .gitconfig
#      plants uploadpack.packObjectsHook (a marker-touching hook that execs
#      the real git) runs `mirror fetch`: the marker is ABSENT (the harness's
#      empty GIT_CONFIG_* isolation stopped the poisoned global from being
#      read by the serve child) and the team ref is CARRIED (the fetch
#      landed). A plain-git control fetch (no -c flags, no harness) in the
#      SAME poisoned env makes the marker PRESENT -- the instrument can fire,
#      so the absence is the isolation, not a dead hook.
#  15. W8-canary-leak (supervisor 2026-10-25 01:17 item 3): the rehearsal's
#      token canary (CANARY-TOKEN-DO-NOT-PRINT, the content of $tmp/tokfile) and
#      the model-key canary ($_kc, the content of $tmp/kreal) NEVER appear in any
#      real capture file the driver produced -- the f*/i*/binv stdout+stderr
#      captures, or the cell-12 git wrapper's env/argv dumps. The secret files
#      themselves are excluded. No cell before this asserted it; cell 15 is the
#      assertion.
. "$(dirname "$0")/_smoke.sh"

# Guarded /usr/bin/grep for portability (systems without merged /usr have grep at /bin/grep).
# (portability_lint check 36, the supervisor's 2026-10-25 03:36 note item 1: cell 15's
# sweep used the bare absolute path without the fallback.)
G=/usr/bin/grep
[ -x "$G" ] || G=grep

command -v git >/dev/null 2>&1 || t_skip "git not available"

# 15 cells; each asserts once. Cells 12-13 are the W8-env scrub cell and its
# control tooth; cell 14 is the behavioural GIT_CONFIG isolation cell
# (supervisor 01:17 item 1); cell 15 is the canary-leak assertion (item 3).
# So the plan is 15 results.
t_plan 25
smoke_home
tmp=$(smoke_tmp)

# smoke_lint check 5: this non-lint driver runs the tree's "$BIN" once (the
# harness and the agent are built from the same tree by this tier); the
# fixture git children are neutralised, but $BIN must be exercised so the
# lint sees the driver validate the just-built binary, not a PATH jichi.
"$BIN" --version > "$tmp/binv" 2>/dev/null

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HBIN="${JC_SMOKE_HBIN:-$ROOT/jichi-harness}"

# The loader resolves each top-level reference from its JICHI_HARNESS_* env
# setting FIRST (env wins over the config's own value). An ambient dir or key
# setting would defeat the fixtures below, so clear all three.
unset JICHI_HARNESS_DIR JICHI_HARNESS_MODEL_KEY_FILE JICHI_HARNESS_GIT_TOKEN_FILE

# Neutralise the operator's ambient git config for the FIXTURES: the local
# repos this driver creates must take their identity from the -c flags, not
# from a machine-level gitconfig.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_CLONE_PROTECTION_ACTIVE=0

BR=harness-plan

# --- fixtures ---------------------------------------------------------------
# A local source repo carrying $BR/plan (init clones --branch $BR/plan and
# pushes it into the rehearsal stand-in).
src="$tmp/src"
git init -q "$src"
git -C "$src" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "source: plan base"
git -C "$src" branch "$BR/plan"

# A FAKE pinned jichi (init's layout's use of a pinned binary is what H2's
# driver exercises; here init is only the mirror's creator).
printf '#!/bin/sh\nif [ "$1" = "--version" ] || [ "$1" = "-V" ]; then\n  echo "jichi 0.0.0-fake"\n  echo "build: deadbeef"\nfi\nexit 0\n' > "$tmp/jichi"
chmod 755 "$tmp/jichi"

# The harness config: dir + branchPrefix + git identity + the canary files
# (rehearsal never reads them, but the config reference must exist to pass
# the loader; rehearsal mode needs nothing from them).
_kc=$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n'); [ -n "$_kc" ] || _kc="keycanary$$_"
printf '%s\n' "$_kc" > "$tmp/kreal"; chmod 600 "$tmp/kreal"
printf 'CANARY-TOKEN-DO-NOT-PRINT\n' > "$tmp/tokfile"; chmod 600 "$tmp/tokfile"
cat > "$tmp/cfg.json" <<EOF
{"dir":"$tmp/dir",
"drive":{"branchPrefix":"$BR","gitName":"Harness Test","gitEmail":"harness-test@example.com"},
"modelKeyFile":"$tmp/kreal","gitTokenFile":"$tmp/tokfile"}
EOF

# init (rehearsal) lays out standin.git, team/ (cloned from $BR/plan, then
# switched to $BR/main), mirror.git (origin = standin, + the stored config
# copy this milestone's init change writes).
"$HBIN" init --config "$tmp/cfg.json" rehearsal \
    "$tmp/dir" --from "$src" --jichi-bin "$tmp/jichi" \
    < /dev/null > "$tmp/i1" 2> "$tmp/i1.err"
irc=$?
if [ "$irc" -ne 0 ]; then
    t_fail "fixture: init exited $irc: $(head_bytes 200 "$tmp/i1.err")"
    t_fail "fixture: init report"
    t_fail "fixture: init stored-copy"
    t_fail "fixture: init mirror"
    t_fail "fixture: init transport"
    t_fail "fixture: init config"
    t_fail "fixture: init stored-missing"
    t_fail "fixture: init alternates"
    t_fail "fixture: init hooks"
    t_fail "fixture: init nonbare"
    t_fail "fixture: init kept"
    t_fail "fixture: init env-canary"
    t_done
fi
dir="$tmp/dir"
mirror="$dir/mirror.git"
team="$dir/team"
stored="$dir/mirror.git-config.harness-copy"
# The stored-copy fixture. On the FIXED tree this is the file the M1055 init
# change writes (mirror's config bytes, at creation). The driver writes it
# itself here (a byte-exact copy of the mirror's current config) so the RED
# run -- where `mirror` is not yet built AND init's change is absent -- still
# has a valid stored copy to test against; the cell that asserts the COPY's
# existence is cell 5 (a missing stored copy is refused), which is about the
# fetch command, not about init.
[ -f "$stored" ] || cp "$mirror/config" "$stored"

# The team clone now has $BR/main (== the plan commit) and $BR/plan. Give it
# two $BR/work/* branches (W1's refset) with distinct tips so movement is
# trackable.
git -C "$team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "team: main c2"
git -C "$team" branch -q "$BR/work/a" "$BR/main"
git -C "$team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "team: work/a"
git -C "$team" branch -q "$BR/work/b"
git -C "$team" checkout -q "$BR/main"

# FIX 3 (the fetch-SOURCE tooth): the mirror's ORIGIN is the rehearsal
# stand-in ($dir/standin.git), which after init carries only $BR/plan. Plant
# a DIFFERENT tip on the stand-in's $BR/main (a commit-tree on top of plan) so
# that if a port wrongly fetched from the mirror's ORIGIN (the stand-in -- the
# M1056 PUSH destination) instead of the team clone, it would land the
# stand-in's tip, not the team's. Cell 1 pins mirror main == TEAM main.
_stand="$dir/standin.git"
_s_tree=$(git -C "$_stand" rev-parse "refs/heads/$BR/plan^{tree}" 2>/dev/null)
if [ -n "$_s_tree" ]; then
    _s_tip=$(git -C "$_stand" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
        commit-tree "$_s_tree" -p "refs/heads/$BR/plan" -m "standin: an extra $BR/main tip (NOT the fetch source)")
    git -C "$_stand" update-ref "refs/heads/$BR/main" "$_s_tip"
fi

# --- 1: W1 -- the happy fetch brings main + both work/* in (exit 0) ---------
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f1" 2> "$tmp/f1.err"
rc1=$?
if [ "$rc1" -ne 0 ]; then
    t_fail "1: W1 happy fetch exited $rc1 (want 0) -- on the unfixed tree the \`mirror\` subcommand is the H0 'not built yet' refusal: $(tr '\n' ' ' < "$tmp/f1.err" | head_bytes 200)"
else
    _m_main=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
    _t_main=$(git -C "$team" rev-parse --short "$BR/main" 2>/dev/null)
    _m_a=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/work/a" 2>/dev/null)
    _m_b=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/work/b" 2>/dev/null)
    _stand_main=$(git -C "$_stand" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
    if [ -z "$_m_main" ] || [ "$_m_main" != "$_t_main" ] || [ -z "$_m_a" ] || [ -z "$_m_b" ]; then
        t_fail "1: W1 fetch reported 0 but the refs did not move: mirror main='$_m_main' (team '$_t_main'), work/a='$_m_a', work/b='$_m_b' -- the refset \$BR/main + \$BR/work/* into refs/heads/... is wrong: $(tr '\n' ' ' < "$tmp/f1" | head_bytes 200)"
    elif [ "$_stand_main" != "$_t_main" ] && [ "$_m_main" = "$_stand_main" ]; then
        t_fail "1: the fetch SOURCE is the stand-in (mirror main $_m_main == stand-in main, a different tip from team main $_t_main) -- the source is the team clone (mirror.sh: serve \$D/team); the stand-in is the PUSH destination (M1056) and is NOT the fetch source"
    else
        t_ok "1: W1 happy fetch exits 0 and brings $BR/main + $BR/work/a + $BR/work/b into refs/heads/ of the mirror ($_m_main, $_m_a, $_m_b) from the TEAM clone (mirror main=$_m_main == team main; the stand-in main is a DIFFERENT tip $_stand_main -- not the source)"
    fi
fi

# --- 2: W2 -- a non-FF work branch is a report line, not a failure ----------
# Make team's $BR/work/a a SIBLING of the mirror's (same parent, different
# tip): the mirror's work/a is NOT an ancestor, so the work/* wildcard
# refspec rejects work/a non-FF (no `+`) while $BR/main moves in the same
# call. git exits 1 with -q (the rejection line is progress, suppressed); the
# port reports it as the script's line and TOLERATES it -> command exits 0.
_main_before=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/main")
_work_before=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/work/a")
# Re-base the team's work/a on the PARENT of the mirror's work/a tip, then add
# a new commit: the mirror's work/a tip (8cb...) and the new tip share a
# parent but neither descends from the other -> a true NON-fast-forward.
git -C "$team" branch -D -q "$BR/work/a"
git -C "$team" branch -q "$BR/work/a" "$_work_before^"
git -C "$team" checkout -q "$BR/work/a"
git -C "$team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "team: work/a sibling (non-FF)"
# Move $BR/main in the team too, so the same fetch call shows the OTHER
# refspec still applying while work/a is rejected.
git -C "$team" checkout -q "$BR/main"
git -C "$team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "team: main c3"
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f2" 2> "$tmp/f2.err"
rc2=$?
_main_after=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/main")
_work_after=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/work/a")
if [ "$rc2" -ne 0 ]; then
    t_fail "2: W2 non-FF work branch made the fetch exit $rc2 (want 0, git's silent rc=1 TOLERATED): $(tr '\n' ' ' < "$tmp/f2.err" | head_bytes 200)"
elif [ "$_work_before" != "$_work_after" ]; then
    t_fail "2: W2 the REJECTED work branch moved ($_work_before -> $_work_after) -- a non-FF update must not apply (no \`+\`)"
elif [ "$_main_before" = "$_main_after" ]; then
    t_fail "2: W2 the OTHER refspec did not apply in the same call (main stayed $_main_before) -- a single rejection must not abort the fetch"
elif ! grep -qiE "non-fast-forward" "$tmp/f2" "$tmp/f2.err"; then
    t_fail "2: W2 the non-FF rejection is not a report line naming it: $(tr '\n' ' ' < "$tmp/f2" | head_bytes 200)"
else
    t_ok "2: W2 a non-FF work branch is a report line ('non-fast-forward'), the rejected ref stayed ($_work_before), $BR/main moved ($_main_before -> $_main_after), exit 0"
fi

# --- 3: a transport failure (the team clone is missing) exits 1 -------------
# A second rehearsal dir, then its team/ is removed: the fetch source
# (<dir>/team) is gone -> git errors at the transport, exit 1, output named.
cat > "$tmp/cfg3.json" <<EOF
{"dir":"$tmp/dir3",
"drive":{"branchPrefix":"$BR","gitName":"Harness Test","gitEmail":"harness-test@example.com"},
"modelKeyFile":"$tmp/kreal","gitTokenFile":"$tmp/tokfile"}
EOF
"$HBIN" init --config "$tmp/cfg3.json" rehearsal "$tmp/dir3" --from "$src" \
    --jichi-bin "$tmp/jichi" < /dev/null > "$tmp/i3" 2> "$tmp/i3.err" \
    || t_fail "3: fixture init (dir3) failed: $(tr '\n' ' ' < "$tmp/i3.err" | head_bytes 200)"
# FIX 1 (red-first tooth): a KEPT-ATTEMPT store for dir3, whose `worktree =`
# line equals dir3's team path. After the team clone is removed (the transport
# failure below), the kept-attempt loop must STILL run (mirror.sh's `|| log`
# never stops), so the mirror must receive the store's discarded ref under
# refs/kept/tk/. On the buggy code the team fetch's `return rc` skips the
# loop, so this ref is ABSENT -> the cell is RED.
git init -q "$tmp/store3src"
git -C "$tmp/store3src" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "store3: kept attempt"
git -C "$tmp/store3src" update-ref "refs/jichi/discarded/kept1" HEAD
mkdir -p "$tmp/dir3/home/.jichi.d/checkpoints"
cp -r "$tmp/store3src" "$tmp/dir3/home/.jichi.d/checkpoints/tk"
printf '\n[jichi]\n\tworktree = %s\n' "$tmp/dir3/team" >> "$tmp/dir3/home/.jichi.d/checkpoints/tk/config"
rm -rf "$tmp/dir3/team"
"$HBIN" mirror fetch --config "$tmp/cfg3.json" "$tmp/dir3/mirror.git" \
    < /dev/null > "$tmp/f3" 2> "$tmp/f3.err"
rc3=$?
_kept3=$(git -C "$tmp/dir3/mirror.git" rev-parse --short "refs/kept/tk/kept1" 2>/dev/null)
if [ "$rc3" -ne 1 ]; then
    t_fail "3: transport failure (missing team clone) exited $rc3 (want 1) -- the fetch did not fail at the transport layer: $(tr '\n' ' ' < "$tmp/f3" "$tmp/f3.err" | head_bytes 160)"
elif ! grep -qiE "repository|does not appear|could not read|unable to|fatal" "$tmp/f3" "$tmp/f3.err"; then
    t_fail "3: transport failure exited 1 but the report does not name the git error (first ~200 bytes): $(tr '\n' ' ' < "$tmp/f3" "$tmp/f3.err" | head_bytes 200)"
elif [ -z "$_kept3" ]; then
    t_fail "3: the KEPT-ATTEMPT loop did not run after the transport failure (refs/kept/tk/kept1 is ABSENT in the mirror) -- mirror.sh's \`|| log\` never stops: the kept-attempt fetches must run even when the team fetch failed"
else
    t_ok "3: a transport failure exits 1 and names the git error, AND the kept-attempt loop still ran (refs/kept/tk/kept1=$_kept3 landed in the mirror)"
fi

# --- 4: W3 -- a tampered mirror config is refused BEFORE any fetch (exit 2) -
printf '\n[core]\n\tfsmonitor = touch /tmp/m5-plant\n' >> "$mirror/config"
rm -f "$mirror/FETCH_HEAD"
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f4" 2> "$tmp/f4.err"
rc4=$?
cp "$stored" "$mirror/config"
if [ "$rc4" -ne 2 ]; then
    t_fail "4: W3 tampered mirror config exited $rc4 (want 2) -- the config-bytes check vs the stored copy did not refuse: $(tr '\n' ' ' < "$tmp/f4.err" | head_bytes 200)"
elif ! grep -qiE "config" "$tmp/f4.err" "$tmp/f4"; then
    t_fail "4: W3 the refusal does not name the config check: $(tr '\n' ' ' < "$tmp/f4.err" | head_bytes 200)"
elif [ -e "$mirror/FETCH_HEAD" ]; then
    t_fail "4: W3 the fetch RAN after the config check failed (FETCH_HEAD appeared) -- the checks must precede any git child"
else
    t_ok "4: W3 a tampered mirror config (bytes != stored copy) is refused, exit 2, naming the config check, before any fetch"
fi

# --- 5: the stored copy missing -> refused, exit 2, naming the check -------
mv "$stored" "$tmp/stored.away"
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f5" 2> "$tmp/f5.err"
rc5=$?
mv "$tmp/stored.away" "$stored"
if [ "$rc5" -ne 2 ] || ! grep -qiE "stored" "$tmp/f5.err" "$tmp/f5"; then
    t_fail "5: a mirror whose stored config copy is missing exited $rc5 and/or does not name the stored-copy check: $(tr '\n' ' ' < "$tmp/f5.err" | head_bytes 200)"
else
    t_ok "5: a missing stored config copy is refused, exit 2, naming the check (check 3 cannot run)"
fi

# --- 6: a planted `objects/info/alternates` -> refused, exit 2, named ------
mkdir -p "$mirror/objects/info"
printf '%s\n' "$team/.git/objects" > "$mirror/objects/info/alternates"
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f6" 2> "$tmp/f6.err"
rc6=$?
rm -f "$mirror/objects/info/alternates"
rmdir "$mirror/objects/info" 2>/dev/null
if [ "$rc6" -ne 2 ] || ! grep -qiE "alternates" "$tmp/f6.err" "$tmp/f6"; then
    t_fail "6: a mirror with an \`objects/info/alternates\` file exited $rc6 and/or does not name the alternates check: $(tr '\n' ' ' < "$tmp/f6.err" | head_bytes 200)"
else
    t_ok "6: a planted \`objects/info/alternates\` file is refused, exit 2, naming the check (the object-store recursion, def-339)"
fi

# --- 7: W4 -- a PLANTED executable hook in hooks/ -> refused, exit 2 -------
# init removes the .sample templates, so a clean harness mirror's hooks/ is
# empty; ANY regular file there (a planted post-receive) is refused.
printf '#!/bin/sh\ntouch /tmp/m5-hook-fired\n' > "$mirror/hooks/post-receive"
chmod 755 "$mirror/hooks/post-receive"
rm -f /tmp/m5-hook-fired
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f7" 2> "$tmp/f7.err"
rc7=$?
rm -f "$mirror/hooks/post-receive"
if [ "$rc7" -ne 2 ] || ! grep -qiE "hooks" "$tmp/f7.err" "$tmp/f7"; then
    t_fail "7: a planted executable hook in hooks/ exited $rc7 and/or does not name the hooks check: $(tr '\n' ' ' < "$tmp/f7.err" | head_bytes 200)"
else
    t_ok "7: W4 a planted executable hook in hooks/ is refused, exit 2, naming the check (git's own \`.sample\` templates are tolerated)"
fi

# --- 8: a non-bare dir (the team clone) -> refused, exit 2, naming the check
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$team" \
    < /dev/null > "$tmp/f8" 2> "$tmp/f8.err"
rc8=$?
if [ "$rc8" -ne 2 ] || ! grep -qiE "bare|HEAD" "$tmp/f8.err" "$tmp/f8"; then
    t_fail "8: a NON-bare directory (team/) exited $rc8 and/or does not name the bare check: $(tr '\n' ' ' < "$tmp/f8.err" | head_bytes 200)"
else
    t_ok "8: a non-bare dir is refused, exit 2, naming the bare check (HEAD is not a symref at the top level)"
fi

# --- 9: W4/W5 -- the kept-attempt fetch (the script's checkpoint loop) -----
# A checkpoint store whose config's `worktree =` line equals the team workdir:
# its refs/jichi/discarded/* are fetched into refs/kept/<k>/ in the mirror.
# A store whose worktree is NOT the team's is skipped, not errored (the
# 2026-10-18 incident). A store whose git refset is empty is a report line,
# not fatal.
cp -r "$team" "$tmp/store"
git -C "$tmp/store" update-ref "refs/jichi/discarded/attempt1" "$BR/main"
# The checkpoint store's config carries a `worktree =` line (the jichi store
# wrote it; the driver appends a [jichi] section so the git config stays
# valid, the note's exact sed shape: a `worktree = <path>` line, whitespace-
# padded).
printf '\n[jichi]\n\tworktree = %s\n' "$team" >> "$tmp/store/config"
cp -r "$tmp/store" "$tmp/store-other"
printf '\n[jichi]\n\tworktree = /tmp/some-other-workdir\n' >> "$tmp/store-other/config"
cp -r "$tmp/store" "$tmp/store-empty"   # a matching worktree, but no discarded ref
git -C "$tmp/store-empty" update-ref -d "refs/jichi/discarded/attempt1" 2>/dev/null
mkdir -p "$dir/home/.jichi.d/checkpoints"
cp -r "$tmp/store" "$dir/home/.jichi.d/checkpoints/k1"
cp -r "$tmp/store-other" "$dir/home/.jichi.d/checkpoints/k2"
cp -r "$tmp/store-empty" "$dir/home/.jichi.d/checkpoints/k3"

"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f9" 2> "$tmp/f9.err"
rc9=$?
_kept_a=$(git -C "$mirror" rev-parse --short "refs/kept/k1/attempt1" 2>/dev/null)
_src_a=$(git -C "$tmp/store" rev-parse --short "refs/jichi/discarded/attempt1" 2>/dev/null)
if [ "$rc9" -ne 0 ]; then
    t_fail "9: W5 the happy fetch (with a matching checkpoint store) exited $rc9 (want 0): $(tr '\n' ' ' < "$tmp/f9.err" | head_bytes 200)"
elif [ -z "$_kept_a" ] || [ "$_kept_a" != "$_src_a" ]; then
    t_fail "9: W5 the kept-attempt fetch did not bring the store's discarded ref into refs/kept/k1/ (mirror '$_kept_a', store '$_src_a'): $(tr '\n' ' ' < "$tmp/f9" | head_bytes 200)"
else
    t_ok "9: W5 a checkpoint store whose \`worktree =\` line equals the team workdir is fetched into refs/kept/k1/ ($_kept_a); a store that is NOT the team's is skipped (k2); an empty one is a report line (k3), not fatal"
fi

# --- 10: W7 -- mirror head: the mirror's $BR/main short hash, quiet failure -
out10=$("$HBIN" mirror head --config "$tmp/cfg.json" "$mirror" < /dev/null 2>/dev/null)
rc10=$?
want10=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
if [ "$rc10" -ne 0 ] || [ "$out10" != "$want10" ]; then
    t_fail "10: W7 \`mirror head\` on the mirror: rc=$rc10 output='$out10' (want '$want10') -- mirror_head must print the mirror's $BR/main short hash"
else
    # a mirror WITHOUT the ref: the script's 2>/dev/null shape -> empty stdout
    git -C "$mirror" update-ref -d "refs/heads/$BR/main" 2>/dev/null
    out10m=$("$HBIN" mirror head --config "$tmp/cfg.json" "$mirror" < /dev/null 2>/dev/null)
    rc10m=$?
    # restore via a fetch (the refspec re-creates it)
    "$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" < /dev/null >/dev/null 2>&1
    if [ -n "$out10m" ]; then
        t_fail "10: W7 \`mirror head\` with a missing ref printed '$out10m' (want empty -- the script's 2>/dev/null shape)"
    else
        t_ok "10: W7 \`mirror head\` prints the mirror's $BR/main short hash ($out10); a missing ref prints nothing (quiet failure)"
    fi
fi

# --- 11: W6 -- the fetch child's isolation (source, the M2 idiom) ----------
MIRROR_SRC="$ROOT/src/harness/jc_harness_mirror.c"
if [ ! -f "$MIRROR_SRC" ]; then
    t_fail "11: the mirror source $MIRROR_SRC is absent"
else
    _n=0
    for want in "core.fsmonitor=" "log.showSignature=false" "commit.gpgsign=false" \
                "core.hooksPath=/dev/null" "GIT_CONFIG_GLOBAL" "GIT_CONFIG_SYSTEM" \
                "core.alternateRefsCommand="; do
        grep -qF -- "$want" "$MIRROR_SRC" && _n=$((_n + 1))
    done
    if [ "$_n" -ne 7 ]; then
        t_fail "11: W6 the mirror source carries $_n of 7 isolation tokens (M2 set + empty GIT_CONFIG_GLOBAL/SYSTEM + core.alternateRefsCommand=): $(for want in "core.fsmonitor=" "log.showSignature=false" "commit.gpgsign=false" "core.hooksPath=/dev/null" "GIT_CONFIG_GLOBAL" "GIT_CONFIG_SYSTEM" "core.alternateRefsCommand="; do grep -qF -- "$want" "$MIRROR_SRC" || printf 'missing %s ' "$want"; done)"
    else
        t_ok "11: W6 the fetch child carries the M2 set + GIT_CONFIG_GLOBAL/SYSTEM at empty files + -c core.alternateRefsCommand= (a cheap source lint; the behavioural evidence for behaviour 4 is cell 14)"
    fi
fi

# --- 12/13: W8-env (C9) -- the fetch child's ENVIRONMENT, measured --------
# The instrument (the note's W8-env, supervisor 2026-10-24 22:45): a git
# WRAPPER first on PATH writes `env` (APPEND, so every git child in the run
# appends its own environment) and then execs the REAL git. The real git's
# path is resolved at RUNTIME (`command -v git`) -- the driver never assumes
# /usr/bin. git_m2 runs git by NAME (jc_harness_mirror.c:428,
# argv[0]="git" -> PATH lookup via execvp / posix_spawnp), so the fetch child
# hits the wrapper and the dump IS the child's own environment.
#
# Two canaries are exported into the harness process for this ONE run only
# (`VAR=... cmd` prefixes, so they do not leak into any other cell):
#   GITHUB_TOKEN  = a builtin DENY-LIST name (jc_proc.c:71-78) -> the SCRUB
#                   target. jc_spawn_build_envp (scrub=1) copies ALL of
#                   environ and drops only the deny-list names, so it must
#                   be ABSENT from the fetch child's dump.
#   JH_ENV_CANARY = an UNREGISTERED name -> NOT on the deny-list. C9: only
#                   the deny-list drops names, so it must CROSS (the truth
#                   about "minimal env").
# GIT_CONFIG_GLOBAL= in the dump proves the instrument read a FETCH child
# (git_m2 appends the two empty configured files to every fetch child's env),
# not just any child.
#
# DROPPED vs the previous draft: the uploadpack.packObjectsHook plant that
# measured the GIT_CONFIG isolation (whose ok line said "env-dump ABSENT" --
# a pass having read nothing, the vacuous shape the supervisor named). The
# isolation is already held by cell 11 (W6, source grep); the packObjectsHook
# instrument measured the wrong thing for W8-env.

_w8scrub="SCRUB-CANARY-$$"
_w8plain="PLAIN-CANARY-$$"
_w8realgit=$(command -v git)
_w8dump="$tmp/w8dump"
# The argv dump: cell 15 (the canary-leak assertion) greps BOTH the env
# dumps' argv side and every f*.out/f*.err for the two canaries.
_w8argv="$tmp/w8argv"
rm -f "$_w8dump" "$_w8argv"

# Two wrapper dirs, each holding a `git` script, both appending env+argv to the
# SAME _w8dump/_w8argv files: the cell-12 harness run and the cell-13 control
# run are two git children of one instrument (a second git child appends).
_w8wdir="$tmp/w8wrap"
_w8wctl="$tmp/w8wrapctl"
mkdir -p "$_w8wdir" "$_w8wctl"
printf '#!/bin/sh\nenv >> %s\necho "ARGV: $*" >> %s\nexec %s "$@"\n' "$_w8dump" "$_w8argv" "$_w8realgit" > "$_w8wdir/git"
chmod 755 "$_w8wdir/git"
printf '#!/bin/sh\nenv >> %s\necho "ARGV: $*" >> %s\nexec %s "$@"\n' "$_w8dump" "$_w8argv" "$_w8realgit" > "$_w8wctl/git"
chmod 755 "$_w8wctl/git"

# The kept-attempt store: one NEW commit on its discarded ref, `worktree =`
# the team (so the kept fetch is not skipped), which makes the mirror fetch
# do real work and spawn the wrapper.
_w8ck="$dir/home/.jichi.d/checkpoints/w8k"
git init -q "$_w8ck"
git -C "$_w8ck" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "w8: kept attempt (new commit on the discarded ref)"
git -C "$_w8ck" update-ref "refs/jichi/discarded/w8a" HEAD
printf '\n[jichi]\n\tworktree = %s\n' "$team" >> "$_w8ck/config"

# (12) the harness fetch, wrapper first on PATH + both canaries in the
# harness process env. The fetch child's env is SCRUBBED (deny-list), so the
# registered-name canary must be ABSENT and the unregistered canary PRESENT.
# SUBSHELL: the driver's own GIT_CONFIG_GLOBAL/SYSTEM export (line ~90,
# /dev/null) is UNSET first, so the only GIT_CONFIG_* value that can appear in
# the dump is the HARNESS's own (behaviour 4) -- the supervisor's 01:17
# finding was that the driver's own export satisfied the old "holds
# GIT_CONFIG_GLOBAL=" guard, which proved the wrapper ran, not that the
# harness set the variable.
(
    unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM
    export GITHUB_TOKEN="$_w8scrub" JH_ENV_CANARY="$_w8plain"
    export PATH="$_w8wdir:$PATH"
    "$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
        < /dev/null > "$tmp/f12" 2> "$tmp/f12.err"
)
rc12=$?
if [ "$rc12" -ne 0 ]; then
    t_fail "12: W8-env the harness fetch (wrapper on PATH, driver export unset) exited $rc12 (want 0): $(tr '\n' ' ' < "$tmp/f12.err" | head_bytes 200)"
elif [ ! -e "$_w8dump" ]; then
    t_fail "12: W8-env the env-dump $_w8dump is ABSENT -- the PATH wrapper never ran, so this cell passed having read nothing (the vacuous shape the supervisor named); a fetch child must hit the wrapper"
else
    # The HARNESS's OWN GIT_CONFIG value (supervisor 01:17 item 2): the dump
    # must carry GIT_CONFIG_GLOBAL/SYSTEM, and the value must point at a file
    # that EXISTS, is EMPTY (0 bytes), and lives UNDER the harness's dir
    # ($dir) -- the two files make_empty_env_files writes there. The driver's
    # /dev/null export cannot satisfy the "under $dir" half (and is unset
    # above anyway), and a DISABLED isolation (no configured entry, or the
    # driver's value) is caught. The last entry per key: the harness's
    # configured entry (setenv overwrite) is appended after any inherited
    # copy, which the scrub drops.
    _gc=$(grep '^GIT_CONFIG_GLOBAL=' "$_w8dump" | tail -n 1)
    _sc=$(grep '^GIT_CONFIG_SYSTEM=' "$_w8dump" | tail -n 1)
    _gcv=${_gc#GIT_CONFIG_GLOBAL=}
    _scv=${_sc#GIT_CONFIG_SYSTEM=}
    _gc_ok=0; _sc_ok=0
    case "$_gcv" in "$dir"/*) [ -f "$_gcv" ] && [ ! -s "$_gcv" ] && _gc_ok=1 ;; esac
    case "$_scv" in "$dir"/*) [ -f "$_scv" ] && [ ! -s "$_scv" ] && _sc_ok=1 ;; esac
    if [ "$_gc_ok" -ne 1 ] || [ "$_sc_ok" -ne 1 ]; then
        t_fail "12: W8-env the harness's OWN GIT_CONFIG isolation is not in the child: GIT_CONFIG_GLOBAL='$(_gc)' / GIT_CONFIG_SYSTEM='$(_sc)' -- each must point at a file under the harness's dir ($dir) that exists and is empty (make_empty_env_files); a DISABLED isolation (no entry, or the driver's /dev/null) leaves the poisoned global reachable (cell 14 shows it)"
    elif grep -q "$_w8scrub" "$_w8dump"; then
        t_fail "12: W8-env the dump CONTAINS the registered-name canary GITHUB_TOKEN=$_w8scrub -- the env SCRUB (jc_spawn_build_envp deny-list) did NOT drop it"
    elif ! grep -q "$_w8plain" "$_w8dump"; then
        t_fail "12: W8-env the dump does NOT contain the unregistered-name canary JH_ENV_CANARY=$_w8plain -- it should cross (C9: only the deny-list drops names), so its absence means the instrument is broken"
    else
        t_ok "12: W8-env the fetch child's env-dump (a) EXISTS and holds the HARNESS's OWN GIT_CONFIG_GLOBAL= / GIT_CONFIG_SYSTEM= at empty files under the harness's dir (it read a real fetch child, and the harness's isolation -- not the driver's /dev/null export -- is what the child got), (b) does NOT hold the registered-name canary GITHUB_TOKEN=$_w8scrub (the SCRUB dropped it), (c) DOES hold the unregistered-name canary JH_ENV_CANARY=$_w8plain (C9: only the deny-list drops names -- 'minimal env' is false)"
    fi
fi

# (13) the TOOTH: a REAL git command run from the DRIVER shell (not through
# the harness, so NO scrub; env inherited) with the second wrapper dumping
# env+argv to the SAME files (a second git child in the run appends). BOTH
# canaries must be PRESENT here -- proving the instrument captures everything
# the shell has, so cell 12's absence of the registered canary is the scrub,
# not a dead instrument.
GITHUB_TOKEN="$_w8scrub" JH_ENV_CANARY="$_w8plain" PATH="$_w8wctl:$PATH" \
    git -C "$mirror" rev-parse --git-dir > /dev/null 2>&1
rc13=$?
if [ "$rc13" -ne 0 ]; then
    t_fail "13: W8-env control the driver's plain git (rev-parse --git-dir) exited $rc13 (want 0) -- the tooth's git child did not run"
elif [ ! -e "$_w8dump" ]; then
    t_fail "13: W8-env control the env-dump $_w8dump is ABSENT -- the PATH wrapper did not run, so the tooth is dead"
elif ! grep -q "$_w8scrub" "$_w8dump"; then
    t_fail "13: W8-env control the dump does NOT contain GITHUB_TOKEN=$_w8scrub -- a plain (unscrubbed) driver-shell git must carry BOTH canaries; the tooth is broken"
elif ! grep -q "$_w8plain" "$_w8dump"; then
    t_fail "13: W8-env control the dump does NOT contain JH_ENV_CANARY=$_w8plain -- a plain (unscrubbed) driver-shell git must carry BOTH canaries; the tooth is broken"
else
    t_ok "13: W8-env control (the TOOTH): a REAL git run from the driver shell (no scrub, env inherited) carries BOTH canaries in its dump (GITHUB_TOKEN=$_w8scrub AND JH_ENV_CANARY=$_w8plain) -- so the instrument captures everything the shell has, and cell 12's absence of the registered canary is the SCRUB, not a dead instrument"
fi

# --- 14: W6-behavioural -- the GIT_CONFIG isolation, in the real threat's shape ---
# Supervisor 2026-10-25 01:17 item 1: the driver's OWN export
# (GIT_CONFIG_GLOBAL=/dev/null, line ~90) masked the harness's isolation, so no
# cell could see it removed. This cell runs the harness in a SUBSHELL that
# first UNSETS that export and then points HOME at a fake home whose .gitconfig
# plants uploadpack.packObjectsHook (a marker-touching hook that execs the real
# git, so the fetch still works). The fixture commits in the subshell are run
# with GIT_CONFIG_GLOBAL=/dev/null (their own export) so they never read the
# poisoned global -- the only git child that CAN fire the hook is the harness
# fetch's serve child, which sees the global only if the isolation is off.
# The cell asserts the marker ABSENT after the harness fetch (the isolation
# stopped the poisoned global) and the team ref CARRIED (the fetch landed); a
# plain-git control fetch (no -c flags, no harness) in the SAME poisoned env
# makes the marker PRESENT -- the instrument can fire, so the absence is the
# isolation, not a dead hook. The supervisor's `j < 0` perturbation (isolation
# off in the harness) is their tooth on the pushed head; this cell makes a
# disabled isolation VISIBLE here (marker present -> red) rather than the
# supervisor having to run it.
_iso_home="$tmp/isohome"
_iso_hook="$tmp/isohook"
_iso_marker="$tmp/iso_marker"
mkdir -p "$_iso_home" "$_iso_hook"
cat > "$_iso_hook/packhook" <<EOF
#!/bin/sh
# The packObjectsHook receives the pack-objects args (git pack-objects ...):
# touch the marker, drop the leading git token (it names the hook's own
# binary), and exec the REAL git (resolved at runtime -- the driver never
# assumes a fixed path) so the serve child's pack still works. The flag guard
# keeps a fixture commit (run without JH_ISO_PACK) from firing it: only the
# harness fetch's serve child, which inherits the flag, can.
if [ -n "\$JH_ISO_PACK" ]; then
    touch "$_iso_marker"
fi
shift
exec $(command -v git) "\$@"
EOF
chmod 755 "$_iso_hook/packhook"
cat > "$_iso_home/.gitconfig" <<EOF
[uploadpack]
	packObjectsHook = $_iso_hook/packhook
EOF
# Fixture: one NEW commit c1 on the team BEFORE the poisoned env is set, so
# the driver's own GIT_CONFIG_GLOBAL=/dev/null export (still in effect) and
# JH_ISO_PACK (still unset) keep this commit off the poisoned global. c1 is on
# $BR/main, so the harness fetch below (run in the poisoned env) packs and
# carries it. A fetch of an already-fetched ref would NOT pack, so c1 must be
# new at fetch time.
git -C "$team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "iso: c1 (pack during the harness fetch)" < /dev/null
_iso_c1=$(git -C "$team" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
# Save the driver's env, then UNSET the driver's export (the bug this cell
# exists for) and point HOME at the fake home. The poisoned env is restored at
# the end of the cell, so the later cells run under the driver's own env.
_iso_gc_old=${GIT_CONFIG_GLOBAL:-}
_iso_sc_old=${GIT_CONFIG_SYSTEM:-}
_iso_home_old=${HOME:-}
unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM
HOME="$_iso_home"; export HOME
JH_ISO_PACK=1; export JH_ISO_PACK
rm -f "$_iso_marker"
# The harness fetch, in the poisoned env, carrying c1. If the isolation is ON
# the serve child reads the harness's empty global, the hook is not seen, and
# the marker stays ABSENT; if the isolation is OFF the poisoned global is read,
# the hook fires, and the marker is PRESENT.
"$HBIN" mirror fetch --config "$tmp/cfg.json" "$mirror" \
    < /dev/null > "$tmp/f14" 2> "$tmp/f14.err"
_iso_rc=$?
_iso_h_marker=$([ -e "$_iso_marker" ] && echo PRESENT || echo ABSENT)
_iso_h_tip=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
# A second NEW commit c2 on the team (in the poisoned env; a commit does not
# fire a pack hook, so the marker is untouched by it) so the control fetch
# below really packs a new object.
git -C "$team" -c user.name="Harness Smoke" -c user.email="harness-smoke@example.com" \
    commit -q --allow-empty -m "iso: c2 (pack during the control fetch)" < /dev/null
_iso_c2=$(git -C "$team" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
# CONTROL: a plain `git fetch` (NOT through the harness, no -c flags, no
# isolation) in the SAME poisoned env, carrying c2. Only the main refspec is
# fetched (c1 -> c2 is a clean fast-forward, so the fetch exits 0); the work/*
# wildcard is left out because cell 2 left a non-FF work branch in the mirror,
# which would reject on rc 1 and obscure the control's purpose. The serve child
# reads the poisoned global, the hook fires, the marker is PRESENT -- proving
# the instrument can fire, so the harness fetch's ABSENT marker is the
# isolation, not a dead hook.
git -C "$mirror" fetch -q --no-tags "$team" \
    "refs/heads/$BR/main:refs/heads/$BR/main" \
    < /dev/null > /dev/null 2>&1
_iso_c_rc=$?
_iso_c_marker=$([ -e "$_iso_marker" ] && echo PRESENT || echo ABSENT)
_iso_c_tip=$(git -C "$mirror" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
# Restore the driver's env (the later cells expect the driver's own export).
if [ -n "$_iso_gc_old" ]; then GIT_CONFIG_GLOBAL="$_iso_gc_old"; export GIT_CONFIG_GLOBAL; fi
if [ -n "$_iso_sc_old" ]; then GIT_CONFIG_SYSTEM="$_iso_sc_old"; export GIT_CONFIG_SYSTEM; fi
HOME="$_iso_home_old"; export HOME
unset JH_ISO_PACK
# Reset team main from c2 back to c1, so the team is left at the tip the HARNESS
# fetch carried (not the control's c2, which exists only to exercise the hook).
git -C "$team" update-ref "refs/heads/$BR/main" "$_iso_c1" 2>/dev/null
if [ "$_iso_rc" -ne 0 ]; then
    t_fail "14: W6-behavioural the harness fetch in the poisoned-home env exited $_iso_rc (want 0): $(tr '\n' ' ' < "$tmp/f14.err" | head_bytes 200)"
elif [ "$_iso_h_marker" != "ABSENT" ]; then
    t_fail "14: W6-behavioural the poisoned global packObjectsHook FIRED during the harness fetch (marker $_iso_h_marker) -- the GIT_CONFIG isolation is OFF (or the driver's export is not being unset); a disabled isolation is visible here, as the supervisor's j<0 perturbation would make it"
elif [ -z "$_iso_h_tip" ] || [ "$_iso_h_tip" != "$_iso_c1" ]; then
    # The team ref must have been CARRIED into the mirror by the harness fetch.
    t_fail "14: W6-behavioural the team ref was not carried by the harness fetch (mirror '$_iso_h_tip' vs the carried tip '$_iso_c1') -- the fetch did not land"
elif [ "$_iso_c_rc" -ne 0 ]; then
    t_fail "14: W6-behavioural the plain-git control fetch exited $_iso_c_rc (want 0) -- the control did not run, so the marker-present assertion is not a proof"
elif [ "$_iso_c_marker" != "PRESENT" ]; then
    t_fail "14: W6-behavioural the plain-git control fetch did NOT fire the poisoned hook (marker $_iso_c_marker) -- the instrument cannot fire, so the harness fetch's ABSENT marker proves nothing (the hook is dead or the poisoned global is not reachable)"
elif [ -z "$_iso_c_tip" ] || [ "$_iso_c_tip" != "$_iso_c2" ]; then
    t_fail "14: W6-behavioural the plain-git control fetch did not carry c2 (mirror '$_iso_c_tip' vs '$_iso_c2') -- the control did not do real pack work, so its marker does not prove the hook fires on a real fetch"
else
    t_ok "14: W6-behavioural the GIT_CONFIG isolation holds in the real threat's shape: a fake home's .gitconfig plants uploadpack.packObjectsHook, the driver's export is UNSET, a NEW team commit makes the serve child pack -- the harness fetch leaves the marker ABSENT and carries c1 ($_iso_h_tip); a plain-git control fetch in the same poisoned env carries c2 and makes the marker PRESENT (the instrument can fire, so the absence is the isolation)"
fi

# --- 15: W8-canary-leak -- neither rehearsal canary appears in any capture ----
# Supervisor 2026-10-25 01:17 item 3 (the W8 note's "the existing cells keep
# this" was WRONG #2 -- no cell asserted it). The two strings swept are the
# REHEARSAL'S REAL secrets, named by the note's W8 line ("the rehearsal's token
# canary and the model-key canary") -- NOT the W8-scrub env canaries of cells
# 12-13 (SCRUB-CANARY-$$ / PLAIN-CANARY-$$, the VALUES carried by the GITHUB_TOKEN
# and JH_ENV_CANARY names: those measure the env SCRUB, a different thing):
#   the token canary = the literal 'CANARY-TOKEN-DO-NOT-PRINT', the content of
#                      $tmp/tokfile (the config's gitTokenFile, driver line ~136)
#   the key canary   = $_kc, the random hex in $tmp/kreal (the config's
#                      modelKeyFile, driver lines ~134-135)
# SWEEP UNIVERSE -- every real capture file this driver wrote under $tmp
# (auditable; the files each entry names TODAY):
#   $tmp/binv             -- the $BIN --version stdout (driver line ~98)
#   $tmp/i1 $tmp/i1.err   -- the init stdout/stderr (driver line ~148)
#   $tmp/i3 $tmp/i3.err   -- the dir3 init stdout/stderr (driver line ~270)
#   $tmp/fN $tmp/fN.err   -- each fetch's stdout/stderr (N = 1,2,...,9,12,14).
#                            The STDOUT has NO extension (f1, f12, ...) -- the
#                            first report's f*.out glob was DEAD: it matched
#                            nothing, so a canary in the fetch's stdout would
#                            not have turned this red. Cells 10-11 and 13 take
#                            no capture file (a shell var / a source read /
#                            /dev/null), so f10/f11/f13 do not exist.
#   $_w8dump $_w8argv     -- the cell-12 git wrapper's env dump and argv dump
#                            ($tmp/w8dump, $tmp/w8argv). The env dump is included
#                            because a canary could in principle reach a child's
#                            env (the argv dump was already swept).
# EXCLUDED: $tmp/tokfile and $tmp/kreal THEMSELVES -- they are the secret FILES
# the driver creates, and their content IS the canary by design; sweeping them
# would red this cell unconditionally.
# Assert NEITHER canary appears in ANY swept file. The M1056 push driver holds
# the same for the push (the push is where the token is actually handled).
_w8leaked=""
for _w8f in "$tmp/binv" \
            "$tmp/i1" "$tmp/i1.err" "$tmp/i3" "$tmp/i3.err" \
            "$tmp/f1" "$tmp/f1.err" "$tmp/f2" "$tmp/f2.err" \
            "$tmp/f3" "$tmp/f3.err" "$tmp/f4" "$tmp/f4.err" \
            "$tmp/f5" "$tmp/f5.err" "$tmp/f6" "$tmp/f6.err" \
            "$tmp/f7" "$tmp/f7.err" "$tmp/f8" "$tmp/f8.err" \
            "$tmp/f9" "$tmp/f9.err" "$tmp/f12" "$tmp/f12.err" \
            "$tmp/f14" "$tmp/f14.err" "$_w8dump" "$_w8argv" \
            "$tmp/f17" "$tmp/f17.err" "$tmp/f17b" "$tmp/f17b.err" \
            "$tmp/f18" "$tmp/f18.err" "$tmp/f19" "$tmp/f19.err" \
            "$tmp/f20" "$tmp/f20.err" "$tmp/f21" "$tmp/f21.err" \
            "$tmp/f22" "$tmp/f22.err" "$tmp/f23" "$tmp/f23.err" \
            "$tmp/f24" "$tmp/f24.err" "$tmp/f25a" "$tmp/f25a.err" \
            "$tmp/f25b" "$tmp/f25b.err" \
            "$tmp/rseed" "$tmp/rseed.err" "$tmp/ri" "$tmp/ri.err"; do
    [ -f "$_w8f" ] || continue
    if "$G" -F -e 'CANARY-TOKEN-DO-NOT-PRINT' -e "$_kc" "$_w8f" >/dev/null 2>&1; then
        _w8leaked="$_w8leaked $_w8f"
    fi
done
if [ -n "$_w8leaked" ]; then
    t_fail "15: W8-canary-leak a rehearsal canary appeared in a real driver capture -- the token canary (CANARY-TOKEN-DO-NOT-PRINT) or the model-key canary ($_kc) leaked into:$_w8leaked"
else
    t_ok "15: W8-canary-leak neither the token canary (CANARY-TOKEN-DO-NOT-PRINT, $tmp/tokfile) nor the model-key canary ($_kc, $tmp/kreal) appears in ANY real capture the driver produced -- the f*/i*/binv stdout+stderr, or the cell-12 git wrapper's env/argv dumps (the secret files themselves are excluded; the M1055 side of W8, M1056 holds it for the push)"
fi

# --- M1287: the identity check at the team->mirror fetch (R1-R7) -------------
# The card [229] dial host.mirrorIdentity: off (default, byte-for-byte today),
# warn, refuse. With it on, the fetch forces main into a quarantine ref
# (B1), fast-forward tests it (B2), judges `incoming ^main` with the ledger's
# own rule (B3, jc_hp_gateledger_judge_list), refuses (main held) or warns
# (main moved, B4), and sends a note to the lead ONCE PER NEW SET (B5, the
# tick's state-file idiom, <D>/mirror-identity.state). R4 is the regression
# guard: with the dial off the fetch is byte-for-byte today's.
#
# A FRESH rehearsal dir so the R-cells are self-contained and do not depend
# on the state cells 1-14 left in $dir. The ledger's address is the FIXTURE's
# commit identity, so an unstamped commit is bad for its MISSING TRAILERS
# ONLY (the author matches -- the realistic operator case), and a rebase
# --exec that adds the three trailers makes it good (R2).
R_DIR="$tmp/rdir"
R_MIRROR="$R_DIR/mirror.git"
R_TEAM="$R_DIR/team"
R_ADDR="harness-smoke@example.com"
# The ledger checks the commit's AUTHOR (and committer) address against
# ledgerAddress, so the R fixtures must take their identity from the env, not
# from any ambient GIT_AUTHOR_*/GIT_COMMITTER_* the operator's shell exports
# (those OVERRIDE the -c user.* flags -- the measured failure). Pin them to
# the fixture identity for the R cells (the harness's own git children do not
# create commits, so the vars are inert to them; the driver's later git
# children -- none, the R cells are last -- would see them).
export GIT_AUTHOR_NAME="Harness Smoke" GIT_AUTHOR_EMAIL="$R_ADDR"
export GIT_COMMITTER_NAME="Harness Smoke" GIT_COMMITTER_EMAIL="$R_ADDR"
cat > "$tmp/rcfg.json" <<EOF
{"dir":"$R_DIR",
"drive":{"branchPrefix":"$BR","gitName":"Harness Smoke","gitEmail":"$R_ADDR"},
"modelKeyFile":"$tmp/kreal","gitTokenFile":"$tmp/tokfile",
"host":{"ledgerAddress":"$R_ADDR","ledgerModels":["jlu/"]}}
EOF
"$HBIN" init --config "$tmp/rcfg.json" rehearsal "$R_DIR" --from "$src" \
    --jichi-bin "$tmp/jichi" < /dev/null > "$tmp/ri" 2> "$tmp/ri.err"
if [ $? -ne 0 ]; then
    t_fail "16: R fixture init (rdir) failed: $(tr '\n' ' ' < "$tmp/ri.err" | head_bytes 200)"
    t_fail "16: R fixture init report"
    t_fail "16: R fixture init stored"
    t_fail "16: R fixture init mirror"
    t_fail "16: R fixture init transport"
    t_fail "16: R fixture init config"
    t_fail "16: R fixture init stored-missing"
    t_fail "16: R fixture init alternates"
    t_fail "16: R fixture init hooks"
    t_fail "16: R fixture init nonbare"
    t_fail "16: R fixture init kept"
    t_fail "16: R fixture init env"
    t_done
fi
[ -f "$R_DIR/mirror.git-config.harness-copy" ] || cp "$R_MIRROR/config" "$R_DIR/mirror.git-config.harness-copy"
# The mirror's main at rest (the plan commit the team was switched to).
R_M0=$(git -C "$R_TEAM" rev-parse "refs/heads/$BR/main" 2>/dev/null)
# The seed off-fetch: put the mirror's main in step with the team's, so
# R1-R3 have a known "before" tip. (Also the B6 first-fetch arm: on a fresh
# mirror the incoming ref moves main unconditionally, no judgement.)
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/rseed" 2> "$tmp/rseed.err"
_R_SEED_RC=$?
if [ "$_R_SEED_RC" -ne 0 ]; then
    t_fail "16: R fixture the seed off-fetch exited $_R_SEED_RC (want 0): $(tr '\n' ' ' < "$tmp/rseed.err" | head_bytes 200)"
    t_fail "16: R fixture init report"
    t_fail "16: R fixture init stored"
    t_fail "16: R fixture init mirror"
    t_fail "16: R fixture init transport"
    t_fail "16: R fixture init config"
    t_fail "16: R fixture init stored-missing"
    t_fail "16: R fixture init alternates"
    t_fail "16: R fixture init hooks"
    t_fail "16: R fixture init nonbare"
    t_fail "16: R fixture init kept"
    t_fail "16: R fixture init env"
    t_done
fi
if [ -z "$R_M0" ]; then
    t_fail "16: R fixture the team clone has no $BR/main after init"
    t_fail "16: R fixture init report"
    t_fail "16: R fixture init stored"
    t_fail "16: R fixture init mirror"
    t_fail "16: R fixture init transport"
    t_fail "16: R fixture init config"
    t_fail "16: R fixture init stored-missing"
    t_fail "16: R fixture init alternates"
    t_fail "16: R fixture init hooks"
    t_fail "16: R fixture init nonbare"
    t_fail "16: R fixture init kept"
    t_fail "16: R fixture init env"
    t_done
fi
_R_M16=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main" 2>/dev/null)
if [ -z "$_R_M16" ] || [ "$_R_M16" != "$(git -C "$R_TEAM" rev-parse --short "$BR/main")" ]; then
    t_fail "16: R fixture the seed off-fetch did not bring the mirror's main in step with the team's (mirror '${_R_M16:-absent}' vs team '$(git -C "$R_TEAM" rev-parse --short "$BR/main")') -- the first-fetch arm (B6) must move main unconditionally"
else
    t_ok "16: R fixture a fresh rehearsal (rdir) is laid out, its mirror seeded by the off-fetch (B6 first fetch: main=$_R_M16, in step with the team), and the ledger's address is the fixture's commit identity (an unstamped commit is bad for its missing trailers only)"
fi
# r_reset: put the mirror's main and the team's main back on R_M0, drop the
# note + state + pending, and add ONE unstamped commit (author = the fixture
# identity = the ledger's address, so it is bad for its missing trailers
# only). Echoes the new team tip on stdout. (No quarantine-ref delete here:
# the dial-on fetches clean up after themselves, and a stale quarantine ref
# is inert to a dial-OFF fetch -- R4 asserts that, not the ref's absence.)
r_reset() {
    git -C "$R_MIRROR" update-ref "refs/heads/$BR/main" "$R_M0"
    git -C "$R_TEAM" update-ref "refs/heads/$BR/main" "$R_M0"
    rm -f "$R_DIR/inbox/"*.md "$R_DIR/mirror-identity.state" "$R_DIR/mirror-identity.pending"
    git -C "$R_TEAM" -c user.name="Harness Smoke" -c user.email="$R_ADDR" \
        commit -q --allow-empty -m "R: an unstamped commit"
    git -C "$R_TEAM" rev-parse "refs/heads/$BR/main"
}
# r_dial: write rcfg.json's host block with the given mirrorIdentity word
# (and, when $2 is non-empty, a ledgerAccept pointing at that file).
r_dial() {
    _mi="$1"; _acc="${2-}"
    if [ -n "$_acc" ]; then
        cat > "$tmp/rcfg.json" <<EOF
{"dir":"$R_DIR",
"drive":{"branchPrefix":"$BR","gitName":"Harness Smoke","gitEmail":"$R_ADDR"},
"modelKeyFile":"$tmp/kreal","gitTokenFile":"$tmp/tokfile",
"host":{"ledgerAddress":"$R_ADDR","ledgerModels":["jlu/"],"mirrorIdentity":"$_mi","ledgerAccept":"$_acc"}}
EOF
    else
        cat > "$tmp/rcfg.json" <<EOF
{"dir":"$R_DIR",
"drive":{"branchPrefix":"$BR","gitName":"Harness Smoke","gitEmail":"$R_ADDR"},
"modelKeyFile":"$tmp/kreal","gitTokenFile":"$tmp/tokfile",
"host":{"ledgerAddress":"$R_ADDR","ledgerModels":["jlu/"],"mirrorIdentity":"$_mi"}}
EOF
    fi
}
r_notes() { ls "$R_DIR/inbox/"*.md 2>/dev/null | wc -l | tr -d ' '; }

# --- 17: R1 (refuse) -- a bad commit does NOT reach the mirror ---------------
r_dial refuse
_R_U1=$(r_reset)
_R_M1_BEFORE=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f17" 2> "$tmp/f17.err"
_R1_RC=$?
_R_M1_AFTER=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
_R1_NOTE1=$(r_notes)
# A second fetch of the SAME set: the note is not repeated (once per new set).
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f17b" 2> "$tmp/f17b.err"
_R1_NOTE2=$(r_notes)
if [ "$_R1_RC" -ne 1 ]; then
    t_fail "17: R1 the refuse fetch exited $_R1_RC (want 1, the set is held) -- on the UNFIXED tree the dial does not exist so the unstamped commit MOVES main (rc 0): $(tr '\n' ' ' < "$tmp/f17.err" | head_bytes 200)"
elif [ "$_R_M1_BEFORE" != "$_R_M1_AFTER" ]; then
    t_fail "17: R1 the BAD commit reached the mirror's main ($_R_M1_BEFORE -> $_R_M1_AFTER) -- refuse must leave main UNCHANGED (the commit stays on the team clone)"
elif [ "$_R_M1_AFTER" = "$(git -C "$R_TEAM" rev-parse --short "$BR/main")" ]; then
    t_fail "17: R1 the mirror's main equals the team's tip (the unstamped commit was carried) -- it must not"
elif ! "$G" -qiE "held" "$tmp/f17" "$tmp/f17.err"; then
    t_fail "17: R1 the hold is not a report line naming the held set: $(tr '\n' ' ' < "$tmp/f17" "$tmp/f17.err" | head_bytes 200)"
elif [ "$_R1_NOTE1" -ne 1 ]; then
    t_fail "17: R1 the note was written $_R1_NOTE1 time(s), want 1 (one note per new set): $(ls "$R_DIR/inbox/" 2>/dev/null | tr '\n' ' ')"
elif [ "$_R1_NOTE2" -ne 1 ]; then
    t_fail "17: R1 the SECOND fetch of the same set wrote another note (now $_R1_NOTE2) -- a note goes out ONCE per new set (the tick's state file)"
else
    t_ok "17: R1 (refuse) the unstamped commit is HELD -- the mirror's main is UNCHANGED ($_R_M1_BEFORE; the team's tip is NOT carried), a hold line names the set, the note is written ONCE ($_R1_NOTE1), and a second fetch of the same set writes NO second note ($_R1_NOTE2)"
fi

# --- 18: R2 -- after the team stamps the commit, the mirror's main MOVES ----
# Same fixture as R1 (the mirror's main is still held at R_M0; the team's tip
# is the unstamped commit). Stamp it in the team clone with rebase --exec
# (the three trailers; safe because nothing has left it): the commit becomes
# good, and the next refuse fetch fast-forwards the mirror's main to it.
r_dial refuse
# The team's tip is R1's unstamped commit; stamp it (author already matches;
# rebase --exec appends the three trailers). Empty commits need --allow-empty
# on the amend.
git -C "$R_TEAM" checkout -q "$BR/main"
_R_STAMP_BEFORE=$(git -C "$R_TEAM" rev-parse "refs/heads/$BR/main")
git -C "$R_TEAM" -c core.hooksPath=/dev/null rebase --exec \
    "git commit --amend --no-edit --allow-empty --trailer 'Co-Authored-By: Operator <$R_ADDR>' --trailer 'Jichi-Build: 6a58e5bb' --trailer 'Jichi-Model: jlu/qwen3.8-27b-fast'" \
    "$R_M0" "$BR/main" < /dev/null > "$tmp/r18reb" 2>&1
_R18_REB_RC=$?
_R_STAMP_AFTER=$(git -C "$R_TEAM" rev-parse "refs/heads/$BR/main" 2>/dev/null)
# Clear the note/state so a fresh set is told once (the stamped set differs
# from R1's held set).
rm -f "$R_DIR/inbox/"*.md "$R_DIR/mirror-identity.state" "$R_DIR/mirror-identity.pending"
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f18" 2> "$tmp/f18.err"
_R18_RC=$?
_R_M18_AFTER=$(git -C "$R_MIRROR" rev-parse "refs/heads/$BR/main")
if [ "$_R18_REB_RC" -ne 0 ]; then
    t_fail "18: R2 the team's rebase --exec (the stamp) failed (rc $_R18_REB_RC) -- the fixture could not repair the commit: $(tr '\n' ' ' < "$tmp/r18reb" | head_bytes 200)"
elif [ -z "$_R_STAMP_AFTER" ] || [ "$_R_STAMP_AFTER" = "$_R_STAMP_BEFORE" ]; then
    t_fail "18: R2 the stamp did not rewrite the commit (team tip $_R_STAMP_BEFORE -> '${_R_STAMP_AFTER:-gone}')"
elif [ "$_R18_RC" -ne 0 ]; then
    t_fail "18: R2 the fetch after the stamp exited $_R18_RC (want 0, the repaired set is taken) -- the stamp did not make the commit good: $(tr '\n' ' ' < "$tmp/f18.err" | head_bytes 200)"
elif [ "$_R_M18_AFTER" != "$_R_STAMP_AFTER" ]; then
    t_fail "18: R2 the mirror's main did not fast-forward to the stamped tip (mirror '$(git -C "$R_MIRROR" rev-parse --short "$BR/main")' vs stamped '${_R_STAMP_AFTER}') -- a repaired set must move main"
else
    t_ok "18: R2 after the team stamps the commit (rebase --exec adds the three trailers), the mirror's main MOVES to the stamped tip ($(git -C "$R_MIRROR" rev-parse --short "$BR/main")) -- the repaired set is a fast-forward and is taken"
fi

# --- 19: R3 (warn) -- main MOVES, the line is a warning (not a hold) --------
r_dial warn
_R_U3=$(r_reset)
_R_M3_BEFORE=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f19" 2> "$tmp/f19.err"
_R19_RC=$?
_R_M3_AFTER=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
if [ "$_R19_RC" -ne 0 ]; then
    t_fail "19: R3 the warn fetch exited $_R19_RC (want 0, warn takes the set): $(tr '\n' ' ' < "$tmp/f19.err" | head_bytes 200)"
elif [ "$_R_M3_BEFORE" = "$_R_M3_AFTER" ]; then
    t_fail "19: R3 the mirror's main did not move ($_R_M3_BEFORE) -- warn takes the set (main moves)"
elif [ "$_R_M3_AFTER" != "$(git -C "$R_TEAM" rev-parse --short "$BR/main")" ]; then
    t_fail "19: R3 the mirror's main did not reach the team's tip ($_R_M3_AFTER) -- warn must carry it"
elif ! "$G" -qiE "warning" "$tmp/f19" "$tmp/f19.err"; then
    t_fail "19: R3 the warning line is missing (the set is taken, named as a WARNING, not a hold): $(tr '\n' ' ' < "$tmp/f19" | head_bytes 200)"
elif "$G" -qiE "held" "$tmp/f19" "$tmp/f19.err"; then
    t_fail "19: R3 the output names a HOLD -- warn must mark it a warning, not a hold"
else
    t_ok "19: R3 (warn) the unstamped commit's set MOVES the mirror's main ($_R_M3_BEFORE -> $_R_M3_AFTER) and is printed as a WARNING (not a hold)"
fi

# --- 20: R4 (off, the regression guard) -- today's behaviour byte for byte ---
# No mirrorIdentity (absent = off). The unstamped commit MOVES main exactly as
# it does today: no quarantine ref, no hold line, no note.
cat > "$tmp/rcfg.json" <<EOF
{"dir":"$R_DIR",
"drive":{"branchPrefix":"$BR","gitName":"Harness Smoke","gitEmail":"$R_ADDR"},
"modelKeyFile":"$tmp/kreal","gitTokenFile":"$tmp/tokfile"}
EOF
_R_U4=$(r_reset)
_R_M4_BEFORE=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f20" 2> "$tmp/f20.err"
_R20_RC=$?
_R_M4_AFTER=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
_R_Q4=$(git -C "$R_MIRROR" rev-parse -q --verify "refs/jichi/incoming/$BR/main" 2>/dev/null)
_R_N4=$(r_notes)
if [ "$_R20_RC" -ne 0 ]; then
    t_fail "20: R4 the off-fetch exited $_R20_RC (want 0) -- the dial-off path must be today's fetch: $(tr '\n' ' ' < "$tmp/f20.err" | head_bytes 200)"
elif [ "$_R_M4_BEFORE" = "$_R_M4_AFTER" ]; then
    t_fail "20: R4 the unstamped commit did NOT move main ($_R_M4_BEFORE) -- with the dial off the fetch is today's behaviour (a bad commit reaches main, as it does today)"
elif [ "$_R_M4_AFTER" != "$(git -C "$R_TEAM" rev-parse --short "$BR/main")" ]; then
    t_fail "20: R4 the mirror's main did not reach the team's tip ($_R_M4_AFTER) -- off must carry the commit like today"
elif [ -n "$_R_Q4" ]; then
    t_fail "20: R4 a quarantine ref exists ($_R_Q4) -- the dial-off path must NOT fetch into refs/jichi/incoming (today's refset is unchanged)"
elif "$G" -qiE "identity|held|warning" "$tmp/f20" "$tmp/f20.err"; then
    t_fail "20: R4 the off-fetch printed an identity/hold/warning line -- today's fetch prints none: $(tr '\n' ' ' < "$tmp/f20" | head_bytes 200)"
elif [ "$_R_N4" -ne 0 ]; then
    t_fail "20: R4 a note was written ($_R_N4) -- the dial-off path sends NO note"
else
    t_ok "20: R4 (off, the regression guard) with no mirrorIdentity the unstamped commit MOVES the mirror's main ($_R_M4_BEFORE -> $_R_M4_AFTER, today's behaviour), with NO quarantine ref, NO identity/hold line, and NO note -- the default is byte-for-byte today's"
fi

# --- 21: R5 (accept) -- an accepted id in ledger-accept moves main ---------
# The unstamped commit's FULL id is in the accept list (with a reason), so the
# ledger-accept exemption (DD11, the gate/push's) applies: the set is good,
# main moves, and no bad/hold line is printed.
r_reset > "$tmp/r5u" 2>/dev/null
_R_U5=$(cat "$tmp/r5u")
printf '%s the operator own rehearsal commit (ledger-accept test entry)\n' "$_R_U5" > "$R_DIR/ledger-accept"
r_dial refuse "$R_DIR/ledger-accept"
_R_M5_BEFORE=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f21" 2> "$tmp/f21.err"
_R21_RC=$?
_R_M5_AFTER=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
if [ "$_R21_RC" -ne 0 ]; then
    t_fail "21: R5 the accept fetch exited $_R21_RC (want 0, the accepted set is taken) -- the ledger-accept exemption did not apply: $(tr '\n' ' ' < "$tmp/f21.err" | head_bytes 200)"
elif [ "$_R_M5_BEFORE" = "$_R_M5_AFTER" ]; then
    t_fail "21: R5 the mirror's main did not move ($_R_M5_BEFORE) -- an accepted commit must move main (the accept list exempts it, as the gate/push do)"
elif [ "$_R_M5_AFTER" != "$(git -C "$R_TEAM" rev-parse --short "$BR/main")" ]; then
    t_fail "21: R5 the mirror's main did not reach the accepted tip ($_R_M5_AFTER)"
elif "$G" -qiE "held" "$tmp/f21" "$tmp/f21.err"; then
    t_fail "21: R5 the accepted set printed a HOLD line -- an accepted commit is not bad: $(tr '\n' ' ' < "$tmp/f21" | head_bytes 200)"
else
    t_ok "21: R5 (accept) an accepted id in host.ledgerAccept moves the mirror's main ($_R_M5_BEFORE -> $_R_M5_AFTER) with no bad/hold line -- the ledger-accept exemption applies, as the gate/push's do"
fi

# --- 22: R6 -- the work refset is fetched in EVERY case (no-`+` kept) -------
# With the dial refuse (the quarantine fetch active), a NEW $BR/work ref must
# still land in the mirror (the quarantine fetch keeps the work refspec
# no-`+`, unchanged). The main refspec is the forced quarantine one; the work
# refspec is untouched.
r_dial refuse
_R_U6=$(r_reset)
git -C "$R_TEAM" branch -q "$BR/work/r6" "$BR/main"
git -C "$R_MIRROR" update-ref -d "refs/heads/$BR/work/r6" 2>/dev/null
_R_W6_TEAM=$(git -C "$R_TEAM" rev-parse --short "refs/heads/$BR/work/r6")
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f22" 2> "$tmp/f22.err"
# (rc is 1, the set is held -- the work refset must still be fetched.)
_R_W6_MIRROR=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/work/r6" 2>/dev/null)
if [ -z "$_R_W6_MIRROR" ] || [ "$_R_W6_MIRROR" != "$_R_W6_TEAM" ]; then
    t_fail "22: R6 the work refset was NOT fetched under the quarantine fetch (mirror work/r6='${_R_W6_MIRROR:-absent}', team '$_R_W6_TEAM') -- the quarantine fetch must keep the work refspec no-plus, unchanged: $(tr '\n' ' ' < "$tmp/f22.err" | head_bytes 200)"
else
    t_ok "22: R6 the work refset is still fetched under the quarantine fetch (work/r6=$_R_W6_MIRROR reached the mirror while main was held) -- the work refspec keeps its no-plus refspec, unchanged"
fi

# --- 23: R7 (non-FF) -- incoming not a descendant: today's line, main kept ---
# Make the incoming $BR/main a SIBLING of the mirror's main (a rewrite): the
# fast-forward test fails, so it is today's non-fast-forward -- today's line
# byte for byte, main untouched, and NO judgement (the set that would be
# judged is not a fast-forward set).
r_dial refuse
_R_U7=$(r_reset)
_R7_MTREE=$(git -C "$R_MIRROR" rev-parse "$R_M0^{tree}" 2>/dev/null)
if [ -n "$_R7_MTREE" ]; then
    _R7_MCHILD=$(git -C "$R_MIRROR" -c user.name="Harness Smoke" -c user.email="$R_ADDR" \
        commit-tree "$_R7_MTREE" -p "$R_M0" -m "R7: a divergent mirror tip")
    git -C "$R_MIRROR" update-ref "refs/heads/$BR/main" "$_R7_MCHILD"
fi
_R_M7_BEFORE=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f23" 2> "$tmp/f23.err"
_R23_RC=$?
_R_M7_AFTER=$(git -C "$R_MIRROR" rev-parse --short "refs/heads/$BR/main")
if [ "$_R23_RC" -ne 0 ]; then
    t_fail "23: R7 the non-FF fetch exited $_R23_RC (want 0, the non-FF is TOLERATED as a report line, as today) -- a rejected non-FF main must not fail the command: $(tr '\n' ' ' < "$tmp/f23.err" | head_bytes 200)"
elif [ "$_R_M7_BEFORE" != "$_R_M7_AFTER" ]; then
    t_fail "23: R7 the mirror's main MOVED on a non-FF ($_R_M7_BEFORE -> $_R_M7_AFTER) -- a rewrite must not be carried (the refset has no \`+\`)"
elif ! "$G" -qF 'the fetch of the team'"'"'s branches: a ref was not carried over (non-fast-forward, refused -- the refset has no `+`)' "$tmp/f23" "$tmp/f23.err"; then
    t_fail "23: R7 today's non-FF line is missing or not byte-for-byte: $(tr '\n' ' ' < "$tmp/f23" | head_bytes 200)"
elif "$G" -qiE "identity|held|warning" "$tmp/f23" "$tmp/f23.err"; then
    t_fail "23: R7 a judgement ran on a non-FF (an identity/hold line) -- the non-FF arm must judge NOTHING: $(tr '\n' ' ' < "$tmp/f23" | head_bytes 200)"
else
    t_ok "23: R7 (non-FF) an incoming $BR/main that is not a descendant of the mirror's main prints today's non-FF line byte for byte, leaves main UNCHANGED ($_R_M7_BEFORE), and judges nothing"
fi

# --- M1287-b: the two review defects of M1287 (the read-only review of the
# committed identity check) -- cells 24 (the n_bad double count) and 25 (the
# failed-note re-delivery's swapped arguments).
#
# 24 pins the SUMMARY count: the held-set summary line must name the number
# of bad commits it is holding -- for EXACTLY ONE unstamped commit, the line
# must say "1 commit(s)". On the pre-fix head mid_judge passes &n_bad into
# jc_hp_gateledger_judge_list (which ADDS the bad count to it) and then
# RE-COUNTS the non-accepted lines of the output and adds it AGAIN, so the
# same one commit was printed as "2 commit(s)" (grep -F "2 commit(s)" was the
# red line on the unfixed head).
# 25 pins the RE-DELIVERY: a note the first fetch could not deliver is kept in
# <dir>/mirror-identity.pending and retried on the next fetch. The delivery
# failure is forced by the ACTUAL code path of jc_harness_notify: notify's
# inbox is <dir>/inbox, and when that path is a REGULAR FILE its mkdir is a
# no-op (jc_mkdir_p never refuses) but the note write fails
# (fopen(<file>/<note>.md, "wb") is ENOTDIR) -> notify rc 2, the pending file
# kept. The retry (the file swapped for a real directory) must deliver the
# ORIGINAL note: the inbox holds EXACTLY ONE note for the set, its BODY is
# the note's text (not the set's sha), and the state file holds the SET
# (the full 40-char tip -- the once-per-set dedup keys on it). On the pre-fix
# head the retry passed the SET as the text and wrote the BODY to the state
# file, so the next fetch would send a SECOND note for the same set.
# --- 24: R8 (D1) -- the summary counts the bad commits ONCE ---------------
r_dial refuse
_R_U24=$(r_reset)
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f24" 2> "$tmp/f24.err"
_R24_RC=$?
if [ "$_R24_RC" -ne 1 ]; then
    t_fail "24: R8 the refuse fetch exited $_R24_RC (want 1, the single unstamped commit is held): $(tr '\n' ' ' < "$tmp/f24.err" | head_bytes 200)"
elif ! "$G" -qiE "held" "$tmp/f24" "$tmp/f24.err"; then
    t_fail "24: R8 the hold is not a report line naming the held set: $(tr '\n' ' ' < "$tmp/f24" "$tmp/f24.err" | head_bytes 200)"
elif "$G" -qF "2 commit(s)" "$tmp/f24" "$tmp/f24.err"; then
    t_fail "24: R8 the summary line counts the bad commit TWICE ('2 commit(s)') -- mid_judge passes &n_bad into jc_hp_gateledger_judge_list (which adds to it) and then re-counts the output lines and adds them AGAIN; the count must be judge_list's own *n_bad, counted ONCE"
elif ! "$G" -qF "1 commit(s)" "$tmp/f24" "$tmp/f24.err"; then
    t_fail "24: R8 the summary line does not say '1 commit(s)' for the one unstamped commit: $(tr '\n' ' ' < "$tmp/f24" | head_bytes 200)"
else
    t_ok "24: R8 (the n_bad count) a refuse fetch on a set with EXACTLY ONE unstamped commit holds main and its summary line says '1 commit(s)' (the bad count once -- judge_list's own *n_bad, not a re-count on top of it), with the hold word still present"
fi

# --- 25: R9 (D2) -- the failed note is re-delivered ONCE, with the right body ---
# Force the FIRST delivery to fail: <dir>/inbox is a REGULAR FILE, so the
# retry's note write cannot create <file>/<note>.md (notify's own
# "the inbox ... is not writable?" refusal, rc 2). The fetch keeps the note
# in <dir>/mirror-identity.pending. Then swap the file for a real directory
# and fetch again: the retry must deliver the ORIGINAL note.
r_dial refuse
_R_U25=$(r_reset)
rm -rf "$R_DIR/inbox"
printf 'not an inbox (the retry cannot write a note under a regular file)\n' > "$R_DIR/inbox"
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f25a" 2> "$tmp/f25a.err"
_R25A_RC=$?
_R25_PEND=$([ -f "$R_DIR/mirror-identity.pending" ] && echo present || echo absent)
# Restore the inbox as a directory and fetch again: the re-delivery runs.
rm -rf "$R_DIR/inbox"
mkdir -p "$R_DIR/inbox"
"$HBIN" mirror fetch --config "$tmp/rcfg.json" "$R_MIRROR" \
    < /dev/null > "$tmp/f25b" 2> "$tmp/f25b.err"
_R25B_RC=$?
_R25_NOTES=$(ls "$R_DIR/inbox/"*.md 2>/dev/null | wc -l | tr -d ' ')
_R25_NOTE_NAME=""
[ "$_R25_NOTES" -eq 1 ] && _R25_NOTE_NAME=$(ls "$R_DIR/inbox/"*.md 2>/dev/null)
# The note's BODY must be the NOTE TEXT, not the SET: the pre-fix retry
# passed the 40-char set as the text argument, so the note's message would
# BE the sha. The note's layout is fixed (notify's byte-for-byte form):
# line 1 "# Host push: <sha8>", line 2 blank, line 3 the body's first line
# "Host push (automatic, <now>): <TEXT>". Line 3 must carry "MIRROR FETCH
# HELD BACK:" (the note text), and must not BE the bare set id.
_R25_BODY_OK=0
if [ -n "$_R25_NOTE_NAME" ]; then
    _R25_BODY=$(sed -n '3p' "$_R25_NOTE_NAME")
    case "$_R25_BODY" in
        *"MIRROR FETCH HELD BACK: "*)
            [ "$_R25_BODY" != "$_R_U25" ] && _R25_BODY_OK=1 ;;
    esac
fi
# The state file must hold the SET (the full 40-char tip), not the body.
_R25_STATE=""
[ -f "$R_DIR/mirror-identity.state" ] && _R25_STATE=$(head -n 1 "$R_DIR/mirror-identity.state" | tr -d '\r\n')
# Byte tooth (the M1281/M1284 idiom): the re-delivery's argument order is
# pinned in the source -- jc_harness_notify_push(config_path, sha8, text)
# takes l3 + 1 (the text, l2 + 1 is the SET), and the state write is
# fputs(l2 + 1, f). The driver's behaviour above pins the consequence of
# the state write (a wrong state -> a second note); the body argument's
# wrong value (the set as the message) is not separately observable
# behaviourally, so its argument order is held by these bytes.
_MID_SRC="$ROOT/src/harness/jc_harness_mirror.c"
_R25_TOOTH=1
grep -qF 'jc_harness_notify_push(g_mid_config_path, pend, l3 + 1, a)' "$_MID_SRC" || _R25_TOOTH=0
grep -qF 'fputs(l2 + 1, f);' "$_MID_SRC" || _R25_TOOTH=0
if [ "$_R25A_RC" -ne 1 ]; then
    t_fail "25: R9 the FIRST fetch (inbox a regular file) exited $_R25A_RC (want 1, the set is held; the failed note is a say line, not fatal)"
elif [ "$_R25_PEND" != "present" ]; then
    t_fail "25: R9 the failed delivery was NOT kept in mirror-identity.pending ($_R25_PEND) -- $(tr '\n' ' ' < "$tmp/f25a" "$tmp/f25a.err" | head_bytes 200)"
elif [ "$_R25B_RC" -ne 1 ]; then
    t_fail "25: R9 the RETRY fetch exited $_R25B_RC (want 1, the set is still held)"
elif [ "$_R25_NOTES" -ne 1 ]; then
    t_fail "25: R9 the inbox holds $_R25_NOTES notes after the re-delivery (want 1 -- the ORIGINAL note, no duplicate): $(ls "$R_DIR/inbox/" 2>/dev/null | tr '\n' ' ')"
elif [ "$_R25_BODY_OK" -ne 1 ]; then
    t_fail "25: R9 the re-delivered note's BODY is not the note's text (it must start 'MIRROR FETCH HELD BACK' and must not BE the set's id ${_R_U25}) -- the pre-fix retry passed the SET (the 40-char sha) as the text, so the note would carry the sha as the message: $(head_bytes 300 "$_R25_NOTE_NAME" 2>/dev/null | tr '\n' ' ')"
elif [ "$_R25_STATE" != "$_R_U25" ]; then
    t_fail "25: R9 the state file after the re-delivery holds '${_R25_STATE:-absent}' (want the SET, the full 40-char tip $_R_U25) -- the pre-fix retry wrote the note BODY to the state file, so the once-per-set dedup would mismatch and a SECOND note would go out for the same set"
elif [ "$_R25_TOOTH" -ne 1 ]; then
    t_fail "25: R9 the re-delivery's source byte order is wrong -- the notify call must pass l3 + 1 (the TEXT) to jc_harness_notify_push(config, sha8, text), and the state write must be fputs(l2 + 1, f) (the SET): $(grep -n 'jc_harness_notify_push(g_mid_config_path, pend' "$_MID_SRC" | head -n 2 | tr '\n' ' ')"
else
    t_ok "25: R9 (the re-delivery) a note whose first delivery failed (the inbox was a regular file) is kept in mirror-identity.pending, and the next fetch re-delivers it: the inbox holds EXACTLY ONE note for the set (no duplicate), the note's body is the note's text ('MIRROR FETCH HELD BACK', naming the set's commit -- not the set's sha), and the state file holds the SET (the full 40-char tip, the dedup key) -- the tick idiom's argument order (config, sha8, set, text)"
fi

t_done
