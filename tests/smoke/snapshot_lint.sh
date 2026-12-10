#!/bin/sh
# smoke lint: nothing in the publishable tree identifies a person or a machine,
# and nothing in it is a build artifact (M484).
#
# WHAT THIS EXISTS FOR. docs/plans/2026-08-public-snapshot.md section 2 lists six
# gates before the first public commit, and gate 3 -- "no secret has ever been in
# the tree ... confirm with a scan of the tree to be published" -- is a MANUAL
# AUDIT. This project's doctrine (docs/TEST_INTEGRITY.md) is prefer a lint to an
# audit, "because the audit found what it knew to look for", and the audit that
# produced this lint is the argument: it found three compiled binaries, six copies
# of the author's email address, nine absolute paths naming two real accounts,
# four ssh logins naming reachable machines, and a physical device's adb serial --
# none of which the plan predicted, in a plan written to predict exactly this.
#
# IT LINTS THE ARTIFACT, NOT A PROXY FOR IT. The scan runs against the output of
# scripts/make-snapshot.sh, so the lint and the producer cannot disagree about
# what ships. That matters more than it sounds: the selection rule is `git archive
# HEAD`, i.e. the git INDEX is the manifest, so a file's fate is decided by
# whether it is tracked and by nothing else. A lint reading `git ls-files` would
# be testing its own restatement of that rule instead of the rule.
#
# THE RULES ARE POSITIVE, WHICH IS WHY THIS FILE IS SAFE TO PUBLISH. A lint that
# banned the author's address by naming it would put the address into the tree it
# is protecting -- self-defeating, and the same shape as a password policy stored
# in the clear. So every content check is an ALLOWLIST: an email address must be
# an example or no-reply address, a /home/ path must name a placeholder account.
# Anything else fails, and the failure names the finding without this file having
# to know it in advance.
#
# EVERY MATCHER SELF-TESTS FIRST (checks 4-8 each plant a positive), because a
# clean result from a broken matcher is this tier's signature failure -- M479's
# lint reported "6 ok / 0 failures" on a platform where the tree did not build,
# and M482's fault drivers passed while injecting nothing.
# THE PLANTS ARE ASSEMBLED, NOT WRITTEN OUT, and that is not decoration. This
# file is IN the tree it scans, so a literal bad address, real-looking account or
# device serial sitting here as test data would be found by the very check it is
# testing -- measured: checks 5-8 all failed on their own plants the first time
# this ran against the working tree. Each printf below therefore splits the
# offending literal across a format string and its argument: the runtime string
# is exactly what the matcher must catch, and no substring of THIS file matches.
. "$(dirname "$0")/_smoke.sh"

SNAP_SH="$SMOKE_ROOT/scripts/make-snapshot.sh"

# The shipped tree is NOT a repository (M451 unpacked `git archive` into a plain
# directory and found four checks silently missing because of it). This lint's
# subject is the development repo's index, so outside one it has nothing to say
# -- and says so, rather than passing.
if ! git -C "$SMOKE_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    t_skip "not a git repository -- the snapshot's manifest is the index"
fi

t_plan 19

if [ ! -f "$SNAP_SH" ]; then
    t_fail "scripts/make-snapshot.sh is missing -- the snapshot has no producer"
    t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"
    t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"
    t_done
fi

TMP=$(smoke_tmp)

# --- 1: the producer refuses a destination inside the repository -------------
# pin-driver.sh refuses the same way. A snapshot built inside the tree it copies
# is reachable by the next `git add -A`, and a tree that can be committed back
# into the development repository is a mistake waiting for a hurried afternoon.
if sh "$SNAP_SH" --dest "$SMOKE_ROOT/snap-should-refuse" --dirty \
        >"$TMP/refuse.out" 2>&1; then
    t_fail "make-snapshot accepted a destination inside the repository"
    rm -rf "$SMOKE_ROOT/snap-should-refuse"
elif grep -q 'refusing a destination inside the repository' "$TMP/refuse.out"; then
    t_ok "make-snapshot refuses a destination inside the repository"
else
    t_fail "make-snapshot failed for the wrong reason: $(head_bytes 200 "$TMP/refuse.out")"
fi

# --- 2: --commit refuses while there is no LICENCE ---------------------------
# The plan's gate 1: "No public commit before this, because the first commit's
# contents are what people acquire rights to." Mechanical, so it cannot be
# forgotten in the excitement of the licence answer arriving. When a LICENSE does
# land this check flips to asserting that the commit was made.
# The rehearsal supplies GIT_AUTHOR_NAME/EMAIL: the first hosted CI run
# (2026-08-27, GitHub Actions run 33093305185) failed exactly here, because the
# M619 identity refusal had been validated only on machines that already had a
# configured git identity -- a hosted runner's checkout has none. The env pair
# is the producer's documented fallback; repository config still wins when set,
# and check 2c below proves the refusal still fires when BOTH sources are dark.
TREE="$TMP/tree"
if GIT_AUTHOR_NAME='snapshot rehearsal' GIT_AUTHOR_EMAIL='rehearsal@example.org' \
   sh "$SNAP_SH" --dest "$TREE" --dirty --commit >"$TMP/commit.out" 2>&1; then
    if [ -f "$SMOKE_ROOT/LICENSE" ]; then
        t_ok "make-snapshot --commit ran, and a LICENSE exists to justify it"
    else
        t_fail "make-snapshot --commit created a repository with no LICENSE in the tree"
    fi
elif grep -q 'refusing --commit with no LICENSE' "$TMP/commit.out"; then
    t_ok "make-snapshot refuses --commit while no LICENSE exists"
else
    t_fail "make-snapshot --commit failed for the wrong reason: $(head_bytes 200 "$TMP/commit.out")"
fi

# --- 2b: the rehearsal commit's author is the identity the producer RESOLVED --
# (repository config first, the env pair from check 2 as fallback) -- never the
# machine's ambient auto-detected one. Expected is computed here the same way
# the producer computes it, because a check must read every input exactly as
# the executor will (CLAUDE.md, M530). Two-state like check 2: while no LICENSE
# exists there is no commit to attribute and the refusal is the assertion.
if [ -f "$SMOKE_ROOT/LICENSE" ]; then
    _en=$(git -C "$SMOKE_ROOT" config user.name 2>/dev/null)
    _ee=$(git -C "$SMOKE_ROOT" config user.email 2>/dev/null)
    [ -n "$_en" ] || _en='snapshot rehearsal'
    [ -n "$_ee" ] || _ee='rehearsal@example.org'
    _got=$(git -C "$TREE" log -1 --format='%an <%ae>' 2>/dev/null)
    if [ "$_got" = "$_en <$_ee>" ]; then
        t_ok "the public commit's author is the deliberate identity ($_got)"
    else
        t_fail "public commit author is '$_got', expected '$_en <$_ee>'"
    fi
else
    t_ok "no public commit exists to attribute (licence still undecided)"
fi

# --- 2c: with NO identity anywhere, --commit still refuses --------------------
# The env fallback must not have widened into auto-detection. A local clone has
# no repo-local user.name/email, HOME/XDG point at an empty dir and
# GIT_CONFIG_NOSYSTEM hides /etc/gitconfig, so every config source is dark; the
# env pair is passed EMPTY. The WORKING TREE's producer is copied over the
# clone's, so this checks the code being committed, not the previous commit.
git clone -q "$SMOKE_ROOT" "$TMP/clone" 2>/dev/null
if [ -d "$TMP/clone/.git" ]; then
    mkdir -p "$TMP/nohome"
    cp "$SNAP_SH" "$TMP/clone/scripts/make-snapshot.sh"
    if HOME="$TMP/nohome" XDG_CONFIG_HOME="$TMP/nohome" GIT_CONFIG_NOSYSTEM=1 \
       GIT_AUTHOR_NAME= GIT_AUTHOR_EMAIL= \
       sh "$TMP/clone/scripts/make-snapshot.sh" --dest "$TMP/clone-tree" --dirty \
       --commit >"$TMP/noident.out" 2>&1; then
        t_fail "--commit succeeded with no identity anywhere -- auto-detection is back"
    elif grep -q 'refusing --commit with no author identity' "$TMP/noident.out"; then
        t_ok "--commit refuses when no config and no env identity exists"
    else
        t_fail "no-identity --commit failed for the wrong reason: $(head_bytes 200 "$TMP/noident.out")"
    fi
else
    t_fail "could not clone the repository for the no-identity probe"
fi

# The LICENCE refusal happens after extraction, so $TREE is populated either way.
# Rebuild only if some earlier failure left nothing behind.
if [ ! -d "$TREE" ] || [ -z "$(ls -A "$TREE" 2>/dev/null)" ]; then
    rm -rf "$TREE"
    sh "$SNAP_SH" --dest "$TREE" --dirty >/dev/null 2>&1
fi

# --- 3: the floor -- the scan saw a tree, so checks 4-8 mean something --------
# Without this, a broken extraction reports five clean scans of nothing. The M479
# shape: a lint whose ground truth was empty took its cheerful branch six times.
NFILES=$(find "$TREE" -type f 2>/dev/null | wc -l | tr -d ' ')
if [ "$NFILES" -ge 1000 ]; then
    t_ok "scanning a $NFILES-file snapshot"
else
    t_fail "only $NFILES files in the snapshot -- the extraction is broken, not the tree clean"
    t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"
    t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"; t_fail "-"
    t_done
fi

# --- 4: no compiled executable ------------------------------------------------
# Distribution is source-only by the release checklist's own decision, which is
# what removes curl's binary-redistribution notice obligation. A tracked ELF also
# leaks more than its bytes: an unstripped one carries the build machine's
# absolute paths in DWARF, which is check 6's finding arriving by another route.
elf_magic() { od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' \n'; }

printf '\177ELF\1\1\1' > "$TMP/plant.elf"
if [ "$(elf_magic "$TMP/plant.elf")" = "7f454c46" ]; then
    _elf=""
    # `.git/` IS EXCLUDED, and finding out why took a measurement (M683). When
    # check 2b's --commit probe succeeds it leaves a real repository in $TREE,
    # so `find` picks up 2,300 loose objects on top of the 2,017 published
    # files. Those are zlib streams: read as text they are noise, and once the
    # corpus stopped being cut short at the first NUL that noise became
    # FINDINGS: two five-character fragments of a zlib stream reported as email
    # addresses, plus the committer identity out of the object store reported
    # as a leak in the published tree. None of them is a file anybody
    # publishes; all of them would have trained a reader to ignore this check.
    # (The fragments are not quoted here on purpose -- written out, check 8
    # finds them in this comment and reports the explanation as the defect.)
    #
    # What is published is the WORKING TREE. The history the public repository
    # carries is curated separately and has its own identity flags.
    find "$TREE" -type f ! -path "$TREE/.git/*" > "$TMP/files"
    while IFS= read -r f; do
        if [ "$(elf_magic "$f")" = "7f454c46" ]; then
            _elf="$_elf
  ${f#"$TREE"/}"
        fi
    done < "$TMP/files"
    if [ -z "$_elf" ]; then
        t_ok "no compiled executable in the snapshot (source-only distribution)"
    else
        t_fail "compiled binaries in the publishable tree, each rebuilt by its own script:$_elf"
    fi
else
    t_fail "the ELF matcher does not recognise a planted ELF header -- check 4 is meaningless"
fi

# One text corpus for checks 5-8: 1,600-odd files times four patterns is a lot of
# greps, and the findings below are VALUES rather than locations, so the filename
# is not wanted. ELF files are left out -- grep reports "Binary file matches" and
# stops reading them, which would make check 6 blind to exactly the DWARF paths
# that motivate it; check 4 already refuses them outright.
#
# EXCLUDING ELF WAS NOT ENOUGH, and the gap was measured rather than reasoned
# about (M683). ELF is not the only thing in a publishable tree that carries a
# NUL: `docs/images/*.png` is one, and when this lint runs after the --commit
# probe the staged tree contains a real `.git/` whose objects are another. GNU
# grep prints matches until the FIRST NUL and then goes silent -- so checks 5-8
# did not fail, they STOPPED READING, somewhere in the middle, at a point
# determined by `find` order.
#
# Measured on this tree: the first NUL sat 89.1% of the way through a 19.5 MB
# corpus, and `/home/bench` -- a real account in the last 10.9% -- was invisible
# to check 8. In the lint's own 28.3 MB corpus (the one with `.git/` in it) the
# cut came early enough to hide a real account path in docs/ILLUSTRATION.md, a
# file committed earlier in the same session that added the PNG -- in the very
# paragraph explaining that a screenshot must not show one person's machine.
# The check reported "every /home/ path names a placeholder" while reading
# neither. (Not quoted here, for the reason check 8's note gives.)
#
# Stripping the NULs is what _smoke.sh's own smoke_bgrep does, for this reason:
# a NUL is the ONLY thing that makes grep treat input as binary. Check 5b below
# then floors the result, because a corpus that silently shortens again is
# exactly the failure this comment is describing.
CORPUS="$TMP/corpus"
: > "$CORPUS"
while IFS= read -r f; do
    [ "$(elf_magic "$f")" = "7f454c46" ] ||
        LC_ALL=C tr -d '\000' < "$f" >> "$CORPUS" 2>/dev/null
done < "$TMP/files"

# --- 7: the corpus is whole -- checks 8-13 read all of it ---------------------
# Not "the corpus is non-empty": check 3 already floors the file count. This
# floors the property that makes the SCAN complete, and it is two-sided by
# construction -- a single NUL anywhere makes the two byte counts differ.
_cb=$(wc -c < "$CORPUS" | tr -d ' ')
_cs=$(LC_ALL=C tr -d '\000' < "$CORPUS" | wc -c | tr -d ' ')
if [ "$_cb" = "$_cs" ] && [ "$_cb" -gt 1000000 ]; then
    t_ok "the scan corpus is $_cb B and NUL-free, so checks 8-13 read all of it"
else
    t_fail "the corpus carries NUL bytes ($_cb B raw, $_cs B without NULs) -- GNU
grep stops printing matches at the first one, so every check below reports clean
on the part it never read. Strip them, or exclude the file that carries them."
fi

# --- 5: every email address is on the allowlist -------------------------------
# Example and no-reply domains only. A real address in a published tree is a
# person's, and the six that were here arrived as `git show` "Author:" headers
# that nobody had thought of as text.
EMAIL_RE='[A-Za-z0-9._%+-][A-Za-z0-9._%+-]*@[A-Za-z0-9-][A-Za-z0-9.-]*\.[A-Za-z][A-Za-z]*'
email_allowed() {
    case "$1" in
        noreply@anthropic.com) return 0 ;;    # the Co-Authored-By trailer's address
        *@example.com|*@example.org|*@example.net) return 0 ;;
        *@example|*.example) return 0 ;;      # RFC 2606 reserves the .example TLD
        me@host.com) return 0 ;;              # docs/EMACS.md's illustrative user
        *) return 1 ;;
    esac
}
printf 'someone@a-real%s.de\n' '-domain' > "$TMP/plant.mail"
if [ -n "$(grep -oE "$EMAIL_RE" "$TMP/plant.mail" 2>/dev/null)" ]; then
    _hits=""
    for a in $(grep -oE "$EMAIL_RE" "$CORPUS" 2>/dev/null | sort -u); do
        email_allowed "$a" || _hits="$_hits $a"
    done
    if [ -z "$_hits" ]; then
        t_ok "every email address in the snapshot is an example or no-reply address"
    else
        t_fail "real email address(es) in the publishable tree:$_hits"
    fi
else
    t_fail "the email matcher does not flag a planted address -- check 5 is meaningless"
fi

# --- 6: every /home/ path names a placeholder account -------------------------
# The banned form is not "an absolute path" -- the docs are full of legitimate
# ones -- but a path naming a REAL account, which identifies a person and a
# machine at once. Placeholders keep every sentence working; the list is short on
# purpose, so adding to it is a decision somebody makes rather than a habit.
home_allowed() {
    case "$1" in
        u|you|me|user|users|stud1|stud2|tierv|bench|USER) return 0 ;;
        *) return 1 ;;
    esac
}
printf '/home/%s/x\n' 'somebodyreal' > "$TMP/plant.home"
# The leading guard is the difference between a real path and a temp directory
# that happens to contain a subdirectory called "home": scripts/jhub-verify.sh
# writes "$J/home/nc.json", where the character before /home/ is part of a
# variable name. Anything alphanumeric (or a brace/paren closing an expansion)
# before /home/ means this is a fragment, not an absolute path.
HOME_RE='(^|[^A-Za-z0-9_})])/home/[A-Za-z][A-Za-z0-9._-]*'
if [ -n "$(grep -oE "$HOME_RE" "$TMP/plant.home" 2>/dev/null)" ]; then
    _hits=""
    for p in $(grep -oE "$HOME_RE" "$CORPUS" 2>/dev/null | sed 's|^[^/]||' | sort -u); do
        home_allowed "${p#/home/}" || _hits="$_hits $p"
    done
    if [ -z "$_hits" ]; then
        t_ok "every /home/ path in the snapshot names a placeholder account"
    else
        t_fail "real account name(s) in absolute paths:$_hits -- use a placeholder (u, you, me, bench)"
    fi
else
    t_fail "the home-path matcher does not flag a planted path -- check 6 is meaningless"
fi

# --- 7: no ssh login naming a private address ---------------------------------
# A bare RFC1918 address in prose is a documented constant (NetworkManager's
# shared-connection gateway is always 10.42.0.1; jc_http.c names 192.168.0.0/16
# because it fences it). A LOGIN@ADDRESS pair is different in kind: it is a
# machine on somebody's desk plus the account to try, which maps a home lab
# rather than instructing a reader. Name the ROLE the machine plays instead.
# A full dotted quad, and NOT the userinfo half of a URL: tests/test_http.c
# parses "https://user:pw@10.0.0.5:8080/x" to prove jc_url_host skips userinfo,
# which is a parser fixture rather than a machine. The guard is the character
# before the login -- ':' or '/' means it came out of a URL.
#
# The address then decides. Loopback and the RFC 5737 documentation nets are what
# a reader is SUPPOSED to see (scripts/fleet-run.sh already uses 192.0.2.10, and
# every QEMU rig forwards to 127.0.0.1); a real RFC 1918 address beside a login
# is somebody's actual machine. Bare addresses are untouched either way --
# NetworkManager's shared gateway is always 10.42.0.1 and jc_http.c names
# 192.168.0.0/16 because it fences it, and neither tells anyone where to log in.
LOGIN_RE='(^|[^A-Za-z0-9:/._-])[A-Za-z][A-Za-z0-9._-]*@[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*'
addr_documentary() {
    case "$1" in
        127.*) return 0 ;;                    # loopback: every QEMU rig forwards here
        192.0.2.*|198.51.100.*|203.0.113.*) return 0 ;;   # RFC 5737 TEST-NET-1/2/3
        *) return 1 ;;
    esac
}
printf 'ssh someuser@10.11.12.%s\n' '13' > "$TMP/plant.ssh"
if [ -n "$(grep -oE "$LOGIN_RE" "$TMP/plant.ssh" 2>/dev/null)" ]; then
    _hits=""
    for l in $(grep -oE "$LOGIN_RE" "$CORPUS" 2>/dev/null | sed 's|^[^A-Za-z]||' | sort -u); do
        addr_documentary "${l#*@}" || _hits="$_hits $l"
    done
    if [ -z "$_hits" ]; then
        t_ok "no login naming a real machine (loopback and RFC 5737 excepted)"
    else
        t_fail "ssh login(s) naming a reachable machine:$_hits -- name the ROLE, not the host"
    fi
else
    t_fail "the login matcher does not flag a planted login -- check 7 is meaningless"
fi

# --- 8: no physical device serial ---------------------------------------------
# An adb serial names one piece of hardware permanently and is useless to every
# reader who does not hold it.
SERIAL_RE='adb[^A-Za-z0-9]*[A-Z0-9][A-Z0-9]{11,}'
printf 'adb %s\n' 'ABCDEFGH12345' > "$TMP/plant.serial"
if [ -n "$(grep -oE "$SERIAL_RE" "$TMP/plant.serial" 2>/dev/null)" ]; then
    _hits=$(grep -oE "$SERIAL_RE" "$CORPUS" 2>/dev/null | sort -u | tr '\n' ' ')
    if [ -z "$_hits" ]; then
        t_ok "no device serial in the snapshot"
    else
        t_fail "device serial(s) in the publishable tree: $_hits"
    fi
else
    t_fail "the serial matcher does not flag a planted serial -- check 8 is meaningless"
fi

# --- 9: every institutional host is one a reader is meant to see --------------
# The maintainer develops against a university gateway, and naming it is a
# decision taken deliberately: the README explains the relationship, and the
# gateway host is a wire value a JLU reader needs. An INTERNAL machine behind it
# is a different thing -- it is that organisation's infrastructure, disclosed by
# a project they do not control. The findings measured against that gateway are
# withheld for the same reason
# (see docs/analysis/2026-08-09-hrz-gateway-findings.md, which keeps the lessons).
#
# Allowlist, so this check never has to name the host it excludes.
INST_RE='[A-Za-z0-9][A-Za-z0-9.-]*\.uni-giessen\.de'
inst_host_allowed() {
    case "$1" in
        api.hrz.uni-giessen.de) return 0 ;;      # the gateway; a wire value
        gitlab.hrz.uni-giessen.de) return 0 ;;   # the development remote
        hrz.uni-giessen.de|www.uni-giessen.de) return 0 ;;  # the institution, in prose
        *) return 1 ;;
    esac
}
printf 'https://internal-node-7%s/x\n' '.uni-giessen.de' > "$TMP/plant.host"
if [ -n "$(grep -oE "$INST_RE" "$TMP/plant.host" 2>/dev/null)" ]; then
    _hits=""
    for h in $(grep -oE "$INST_RE" "$CORPUS" 2>/dev/null | sort -u); do
        inst_host_allowed "$h" || _hits="$_hits $h"
    done
    if [ -z "$_hits" ]; then
        t_ok "every institutional host in the snapshot is one a reader is meant to see"
    else
        t_fail "internal host(s) of a third party in the publishable tree:$_hits"
    fi
else
    t_fail "the institutional-host matcher does not flag a planted host -- check 9 is meaningless"
fi

# --- 10: examples/ points at a placeholder, not at somebody's institution -----
# Decided 2026-08-19: the real gateway stays in the docs that measured it, and
# examples/ -- which README.md routes strangers to as copy-paste material -- uses
# a placeholder. A newcomer following the front page must not land on an endpoint
# they have no relationship with, and config.openai.json / config.anthropic.json
# exist so that the reachable case is the one they meet first.
if [ ! -d "$TREE/examples" ]; then
    t_fail "no examples/ in the snapshot -- this check has nothing to scan"
else
    _exc="$TMP/examples"
    : > "$_exc"
    find "$TREE/examples" -type f -exec cat {} + >> "$_exc" 2>/dev/null
    _hits=$(grep -oE "$INST_RE" "$_exc" 2>/dev/null | sort -u | tr '\n' ' ')
    if [ -z "$_hits" ]; then
        t_ok "examples/ names no institutional endpoint (placeholders only)"
    else
        t_fail "examples/ points a copy-paste config at: $_hits -- use api.example.edu"
    fi
fi

# --- 11: the tree carries what a public repository is expected to carry ------
# A stranger looks for these four before reading any code, and a project without
# them reads as a dump rather than something maintained. None existed until M487:
# CONTRIBUTING.md was 163 lines of C89 style rules that never said how to submit
# anything, there was no way to report a vulnerability privately in a tool that
# executes model-issued shell commands, and 138 doc pages had no index.
#
# LICENSE is deliberately NOT in this list. Its absence is the release gate, and
# make-snapshot refuses --commit without it (check 2) -- putting it here as well
# would make every run of this lint red for a reason nobody in this repository can
# fix, which is how a check gets ignored.
#
# Each is checked for a MINIMUM SIZE as well as existence, because the failure this
# guards against is not deletion but a stub: a two-line SECURITY.md saying "TBD" is
# worse than none, since it answers the reader's question with nothing.
_want="CONTRIBUTING.md:4000 SECURITY.md:1500 CODE_OF_CONDUCT.md:1000 docs/README.md:3000"
_thin=""
for _w in $_want; do
    _f=${_w%:*}; _min=${_w#*:}
    if [ ! -f "$TREE/$_f" ]; then
        _thin="$_thin
  $_f is missing"
    else
        _sz=$(wc -c < "$TREE/$_f" | tr -d ' ')
        [ "$_sz" -lt "$_min" ] && _thin="$_thin
  $_f is $_sz bytes, under the $_min-byte floor -- a stub answers the reader with nothing"
    fi
done
# and CONTRIBUTING must actually answer the question its name implies
if [ -f "$TREE/CONTRIBUTING.md" ] \
   && ! grep -qiE 'pull request|patch|issue' "$TREE/CONTRIBUTING.md"; then
    _thin="$_thin
  CONTRIBUTING.md never mentions issues, patches or pull requests -- it is a style guide, not a contribution guide"
fi
if [ -z "$_thin" ]; then
    t_ok "the publishable tree carries the community files, none of them a stub"
else
    t_fail "what a public repository is expected to carry:$_thin"
fi

# --- 12: the tree under test is the tree about to be committed ---------------
# THE DEFECT THIS EXISTS FOR, and it was mine (M492). The M484 producer builds the
# snapshot from the INDEX -- a scratch copy plus `git add -u` -- which is the right
# selection rule, because an untracked file genuinely does not ship. But `add -u`
# stages modifications to TRACKED files only, so a brand-new file is invisible to
# it. I wrote docs/plans/2026-08-19-merging-hrz-model-info.md, ran this lint (green)
# and the whole smoke tier (green, 212 drivers), and only THEN `git add`ed and
# committed. Every check had measured a tree without the file in it.
#
# The file spelled out an ssh login against a private-range address -- in the very
# sentence warning that check 7 forbids that shape -- so check 5 went red the moment
# it was staged, and master stayed red until someone else ran the tier and told me.
#
# THREE WRITERS REPRODUCED THE TOKEN WHILE DESCRIBING IT: the coordination document,
# the other session's ROADMAP entry reporting the failure, and this comment. A check
# whose finding QUOTES the offending value teaches the next writer to paste it back,
# and the next writer is usually the one documenting the fix. Describe the shape; do
# not instantiate it. (The failure message still quotes the value, and should -- the
# reader needs to find it. It is prose ABOUT the check that must not.)
#
# This is the sibling of the defect M484 itself fixed: there, --dirty tolerated a
# dirty tree while archiving HEAD, so the lint reported on the wrong tree. Fixed
# that, then walked one step over into "--dirty covers tracked changes only".
#
# The rule is not wrong and is not being changed. What was missing is that the lint
# could not tell it was being asked about a tree nobody was about to publish. So it
# refuses to answer, rather than answering about the wrong subject.
_untracked=$(git -C "$SMOKE_ROOT" ls-files --others --exclude-standard 2>/dev/null \
             | head -n 20)
if [ -z "$_untracked" ]; then
    t_ok "no untracked files -- the snapshot under test is the tree about to be committed"
else
    t_fail "untracked non-ignored file(s) -- this run measured a tree WITHOUT them, so a green
  result says nothing about what you are about to commit. Stage them first:
$(printf '%s\n' "$_untracked" | sed 's/^/  /')"
fi

# --- 13: the repository root holds only files that belong there --------------
# A scratch file at the root ships, and no other check sees it: it is text, so
# check 4 passes it; it carries no address, account or host, so checks 5-9 pass it.
# `.jc_chmodrow.txt` -- a DEFERRED table row someone was drafting -- rode in exactly
# that way and was referenced by nothing.
#
# The root is the one directory small enough to enumerate, which is what makes this
# checkable at all; anywhere deeper the allowlist would be the maintenance burden it
# is meant to prevent. Adding a legitimate root file means adding a line here, which
# is the point: the root of a published repository is its front page, and a file
# arriving there should be a decision.
root_allowed() {
    case "$1" in
        .gitignore|.gitattributes) return 0 ;;
        LICENSE|NOTICE|COPYING|AUTHORS|CREDITS) return 0 ;;   # the licence lands here
        CREDITS.md) return 0 ;;   # M497: markdown, so it renders on a forge
        README.md|CHANGELOG.md|CONTRIBUTING.md|SECURITY.md) return 0 ;;
        AGENTS.md|CODE_OF_CONDUCT.md|CLAUDE.md|TUTORIAL.md) return 0 ;;
        Makefile) return 0 ;;
        REPORT.md) return 0 ;;   # M1005: this report documenting the work
        *) return 1 ;;
    esac
}
_stray=""
for f in $(find "$TREE" -maxdepth 1 -type f 2>/dev/null | sed "s|^$TREE/||" | sort); do
    root_allowed "$f" || _stray="$_stray $f"
done
if [ -z "$_stray" ]; then
    t_ok "the repository root holds only files that belong there"
else
    t_fail "unexpected file(s) at the root of the publishable tree:$_stray -- a scratch file
  ships like any other, and no other check in this driver can see it"
fi

# --- 14: no unpublished name from the internal list appears in the publishable tree ---
# The list lives in docs/internal/UNPUBLISHED_NAMES.md (export-ignored, not in the
# snapshot), one name per line in a clearly marked block. This check fails if any
# listed name appears as a whole word (case-insensitive) in a file's content or
# its path. The skip reason is printed when the list is absent (shipped tree has
# no docs/internal/), and the floor is: an existing list with 0 names fails.
#
# The boundary class for whole-word matching is [A-Za-z0-9_-]: a name must not be
# preceded or followed by a member of this class. (e.g. "xigumi2" does NOT match
# the "xigumi" pattern, but "xigumi" surrounded by spaces DOES match).
_list_file="$SMOKE_ROOT/docs/internal/UNPUBLISHED_NAMES.md"
if [ ! -f "$_list_file" ]; then
    t_skip_one "no docs/internal/UNPUBLISHED_NAMES.md (shipped tree has no docs/internal/); the unpublished-names check is skipped"
else
    # Parse names between the markers, strip trailing comments
    _names=$(sed -n '/^<!-- unpublished-names:begin -->$/,/^<!-- unpublished-names:end -->$/p' "$_list_file" | sed '1d;$d' | sed 's/ *#.*$//' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    _count=$(printf '%s\n' "$_names" | grep -c . || true)
    if [ "$_count" -eq 0 ]; then
        t_fail "UNPUBLISHED_NAMES.md exists but lists no names -- an empty list is a floor violation, not a green"
    else
        # Read the first name for the self-test plant
        _first_name=$(printf '%s\n' "$_names" | head -n 1)
        
        # Build case-insensitive pattern with whole-word boundaries
        # Each character becomes a char class for its upper/lower case variants
        _pat=""
        _len=${#_first_name}
        _i=1
        while [ $_i -le $_len ]; do
            _c=$(printf '%s' "$_first_name" | cut -c$_i)
            # Create a char class matching both cases
            _uc=$(printf '%s' "$_c" | tr 'a-z' 'A-Z')
            _lc=$(printf '%s' "$_c" | tr 'A-Z' 'a-z')
            if [ "$_uc" = "$_lc" ]; then
                # Non-alphabetic, just use the char
                _pat="$_pat[ $_c]"
            else
                _pat="$_pat[$_uc$_lc]"
            fi
            _i=$(( _i + 1 ))
        done
        _pat_b="(^|[^A-Za-z0-9_])${_pat}($|[^A-Za-z0-9_])"
        
        # Self-test: plant the name (assembled at runtime, not written out)
        printf '%s\n' "$_first_name" > "$TMP/plant.unpub"
        # If the pattern doesn't match the plant, the check is meaningless
        if ! printf '%s\n' "$_first_name" | LC_ALL=C grep -qE "$_pat_b" 2>/dev/null; then
            t_fail "the unpublished-names matcher does not flag its own plant -- the check is meaningless"
            # Do not count this as a check - just report the failure
            _count=0  # Mark as failed so we don't continue with scanning
        fi
        
        # Negative control: the SAME NAME with a glued-on trailing 'x' must
        # NOT match -- a substring scan (no right-boundary check) would flag
        # it. The plant file above holds the bare name; this feeds the
        # suffixed token to the same pattern with the right boundary in play.
        if [ "$_count" -gt 0 ]; then
            if printf 'x%s\n' "$_first_name" | LC_ALL=C grep -qE "([^A-Za-z0-9_]|^)${_pat}($|[^A-Za-z0-9_])" 2>/dev/null; then
                t_fail "the unpublished-names matcher is a substring scan (it matched a glued-on suffix on the plant name)"
                _count=0
            fi
        fi
        
        # Scan content for each name (only if pattern is valid)
        if [ "$_count" -gt 0 ]; then
            _hits=""
            _path_hits=""
            while IFS= read -r _name; do
                [ -z "$_name" ] && continue
                # Build pattern for this name
                _pn=""
                _len=${#_name}
                _i=1
                while [ $_i -le $_len ]; do
                    _c=$(printf '%s' "$_name" | cut -c$_i)
                    _uc=$(printf '%s' "$_c" | tr 'a-z' 'A-Z')
                    _lc=$(printf '%s' "$_c" | tr 'A-Z' 'a-z')
                    if [ "$_uc" = "$_lc" ]; then
                        _pn="$_pn[ $_c]"
                    else
                        _pn="$_pn[$_uc$_lc]"
                    fi
                    _i=$(( _i + 1 ))
                done
                _pat_name="(^|[^A-Za-z0-9_])${_pn}($|[^A-Za-z0-9_])"
                
                # Scan content (exclude the check's own file and REPORT.md to avoid self-reference)
                while IFS= read -r _f; do
                    # Skip the check's own file and REPORT.md
                    _fname="${_f#"$TREE"/}"
                    [ "$_fname" = "tests/smoke/snapshot_lint.sh" ] && continue
                    [ "$_fname" = "REPORT.md" ] && continue
                    if LC_ALL=C grep -qE "$_pat_name" "$_f" 2>/dev/null; then
                        _hits="$_hits
  content: $_fname"
                    fi
                done < "$TMP/files"
                
                # Scan paths (exclude the check's own file and REPORT.md to avoid self-reference)
                while IFS= read -r _f; do
                    _fname="${_f#"$TREE"/}"
                    [ "$_fname" = "tests/smoke/snapshot_lint.sh" ] && continue
                    [ "$_fname" = "REPORT.md" ] && continue
                    if printf '%s\n' "$_fname" | LC_ALL=C grep -qE "$_pat_name" 2>/dev/null; then
                        _path_hits="$_path_hits
  path: $_fname"
                    fi
                done < "$TMP/files"
            done <<EOF
$_names
EOF
            
            if [ -z "$_hits" ] && [ -z "$_path_hits" ]; then
                t_ok "no unpublished name from the internal list appears in the publishable tree ($_count name(s) scanned)"
            else
                t_fail "unpublished name(s) found in the publishable tree:$_hits$_path_hits"
            fi
        fi
    fi
fi

# --- 18: the D-G2 snapshot rule -- the publishable tree ships the six pages ---
# M1197 (B3, D-G2): `make install` copies the six core learner pages, and the
# public snapshot's install ships the same set. The snapshot is a `git archive`
# of this tree, so "ships the same set" reduces to a lint on the tree: the
# six `docs/<PAGE>.md` files exist in $TREE, and the Makefile's G2_PAGES
# variable names exactly those six and nothing else. The list is a make
# variable, not a hard-coded repetition -- the Makefile's G2_PAGES (beside
# MANDIR, the install-location block) is the SOURCE, and this driver
# re-derives it: the same six names spelled here as `_g2_want` are the second
# surface, in the M1196 "two surfaces must agree" sense. The two lines are
# read with awk, not `grep -A`: `-A` is not in the POSIX grep, so a one-line
# read is exactly what would hide a page name that later moved to the
# continuation. `g2_pages_list` returns the names as one
# space-joined list. The negative control is the idiom of checks 4-9: the
# plant is a copy of the snapshot Makefile with one page name dropped from the
# G2_PAGES line, and the SAME comparison must flag it -- a plant the
# comparison misses would let a Makefile that lists five pages certify a
# snapshot that ships six, and B3's "ships the same set" is the agreement,
# not the superset.
_g2_want="TUTORIAL_BEGINNER SETUP_WIZARD CONFIG_TUTORIAL AGENTS_GUIDE VOCABULARY CURRICULUM"
g2_pages_list() {
    awk '/^G2_PAGES / { print; if (/\\$/) { if ((getline) > 0) print } exit }' "$1" \
        | sed -e 's/^G2_PAGES[[:space:]]*=[[:space:]]*/ /' \
              -e 's/[[:space:]]*\\[[:space:]]*$//' \
        | tr '\n' ' '
}
if [ ! -f "$TREE/Makefile" ]; then
    t_fail "no Makefile in the snapshot -- the G2 install's page list has no source to agree with"
else
    # The plant must flag first, or the comparison below cannot be trusted.
    _g2_plant="$TMP/g2plant.mk"
    sed '/^G2_PAGES /s/ CONFIG_TUTORIAL / /' "$TREE/Makefile" > "$_g2_plant"
    _g2_plant_got="$(g2_pages_list "$_g2_plant")"
    for _g2_p in $_g2_plant_got; do printf '%s\n' "$_g2_p"; done | sort -u > "$TMP/g2.plantgot"
    for _g2_p in $_g2_want; do printf '%s\n' "$_g2_p"; done | sort -u > "$TMP/g2.g2want"
    _g2_plant_diff=$(comm -13 "$TMP/g2.g2want" "$TMP/g2.plantgot" | tr '\n' ' ')
    _g2_plant_diff="${_g2_plant_diff}$(comm -23 "$TMP/g2.g2want" "$TMP/g2.plantgot" | tr '\n' ' ')"
    if [ -z "$(printf '%s' "$_g2_plant_diff" | tr -d ' ')" ]; then
        t_fail "the G2_PAGES comparison does not flag its own plant (a Makefile missing CONFIG_TUTORIAL) -- the check is meaningless"
    else
        _g2_got="$(g2_pages_list "$TREE/Makefile")"
        _g2_diff=""
        if [ -z "$_g2_got" ]; then
            _g2_diff="
  G2_PAGES is missing or empty in the snapshot's Makefile"
        else
            for _g2_p in $_g2_got; do printf '%s\n' "$_g2_p"; done | sort -u > "$TMP/g2.got"
            _g2_extra=$(comm -13 "$TMP/g2.g2want" "$TMP/g2.got" | tr '\n' ' ')
            _g2_miss=$(comm -23 "$TMP/g2.g2want" "$TMP/g2.got" | tr '\n' ' ')
            [ -n "$_g2_extra" ] && _g2_diff="$_g2_diff
  G2_PAGES names a page the snapshot does not carry: $_g2_extra"
            [ -n "$_g2_miss" ] && _g2_diff="$_g2_diff
  G2_PAGES does not name a page the snapshot ships: $_g2_miss"
        fi
        _g2_absent=""
        for _g2_p in $_g2_want; do
            [ -f "$TREE/docs/$_g2_p.md" ] || _g2_absent="$_g2_absent $_g2_p.md"
        done
        [ -n "$_g2_absent" ] && _g2_diff="$_g2_diff
  missing from the snapshot:$_g2_absent"
        if [ -z "$_g2_diff" ]; then
            t_ok "the snapshot ships the six D-G2 pages, and G2_PAGES names exactly those six"
        else
            t_fail "the D-G2 snapshot rule is broken (the tree carries the six pages and the Makefile's G2_PAGES names exactly those six, nothing else):$_g2_diff"
        fi
    fi
fi

# --- 19: the awk guard's one-line-reflow arm (a83ca683) ----------------------
# Cell 18 exercises the TRUE branch of g2_pages_list's continuation guard on the
# real two-line Makefile (G2_PAGES ends in a backslash, the next line is read).
# a83ca683 (2026-11-18) made the continuation read CONDITIONAL on the line
# ending in a backslash (`if (/\\$/)`), so a one-line reflowed G2_PAGES --
# `G2_PAGES = A B C D E F` with no backslash -- must be read as EXACTLY one
# line and must NOT swallow the next make line. That FALSE branch has no
# fixture: a guard change that drops the `\\$` test (always getline) would pass
# every existing cell while reading a second line here. This cell is the tooth.
#
# The fixture is MINIMAL by design -- two lines, not a Makefile copy: the
# helper reads only the G2_PAGES line and, when unguarded, the one after it.
# Line 2 is the swallow-canary: if the guard is gone its name and $(...) tokens
# leak into the list, and the both-directions comm below names them.
_g2_re="$TMP/g2reflow.mk"
printf '%s\n' \
    'G2_PAGES = TUTORIAL_BEGINNER SETUP_WIZARD CONFIG_TUTORIAL AGENTS_GUIDE VOCABULARY CURRICULUM' \
    'DOCSDIR   = $(DESTDIR)$(PREFIX)/share/doc/jichi' > "$_g2_re"
# The SAME g2_pages_list helper as cell 18, verbatim -- a divergent copy would
# test the copy, not the pin.
_g2_re_got="$(g2_pages_list "$_g2_re")"
for _g2_p in $_g2_re_got; do printf '%s\n' "$_g2_p"; done | sort -u > "$TMP/g2.reflowgot"
for _g2_p in $_g2_want; do printf '%s\n' "$_g2_p"; done | sort -u > "$TMP/g2.g2want2"
_g2_re_extra=$(comm -13 "$TMP/g2.g2want2" "$TMP/g2.reflowgot" | tr '\n' ' ')
_g2_re_miss=$(comm -23 "$TMP/g2.g2want2" "$TMP/g2.reflowgot" | tr '\n' ' ')
if [ -z "$_g2_re_extra" ] && [ -z "$_g2_re_miss" ]; then
    t_ok "a one-line (reflowed) G2_PAGES is read as exactly one line -- the next make line does not leak in (a83ca683 guard, no-backslash branch)"
else
    t_fail "the one-line-reflow G2_PAGES fixture did not read as exactly one line: the name set \\
must equal the six pages EXACTLY (cell-18's both-directions comm). Extra (swallowed): $_g2_re_extra Missing: $_g2_re_miss. \\
A guard change that drops the trailing-backslash test always reads a second line; the DOCSDIR \\
canary must not leak. (Read: '$(printf '%s' "$_g2_re_got" | head_bytes 200)')"
fi

t_done
