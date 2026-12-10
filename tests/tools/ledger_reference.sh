#!/bin/sh
# ledger.sh REPO BASE HEAD -- the commit ledger of BASE..HEAD in REPO (written 2026-11-05 for gate-run.sh). Prints one
# line per bad commit ("<sha8> <reasons>") and, last, "ledger: N commit(s), B bad". Exit 0 = N > 0 and B = 0.
# A commit is bad unless: author and committer are the operator's address; it has a Co-Authored-By and EVERY
# Co-Authored-By carries <that address> (never noreply@jichi or a respelling; CLAUDE.md rule 13); it has a Jichi-Build
# and a Jichi-Model trailer; the Jichi-Model is not a priced provider's id (CLAUDE.md rule 1).
# The harness-port drive's copy (2026-11-05, its DECISIONS.md DD6) accepts ONE more shape: the supervisor's own commit,
# whose only Co-Authored-By is exactly "Claude Opus 5.5 <noreply@anthropic.com>" (the trailer
# docs/analysis/COMMIT-ATTRIBUTION.md gives an agent other than jichi), with the operator as author and committer, that
# changes only files under docs/internal/. It is printed as accepted, never silently. The same trailer on a commit that
# changes anything else, beside another Co-Authored-By, or under another author is still bad.
# 2026-11-07 (the operator's decision B, SV:1739): a commit that was PUSHED without its trailers is not rewritten. The
# mirror refuses a non-fast-forward by design, so a rebase can never reach the gate. Instead, the operator accepts that
# commit by name in the file ledger-accept beside this script (or $LEDGER_ACCEPT). The file holds one line per commit:
# "<full 40-hex sha> <date> <reason>". Only the missing-trailer reasons (no-Co-Authored-By, no-Jichi-Build,
# no-Jichi-Model) can be accepted. A wrong author, committer or Co-Authored-By address, or a priced model, is still bad
# even when listed. An accepted commit is printed as "accepted:", never silently. A missing file accepts nothing.
# 2026-11-27, the operator: "If claude is co-author, then use the anthropic address. If jichi is the co-author add the
# model name, and the jichi build, and my email address." (docs/internal/COMMIT_IDENTITY.md said the same: "A Claude
# session adds its own Co-Authored-By: line as its harness prescribes".) Until then this ledger demanded the operator's
# address on EVERY Co-Authored-By, Claude's included, which is why 85 of the 96 Claude lines of the v0.15.0 band carry
# the operator's address. Now a Co-Authored-By line is good when it is Claude's with <noreply@anthropic.com>
# ("Claude <model> <noreply@anthropic.com>", any model name), or anyone else's (jichi's) with <ADDR>. A Claude line
# with any other address, or another line without <ADDR>, is the co-authored-by=[...] reason (only the bad lines are
# named). A commit needs at least one <ADDR> line (jichi's) besides Claude's: none is no-Co-Authored-By, a missing
# trailer. DD6 accepts any Claude model name. ledger-fixture.sh cells 8-11; the old script is ledger.sh.before-20261127.
set -u
# No pathname expansion in this script. LEDGER_MODELS may hold "*" ("any model
# id"), and the list is walked unquoted below (it is a list of words): with
# globbing on, the shell turned that star into the names of the files in the
# current directory, so the verdict depended on where the script was run from
# (found 2026-11-28; tests/smoke/harness_gate_run.sh cell 119). Nothing here
# needs a glob: the patterns are in `case` and `[ ]`, which this does not touch.
set -f
R=${1:?usage: ledger.sh REPO BASE HEAD}; B=${2:?}; C=${3:?}
ACC=${LEDGER_ACCEPT:-$(dirname "$0")/ledger-accept}
ADDR=${LEDGER_ADDR:?ledger: set LEDGER_ADDR to the address every commit must carry}
# P90: the model ids a commit may carry, as PREFIXES, separated by blanks or line breaks; "*" allows any id. Required: a
# list that was forgotten must not read as "every model". (Until P90: a case over six vendor names, a forbidden list.)
MODELS=${LEDGER_MODELS:?ledger: set LEDGER_MODELS to the allowed model-id prefixes (for example "jlu/"; "*" allows any id)}
n=0; bad=0
for c in $(git -C "$R" rev-list "$B..$C"); do
    n=$((n + 1)); why=""
    ae=$(git -C "$R" log -1 --format=%ae "$c"); ce=$(git -C "$R" log -1 --format=%ce "$c")
    [ "$ae" = "$ADDR" ] || why="$why author=$ae"
    [ "$ce" = "$ADDR" ] || why="$why committer=$ce"
    co=$(git -C "$R" log -1 --format='%(trailers:key=Co-Authored-By,valueonly,unfold)' "$c" | sed '/^$/d')
    jn=0; cn=0; badco=""
    while IFS= read -r l; do
        [ -n "$l" ] || continue
        case $l in
            "Claude "*" <noreply@anthropic.com>") cn=$((cn + 1)) ;;
            "Claude "*) badco="$badco|$l" ;;
            *"<$ADDR>"*) jn=$((jn + 1)) ;;
            *) badco="$badco|$l" ;;
        esac
    done <<EOT
$co
EOT
    badco=${badco#|}
    if [ -z "$why" ] && [ "$cn" -gt 0 ] && [ "$jn" -eq 0 ] && [ -z "$badco" ]; then
        paths=$(git -C "$R" diff-tree -r --name-only --no-commit-id "$c^" "$c") \
            || { bad=$((bad + 1)); printf '%.8s %s\n' "$c" "the supervisor's trailer, but its changed paths could not be read"; continue; }
        if ! printf '%s\n' "$paths" | /usr/bin/grep -v -q '^docs/internal/'; then
            printf '%.8s %s\n' "$c" "accepted: the supervisor's commit (Claude's trailer, docs/internal/ only; DD6)"; continue
        fi
    fi
    if [ -n "$badco" ]; then why="$why co-authored-by=[$badco]"
    elif [ "$jn" -eq 0 ]; then why="$why no-Co-Authored-By"; fi
    jb=$(git -C "$R" log -1 --format='%(trailers:key=Jichi-Build,valueonly)' "$c" | sed '/^$/d')
    jm=$(git -C "$R" log -1 --format='%(trailers:key=Jichi-Model,valueonly)' "$c" | sed '/^$/d')
    [ -n "$jb" ] || why="$why no-Jichi-Build"
    [ -n "$jm" ] || why="$why no-Jichi-Model"
    # P90: EVERY Jichi-Model value (a commit can carry two) must begin with an allowed prefix; each one that does not is
    # its own reason.
    while IFS= read -r m; do
        [ -n "$m" ] || continue
        okm=0
        for pfx in $MODELS; do
            if [ "$pfx" = "*" ]; then okm=1; break; fi
            case $m in "$pfx"*) okm=1; break ;; esac
        done
        [ "$okm" -eq 1 ] || why="$why model-not-allowed=$m"
    done <<EOT
$jm
EOT
    [ -n "$why" ] || continue
    listed=$(awk -v s="$c" '$1 == s { $1 = ""; sub(/^ +/, ""); print; exit }' "$ACC" 2>/dev/null)
    if [ -n "$listed" ]; then
        # What is left after the missing-trailer reasons are removed. Any other reason keeps its prefix (author=,
        # committer=, co-authored-by=[, model-not-allowed=), so the rest is empty only when every reason can be accepted.
        rest=$(printf '%s' "$why" | sed -e 's/ no-Co-Authored-By//' -e 's/ no-Jichi-Build//' -e 's/ no-Jichi-Model//')
        if [ -z "$rest" ]; then
            printf '%.8s accepted:%s (ledger-accept: %s)\n' "$c" "$why" "$listed"; continue
        fi
        why="$why (listed in ledger-accept, but only missing trailers can be accepted)"
    fi
    bad=$((bad + 1)); printf '%.8s%s\n' "$c" "$why"
done
echo "ledger: $n commit(s), $bad bad"
[ "$n" -gt 0 ] && [ "$bad" -eq 0 ]
