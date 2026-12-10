#!/bin/sh
# smoke lint: a script that makes a shipped tree a git repository adds EVERY file
# (the review of 2026-11-24, P84; supervisor/0065).
#
# WHY THIS EXISTS. Five tracked files of this tree lie under paths that its own
# .gitignore ignores (agent definitions and one command below .jichi/). In the
# development repository they are tracked, so nothing is wrong. A script that ships
# the tree somewhere else and runs `git init && git add -A` there makes a NEW
# repository, in which those files are untracked AND ignored: a plain `add -A`
# leaves them out. The four BSD and illumos rigs were fixed for this (`add -A -f`).
# The device rig was not, and the Pi 500 row of the 0.15.1 verification read 572
# pages where the floor is 576. The audit that followed found the same line in
# scripts/make-snapshot.sh --commit, the script that makes the PUBLIC first commit:
# measured, it committed 2780 of 2785 files.
#
# UNIVERSE -- scripts/*.sh that contain, outside comments, both a `git init` that
# is not `--bare` and an `add -A`. Today six: make-snapshot.sh, tier-b-device.sh,
# tier-v-bsd.sh, tier-v-illumos.sh, tier-v-netbsd.sh, tier-v-openbsd.sh.
#   1  the universe is found (floor 6; the names are printed)
#   2  every `add -A` in it, outside comments, carries -f
#   3  the fault is real HERE, by effect: in a fresh repository made from this
#      tree's tracked files, `add -A` leaves out exactly the files that
#      `git ls-files -ci --exclude-standard` names, at least one, and `add -A -f`
#      leaves out none. Not run where this tree is not a git checkout (a shipped
#      tree): the check then says so and passes.
# NOT CHECKED -- that a script ships the tree it should; whether a device has git.
# Compiles nothing and runs no jichi (hence *_lint.sh).
. "$(dirname "$0")/_smoke.sh"

t_plan 3
tmp=$(smoke_tmp)
SC="$SMOKE_ROOT/scripts"
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# --- the universe -------------------------------------------------------------
: > "$tmp/universe"
for f in "$SC"/*.sh; do
    [ -f "$f" ] || continue
    sed 's/^[[:space:]]*#.*//' "$f" > "$tmp/code"
    if "$G" 'git init' "$tmp/code" | "$G" -v -q -e '--bare' \
       && "$G" -q -e 'add -A' "$tmp/code"; then
        basename "$f" >> "$tmp/universe"
    fi
done
n=$("$G" -c . "$tmp/universe")

# --- 1: found ------------------------------------------------------------------
if [ "$n" -ge 6 ]; then
    t_ok "$n scripts make a shipped tree a repository: $(tr '\n' ' ' < "$tmp/universe" | sed 's/ $//')"
else
    t_fail "only $n script(s) found that run git init and add -A (want >= 6): $(tr '\n' ' ' < "$tmp/universe").
A floor that is not met means the search broke, and then check 2 would pass
over nothing."
fi

# --- 2: every add -A there forces ------------------------------------------------
bad=""
while read -r b; do
    [ -n "$b" ] || continue
    sed 's/^[[:space:]]*#.*//' "$SC/$b" > "$tmp/code"
    _plain=$("$G" -n -e 'add -A' "$tmp/code" | "$G" -v -e 'add -A -f' | cut -d: -f1 | tr '\n' ',' | sed 's/,$//')
    [ -z "$_plain" ] || bad="$bad $b:$_plain"
done < "$tmp/universe"
if [ -z "$bad" ]; then
    t_ok "every add -A in those $n scripts carries -f"
else
    t_fail "add -A without -f (script:line):$bad
In a fresh repository the tree's tracked-but-ignored files are untracked and
ignored, and a plain add -A leaves them out. Write: add -A -f."
fi

# --- 3: the fault is real here, by effect ------------------------------------------
if ! command -v git > /dev/null 2>&1 \
   || ! git -C "$SMOKE_ROOT" rev-parse --git-dir > /dev/null 2>&1; then
    t_ok "(not a git checkout, or no git: the by-effect check was NOT RUN here)"
else
    want=$(git -C "$SMOKE_ROOT" ls-files -ci --exclude-standard | "$G" -c .)
    mkdir "$tmp/ship"
    git -C "$SMOKE_ROOT" archive HEAD | (cd "$tmp/ship" && tar -xf -)
    all=$(cd "$tmp/ship" && find . -type f | "$G" -c .)
    plain=$(cd "$tmp/ship" && git init -q . > /dev/null 2>&1 \
        && git -c user.email=bench@invalid -c user.name=bench add -A > /dev/null 2>&1 \
        && git ls-files | "$G" -c .)
    forced=$(cd "$tmp/ship" \
        && git -c user.email=bench@invalid -c user.name=bench add -A -f > /dev/null 2>&1 \
        && git ls-files | "$G" -c .)
    if [ "$want" -ge 1 ] && [ "$((all - plain))" -eq "$want" ] && [ "$forced" -eq "$all" ]; then
        t_ok "in a fresh repository of this tree's $all tracked files, add -A leaves out $want (the tracked-but-ignored ones) and add -A -f leaves out none"
    else
        t_fail "by effect: $all files shipped, $plain after add -A, $forced after add -A -f, and git names $want tracked-but-ignored file(s). Expected: $want >= 1, add -A short by exactly $want, add -A -f short by none.
If $want is 0 the tree no longer has such files, and this lint's reason is gone: say so in its header before changing the check."
    fi
fi

t_done
