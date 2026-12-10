#!/bin/sh
# smoke lint: every relative Markdown link in docs/reading/ and docs/plans/
# resolves (M1295, the course's L7: "No lint checks Markdown links in
# docs/reading/ or docs/plans/").
#
# THE RULE (notes/M1295.md). For every [text](target) in the .md files under
# docs/reading/ and docs/plans/:
#   * a target that starts with a scheme (^[a-z][a-z0-9+.-]*: -- http:, https:,
#     mailto: ...) or is a pure in-page anchor (^#) is SKIPPED, not checked;
#   * the path part (up to the first #), resolved against the file the link
#     sits in, must exist; a target ending in / is a DIRECTORY and must exist
#     as one, otherwise it is a FILE;
#   * the anchor part (after the #) must resolve in the target file by EITHER
#     an explicit <a id="ANCHOR"> marker (the convention docs/DEFERRED.md and
#     docs/DECISIONS.md use) OR a GITHUB heading slug: lowercase, drop
#     backticks, * and _, drop .,;:!? and quote-paren and #, collapse
#     whitespace, trim, spaces -> hyphens. BOTH routes are required: the
#     run-0203 census's slug-only first pass mis-flagged 33 real anchors that
#     carry an explicit <a id>, so a slug-only resolver is not this driver.
#
# FLOOR (M295: two empty sets agree, so a broken extraction must fail the
# floor, not the links). The population was measured 2026-12-06 at the
# e4e9b1e64 head: 119 .md files, 624 ](...) occurrences, 597+ relative links (596 since REL-0160b: two links into the export-ignored docs/internal/ became plain text, 2026-12-07)
# checked. The universe is enumerated two ways and reconciled: find for the
# files, and an independent grep -oE occurrence count for the rows the parser
# emits -- if the two disagree, the parser, not the links, is broken.
#
# NOT CHECKED (M305): the link TEXT, the anchor's MEANING, and whether the
# target is the RIGHT file. A README.md that exists is a pass even if it is
# the wrong README.
#
# CELLS (red first: cells 2 and 3 were shown red with the resolver
# incomplete, before it was wired -- the report quotes the lines):
#   1  the real tree: the floor holds and nothing is unresolved (the GREEN
#      arm over the clean population)
#   2  a planted broken FILE (no-such.md) is reported unresolved -- the tooth
#      for the file arm
#   3  a planted missing ANCHOR (real.md#no-such-anchor) is reported -- the
#      tooth for the anchor arm
#   4  both anchor routes are honoured (<a id="x"> and the slug of "## Y Z"),
#      so cell 3 is not green-while-blind
#   5  a directory link (trailing /) passes when the dir exists, fails when
#      it does not
#   6  scheme and pure-# links are skipped, not checked, and cannot red this
#      driver
#
# Runs no jichi and compiles nothing (hence *_lint.sh). The reference shape is
# the Python link-check.py of the 2026-10-17 hardening review, ported to this
# tier's POSIX sh (the smoke tier is Python-free).
. "$(dirname "$0")/_smoke.sh"

t_plan 6
tmp=$(smoke_tmp)

# Guarded grep (portability_lint 36): a system without the merged /usr
# (Debian 9) has no /usr/bin/grep; the bare path would make the condition
# false and the lints print green while inert.
G=/usr/bin/grep
[ -x "$G" ] || G=grep

# md_rows ROOT OUT -- every ](target) occurrence under ROOT's docs/reading and
# docs/plans, one row per line: "file<TAB>line<TAB>class<TAB>target", with the
# file path ROOT-relative. class S = SKIPPED (a scheme, or a pure in-page #),
# C = CHECKED (a relative path, with or without an anchor).
md_rows() {
    _r_root=$1; _r_out=$2
    : > "$_r_out"
    ( cd "$_r_root" && find docs/reading docs/plans -type f -name '*.md' 2>/dev/null | sort ) |
    while IFS= read -r _r_f; do
        "$G" -nE '\]\([^)]+\)' "$_r_root/$_r_f" 2>/dev/null |
        while IFS= read -r _r_ln; do
            _r_n=${_r_ln%%:*}
            _r_rest=${_r_ln#*:}
            while :; do
                case $_r_rest in
                    *']('*')'*)
                        _r_rest=${_r_rest#*']('}
                        _r_t=${_r_rest%%)*}
                        _r_rest=${_r_rest#*)}
                        _r_cls=C
                        case $_r_t in
                            '#') _r_cls=S ;;  # a bare # is a pure in-page anchor: SKIPPED, not checked
                            '#'*) _r_cls=S ;;
                            [a-z]*)
                                if printf '%s\n' "$_r_t" | "$G" -E -q '^[a-z][a-z0-9+.-]*:'; then
                                    _r_cls=S
                                fi ;;
                        esac
                        printf '%s\t%s\t%s\t%s\n' "$_r_f" "$_r_n" "$_r_cls" "$_r_t" >> "$_r_out"
                        ;;
                    *) break ;;
                esac
            done
        done
    done
}

# md_slug FILE ANCHOR -- true when ANCHOR is the GITHUB heading slug of some
# heading in FILE: lowercase; drop backticks, * and _; drop .,;:!? and
# quote-paren and #; collapse whitespace; trim; spaces -> hyphens.
md_slug() {
    awk -v q="'" -v want="$2" '
        function slug(h) {
            h = tolower(h)
            gsub(/`|\*|_/, "", h)
            gsub(/[.,;:!?#]/, "", h)
            gsub(q, "", h)
            gsub(/\(/, "", h)
            gsub(/\)/, "", h)
            gsub(/[ \t]+/, " ", h)
            sub(/^ /, "", h)
            sub(/ $/, "", h)
            gsub(/ /, "-", h)
            return h
        }
        /^[ \t]*#/ {
            h = $0
            sub(/^[ \t]*#+/, "", h)
            sub(/[ \t]*#*[ \t]*$/, "", h)
            if (slug(h) == want) { found = 1; exit }
        }
        END { exit found ? 0 : 1 }
    ' "$1"
}

# md_check ROOT ROWS BAD -- resolve every C row; each unresolved link appends
# "file:line: unresolved target" to BAD. The file is resolved against the
# LINKING file's directory; the anchor by the explicit <a id> route OR the
# GitHub heading-slug route (cell 4 holds both routes and cell 3 holds the
# missing-anchor red).
md_check() {
    _c_root=$1; _c_rows=$2; _c_bad=$3
    : > "$_c_bad"
    while IFS="$(printf '\t')" read -r _c_f _c_n _c_cls _c_t; do
        [ "$_c_cls" = C ] || continue
        # the path part is up to (and excluding) the first #; the anchor part
        # is the rest, minus its leading # (a target with no # has none)
        _c_path=${_c_t%%#*}
        _c_anc=${_c_t#*"$_c_path"}
        case $_c_anc in
            '#'*) _c_anc=${_c_anc#'#'} ;;
            *) _c_anc='' ;;
        esac
        # the link is relative to the page it sits in
        _c_linkdir=${_c_f%/*}
        _c_target="$_c_root/$_c_linkdir/$_c_path"
        case $_c_path in
            */)
                # trailing / is a DIRECTORY: it must exist as one
                [ -d "$_c_target" ] || { printf '%s:%s: unresolved %s\n' "$_c_f" "$_c_n" "$_c_t" >> "$_c_bad"; continue; }
                # a directory holds no anchors; one on a dir target is a broken link
                [ -n "$_c_anc" ] && printf '%s:%s: unresolved %s\n' "$_c_f" "$_c_n" "$_c_t" >> "$_c_bad"
                continue ;;
            *)
                # otherwise it is a FILE
                [ -f "$_c_target" ] || { printf '%s:%s: unresolved %s\n' "$_c_f" "$_c_n" "$_c_t" >> "$_c_bad"; continue; } ;;
        esac
        [ -n "$_c_anc" ] || continue
        # route 1: the explicit <a id="ANCHOR"> marker (DEFERRED.md/DECISIONS.md
        # convention); route 2: the GitHub heading slug. EITHER resolves.
        if "$G" -qF "a id=\"$_c_anc\"" "$_c_target" || md_slug "$_c_target" "$_c_anc"; then
            continue
        fi
        printf '%s:%s: unresolved %s\n' "$_c_f" "$_c_n" "$_c_t" >> "$_c_bad"
    done < "$_c_rows"
}

# --- 1: the real tree: the floor holds, nothing unresolved --------------------
md_rows "$SMOKE_ROOT" "$tmp/real.rows"
c1_files=$(find "$SMOKE_ROOT/docs/reading" "$SMOKE_ROOT/docs/plans" -type f -name '*.md' 2>/dev/null | wc -l | tr -d '[:space:]')
c1_occ=$(find "$SMOKE_ROOT/docs/reading" "$SMOKE_ROOT/docs/plans" -type f -name '*.md' -exec grep -oE '\]\([^)]+\)' {} + 2>/dev/null | wc -l | tr -d '[:space:]')
c1_rows=$(wc -l < "$tmp/real.rows" | tr -d '[:space:]')
c1_checked=$(awk -F'\t' '$3 == "C"' "$tmp/real.rows" | wc -l | tr -d '[:space:]')
c1_skip=$(awk -F'\t' '$3 == "S"' "$tmp/real.rows" | wc -l | tr -d '[:space:]')
md_check "$SMOKE_ROOT" "$tmp/real.rows" "$tmp/real.bad"
c1_bad=$(wc -l < "$tmp/real.bad" | tr -d '[:space:]')
if [ "$c1_files" -ge 119 ] && [ "$c1_checked" -ge 596 ] && [ "$c1_rows" -eq "$c1_occ" ] && [ "$c1_bad" -eq 0 ]; then
    t_ok "C1: real tree: $c1_files files (floor 119), $c1_occ occurrences, $c1_checked checked (floor 596), $c1_skip skipped, 0 unresolved"
else
    t_fail "C1: real tree off the floor or unresolved (files=$c1_files floor 119, occurrences=$c1_occ, parser rows=$c1_rows, checked=$c1_checked floor 596, skipped=$c1_skip, unresolved=$c1_bad) -- the extraction or the population moved:
$(head -n 5 "$tmp/real.bad" 2>/dev/null)"
fi

# --- 2: a planted broken FILE is reported and fails ---------------------------
c2=$tmp/fx2
mkdir -p "$c2/docs/reading" "$c2/docs/plans"
printf '# A\n\nSee [missing](no-such.md) and [real](real.md).\n' > "$c2/docs/reading/a.md"
printf '# Real\n\ntext\n' > "$c2/docs/reading/real.md"
md_rows "$c2" "$tmp/fx2.rows"
md_check "$c2" "$tmp/fx2.rows" "$tmp/fx2.bad"
c2_bad=$(wc -l < "$tmp/fx2.bad" | tr -d '[:space:]')
if [ "$c2_bad" -eq 1 ] && "$G" -qF 'a.md:3: unresolved no-such.md' "$tmp/fx2.bad"; then
    t_ok "C2: the planted broken FILE is reported and would fail the check: $(head -n 1 "$tmp/fx2.bad")"
else
    t_fail "C2: the planted broken FILE (no-such.md) was not reported (unresolved=$c2_bad, want exactly one: a.md:3: unresolved no-such.md):
$(head -n 5 "$tmp/fx2.bad" 2>/dev/null)"
fi

# --- 3: a planted missing ANCHOR is reported and fails ------------------------
c3=$tmp/fx3
mkdir -p "$c3/docs/reading" "$c3/docs/plans"
printf '# B\n\nSee [anchor](real.md#no-such-anchor).\n' > "$c3/docs/reading/b.md"
printf '# Real\n\n<a id="ok"></a>\n' > "$c3/docs/reading/real.md"
md_rows "$c3" "$tmp/fx3.rows"
md_check "$c3" "$tmp/fx3.rows" "$tmp/fx3.bad"
c3_bad=$(wc -l < "$tmp/fx3.bad" | tr -d '[:space:]')
if [ "$c3_bad" -eq 1 ] && "$G" -qF 'b.md:3: unresolved real.md#no-such-anchor' "$tmp/fx3.bad"; then
    t_ok "C3: the planted missing ANCHOR is reported and would fail the check: $(head -n 1 "$tmp/fx3.bad")"
else
    t_fail "C3: the planted missing ANCHOR (real.md#no-such-anchor) was not reported (unresolved=$c3_bad, want exactly one: b.md:3: unresolved real.md#no-such-anchor) -- the anchor arm is blind:
$(head -n 5 "$tmp/fx3.bad" 2>/dev/null)"
fi

# --- 4: both anchor routes are honoured (cell 3 is not green-while-blind) -----
c4=$tmp/fx4
mkdir -p "$c4/docs/reading" "$c4/docs/plans"
printf '# C\n\nSee [x](real.md#x) and [yz](h2.md#y-z).\n' > "$c4/docs/reading/c.md"
printf '# Real\n\n<a id="x"></a>\n' > "$c4/docs/reading/real.md"
printf '# H2\n\n## Y Z\n\ntext\n' > "$c4/docs/reading/h2.md"
md_rows "$c4" "$tmp/fx4.rows"
md_check "$c4" "$tmp/fx4.rows" "$tmp/fx4.bad"
c4_checked=$(awk -F'\t' '$3 == "C"' "$tmp/fx4.rows" | wc -l | tr -d '[:space:]')
c4_bad=$(wc -l < "$tmp/fx4.bad" | tr -d '[:space:]')
if [ "$c4_checked" -eq 2 ] && [ "$c4_bad" -eq 0 ]; then
    t_ok "C4: both anchor routes resolve: real.md#x by its <a id=\"x\"> marker and h2.md#y-z by the slug of the heading '## Y Z' ($c4_checked checked, 0 unresolved)"
else
    t_fail "C4: the anchor routes mis-resolve (checked=$c4_checked want 2, unresolved=$c4_bad want 0):
$(head -n 5 "$tmp/fx4.bad" 2>/dev/null)"
fi

# --- 5: a directory link (trailing /) passes when the dir exists, fails when it does not ---
c5=$tmp/fx5
mkdir -p "$c5/docs/reading/sub" "$c5/docs/plans"
printf '# D\n\nSee [dir](sub/) and [gone](missing/).\n' > "$c5/docs/reading/d.md"
md_rows "$c5" "$tmp/fx5.rows"
md_check "$c5" "$tmp/fx5.rows" "$tmp/fx5.bad"
c5_bad=$(wc -l < "$tmp/fx5.bad" | tr -d '[:space:]')
if [ "$c5_bad" -eq 1 ] && "$G" -qF 'd.md:3: unresolved missing/' "$tmp/fx5.bad" \
    && ! "$G" -qF 'sub/' "$tmp/fx5.bad"; then
    t_ok "C5: the directory link resolves: sub/ (which exists) passes, missing/ (which does not) is reported: $(head -n 1 "$tmp/fx5.bad")"
else
    t_fail "C5: the directory links mis-resolve (unresolved=$c5_bad, want exactly one: d.md:3: unresolved missing/, and sub/ must not be flagged):
$(head -n 5 "$tmp/fx5.bad" 2>/dev/null)"
fi

# --- 6: scheme and pure-# links are skipped, not checked ----------------------
c6=$tmp/fx6
mkdir -p "$c6/docs/reading" "$c6/docs/plans"
printf '# E\n\nSee [web](http://example.com/), [mail](mailto:who@example.com), [here](#same-page) and [top](#).\n' > "$c6/docs/reading/e.md"
md_rows "$c6" "$tmp/fx6.rows"
md_check "$c6" "$tmp/fx6.rows" "$tmp/fx6.bad"
c6_checked=$(awk -F'\t' '$3 == "C"' "$tmp/fx6.rows" | wc -l | tr -d '[:space:]')
c6_skip=$(awk -F'\t' '$3 == "S"' "$tmp/fx6.rows" | wc -l | tr -d '[:space:]')
c6_bad=$(wc -l < "$tmp/fx6.bad" | tr -d '[:space:]')
if [ "$c6_checked" -eq 0 ] && [ "$c6_skip" -eq 4 ] && [ "$c6_bad" -eq 0 ]; then
    t_ok "C6: the scheme and pure-# links are skipped, not checked ($c6_skip skipped, $c6_checked checked, 0 unresolved)"
else
    t_fail "C6: the skip class is wrong (checked=$c6_checked want 0, skipped=$c6_skip want 4, unresolved=$c6_bad):
$(head -n 5 "$tmp/fx6.rows" 2>/dev/null)"
fi

t_done
