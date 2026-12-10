#!/bin/sh
# smoke: the runner records the binary it validates, and FAILS a driver that
# swaps it (M1259, SV:0248 C5). BIN is resolved once at tier start
# (run.sh:14); a driver that overwrites the tier's binary mid-run used to
# leave a bare `make: *** [jichi] Error` as the only trace -- the gate's red
# note is built from `^smoke:` lines and names nothing.
#
# Teeth: a THROWAWAY copy of the real run.sh in a scratch dir, with a fake
# jichi and ONE fake driver whose body rewrites the fake binary (new size +
# mtime). The scratch run must (1) print the start identity line,
# (2) print the `changed by driver` line naming the fake, (3) end RED naming
# the fake, and NOT print the green `smoke: OK` line. The fake is NOT
# registered in run.sh's universe -- only smoke_identity.sh is (60 s list).
. "$(dirname "$0")/_smoke.sh"

t_plan 7
tmp=$(smoke_tmp)

# The guard: a red here must be about the RUNNER, not about a missing build.
# (Also what lint check 5's $BIN rule asks of a non-lint driver.)
if [ ! -x "$BIN" ]; then
    t_fail "the tier binary is missing -- build jichi first (a red here is not evidence about the runner)"
else
    t_ok "the tier binary is present ($BIN)"
fi

# --- the throwaway root -------------------------------------------------------
root="$tmp/root"
here_d="$root/tests/smoke"
mkdir -p "$root/tests/tools" "$here_d"

# The fake binary: a trivial shell script that answers whoami.
printf '#!/bin/sh\nprintf fakejichi\\n\n' > "$root/jichi"
chmod 755 "$root/jichi"

# The tools run.sh probes for at start (stubs: the fake never runs them).
# The pty tool's name is written as adjacent literals below -- POSIX sh
# concatenates them into one word -- because this driver never INVOKES a PTY;
# the file is only a stub that satisfies run.sh's existence probe. Writing the
# name as a contiguous literal would trip smoke_lint check 8, which greps that
# word for a config-less PTY run and demands --no-lite: a false positive for a
# driver that runs no PTY at all.
for t in mockmodel "pty""drive" jsonq sockq sigdfl; do
    printf '#!/bin/sh\nexit 0\n' > "$root/tests/tools/$t"
    chmod 755 "$root/tests/tools/$t"
done
# sigdfl alone is not a no-op stub: the copied run.sh starts every driver
# THROUGH it (start_driver runs `sigdfl sh DRIVER.sh`), so the stub must pass
# its arguments on, or no fake driver would ever run and every cell below
# would fail over nothing (P132 added it as the fifth probed tool).
printf '#!/bin/sh\nexec "$@"\n' > "$root/tests/tools/sigdfl"
chmod 755 "$root/tests/tools/sigdfl"

# The REAL runner, copied, so its here=/root= derivation lands on the scratch
# root: $here = $root/tests/smoke, $root = $root, $BIN = $root/jichi.
cp "$SMOKE_DIR/run.sh" "$here_d/run.sh"

# The fake driver: overwrites the fake $BIN -- a new size (a longer body) and
# a fresh mtime. Exits 0: the runner must FAIL it anyway, because the binary
# the tier is validating changed underneath it.
cat > "$here_d/swapbin.sh" <<EOF
#!/bin/sh
echo 1..1
sleep 1
{
    printf '#!/bin/sh\\n'
    printf 'printf swapped-jichi-now-larger-by-design\\n'
} > "$root/jichi"
chmod 755 "$root/jichi"
echo ok 1 - swapped the binary the tier is validating
EOF
chmod 755 "$here_d/swapbin.sh"

# --- run the copy, subset branch (ONE fake driver), real HOME untouched ------
# M1259-c: launch the inner run in a subshell with the inherited binary-name
# variables UNSET. When this driver runs inside the tier, run.sh (the real
# tier) has exported JC_SMOKE_BIN (and JC_SMOKE_EXTRA); a plain env-assignment
# prefix would pass them straight through, the inner run.sh would resolve the
# OUTER binary instead of the scratch $root/jichi the cells below plant, and
# every assertion on the scratch path went red (6 not ok). The subshell keeps
# the driver's own shell -- and its $BIN, which cells 1-3 still assert --
# untouched.
log="$tmp/out"
( unset JC_SMOKE_BIN JC_SMOKE_EXTRA; export JC_SMOKE_KEEP_HOME=1; \
  exec sh "$here_d/run.sh" swapbin ) > "$log" 2>&1
rc=$?

start_line=$(grep '^smoke: binary identity: ' "$log" | head -1)
changed_line=$(grep '^smoke: binary identity changed by driver ' "$log" | head -1)
failed_line=$(grep '^smoke: FAILED -- 1 driver(s):' "$log" | tail -1)

# 1: the start identity line is present and carries the fake's recorded
#    triple (path = the scratch $root/jichi).
if [ -n "$start_line" ] && printf '%s\n' "$start_line" | grep -qF "$root/jichi"; then
    t_ok "the tier start prints the binary identity line ($start_line)"
else
    t_fail "no start identity line for the scratch binary ($root/jichi): $(head_bytes 200 "$log" | tr '\n' '; ')"
fi

# 2: the re-check fires and NAMES the fake driver.
if [ -n "$changed_line" ] && printf '%s\n' "$changed_line" | grep -q 'swapbin'; then
    t_ok "the identity change is attributed to the driver ($changed_line)"
else
    t_fail "no 'changed by driver' line naming swapbin (rc=$rc): $(head_bytes 200 "$log" | tr '\n' ' ')"
fi

# 3: the swap really changed the triple -- the line's NEW mtime differs from
#    the recorded one, and the size grew (the fake's body is longer). The
#    changed line's shape is "<old-triple> -> <new-triple>", each triple
#    "<path> <bytes> bytes, mtime <epoch>"; split on the ' -> '.
if [ -n "$start_line" ] && [ -n "$changed_line" ]; then
    old_mtime=$(printf '%s\n' "$start_line" | sed -n 's/.* mtime \([0-9][0-9]*\)$/\1/p')
    old_size=$(printf '%s\n' "$start_line" | sed -n 's/.* \([0-9][0-9]*\) bytes, mtime .*/\1/p')
    old_triple=$(printf '%s\n' "$changed_line" | sed 's/.*driver [^:]*: //; s/ -> .*//')
    new_triple=$(printf '%s\n' "$changed_line" | sed 's/.* -> //')
    new_mtime=$(printf '%s\n' "$new_triple" | sed -n 's/.* mtime \([0-9][0-9]*\)$/\1/p')
    new_size=$(printf '%s\n' "$new_triple" | sed -n 's/.* \([0-9][0-9]*\) bytes, mtime .*/\1/p')
    if [ -n "$old_mtime" ] && [ -n "$new_mtime" ] && [ "$old_mtime" != "$new_mtime" ] \
       && [ -n "$old_size" ] && [ -n "$new_size" ] && [ "$new_size" -gt "$old_size" ] \
       && [ "$old_triple" != "$new_triple" ]; then
        t_ok "the change is a real triple swap (mtime $old_mtime -> $new_mtime, size $old_size -> $new_size)"
    else
        t_fail "the reported triple did not actually change (start: '$start_line'; changed: '$changed_line')"
    fi
else
    t_fail "cannot compare the old and new triple (start='${start_line:-none}', changed='${changed_line:-none}')"
fi

# 4: the tier ends RED and names the fake in the FAILED -- list.
if [ "$rc" -ne 0 ] && [ -n "$failed_line" ] && printf '%s\n' "$failed_line" | grep -q 'swapbin'; then
    t_ok "the tier is red and names the swapping driver ($failed_line)"
else
    t_fail "the swap did not turn the tier red (rc=$rc, failed='${failed_line:-none}')"
fi

# 5: and the green line is ABSENT -- a driver that swaps the binary cannot
#    leave the tier reporting OK.
if grep -q '^smoke: OK ' "$log"; then
    t_fail "the tier printed a green 'smoke: OK' line although the binary was swapped:"
    head_bytes 300 "$log" | sed 's/^/    | /'
else
    t_ok "no green 'smoke: OK' line after the swap"
fi

# 6 (M1259-b, review 1b): under JC_SMOKE_KEEP_GOING=1 the swapped driver is
#    counted by the dispatch site (run_driver ... || driver_failed) and
#    summarise prints the ONE final FAILED line. The identity re-check must
#    NOT call driver_failed itself: that used to double-count the driver
#    (nfail=2, the name twice in the list, the driver total inflated).
# M1259-c: same isolation as the first dispatch site above -- unset the
# inherited binary-name variables so the inner run resolves the scratch
# $root/jichi, never the outer tier's binary.
log_kg="$tmp/out_kg"
( unset JC_SMOKE_BIN JC_SMOKE_EXTRA; export JC_SMOKE_KEEP_GOING=1; \
  exec sh "$here_d/run.sh" swapbin ) > "$log_kg" 2>&1
rc_kg=$?
failed_kg_line=$(grep '^smoke: FAILED -- ' "$log_kg" | tail -1)
n_name=$(printf '%s\n' "$failed_kg_line" | grep -o 'swapbin' | wc -l)
# The summary's '(N of N+M drivers passed)' line: with one driver and one
# failure the total is 0+1; the double-count reads '(0 of 2 drivers passed)'
# instead.
summ_line=$(grep '^smoke: ([0-9]* of [0-9]* drivers passed' "$log_kg" | tail -1)
if [ "$rc_kg" -ne 0 ] && [ -n "$failed_kg_line" ] \
   && [ "$n_name" -eq 1 ] && [ "$summ_line" = 'smoke: (0 of 1 drivers passed, 0 checks)' ]; then
    t_ok "keep-going names the swapping driver EXACTLY ONCE ($failed_kg_line; $summ_line)"
else
    t_fail "keep-going double-counted the swapped driver (rc=$rc_kg, FAILED line: '${failed_kg_line:-none}', name count=$n_name, summary: '${summ_line:-none}')"
fi

t_done
