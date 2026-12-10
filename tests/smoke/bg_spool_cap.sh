#!/bin/sh
# smoke: background spool cap (def-324, M962; L-27/M984 contract). A four-step
# mock turn: start a headless mockmodel run that issues a background command
# writing > 512 KiB (paced writes) then stays alive for several seconds.
# A background probe stats the spool file every 0.2s during the run and
# records the max size seen. L-27 removed the mid-write cap (the drain skips
# the destructive rewrite while the child runs, so the on-disk spool is
# UNBOUNDED until reap -- DEFERRED L-22): the probe only records that the
# spool was FOUND while running. The cap binds at REAP: after the agent exits
# (its run-end kill reaps the child) the spool must be gone or <=
# JC_BG_SPOOL_MAX (524288 bytes). (Port of tests/e2e/bg.py, M211;
# def-324/curated, M962; contract mirrors tests/test_bg.c.)

. "$(dirname "$0")/_smoke.sh"

t_plan 5
smoke_home
tmp=$(smoke_tmp)
ws=$(smoke_tmp)
sentinel="$ws/bg_ran"

# Start a background probe that stats the spool file every 0.2s during the run
# and records the max size seen. This runs concurrently with the jichi run.
spool_dir="$HOME/.jichi.d/bgspool"
max_size=0
max_size_file="$ws/max_spool_size"
echo "0" > "$max_size_file"

# Start the probe in background
(
    for i in $(seq 1 30); do
        if [ -d "$spool_dir" ]; then
            spool_file=$(ls -t "$spool_dir"/bg-*.out 2>/dev/null | head -1)
            if [ -n "$spool_file" ] && [ -f "$spool_file" ]; then
                spool_size=$(wc -c < "$spool_file" 2>/dev/null | tr -d ' ' || echo 0)
                current_max=$(cat "$max_size_file" 2>/dev/null || echo 0)
                if [ "$spool_size" -gt "$current_max" ]; then
                    echo "$spool_size" > "$max_size_file"
                fi
            fi
        fi
        sleep 0.2
    done
) &
    probe_pid=$!

# Use the original writer from the smoke test
cat > "$tmp/replies.mm" <<EOF
wire openai
rule
  count 1
  tool run_terminal_command {"command":"echo started > '$sentinel'; for i in \$(seq 1 2048); do yes MARK | sed 205q; sleep 0.001; done; sleep 10","run_in_background":true}
rule
  count 2
  delay 800
  tool read_background_output {"id":1}
rule
  count 3
  delay 200
  tool read_background_output {"id":1}
rule
  text BG_DONE
EOF

mm_start "$tmp/replies.mm" "$tmp"
write_config "$tmp/config.json" "$MM_PORT"

# Save the agent's output to a file so we can check tool results
log_file="$ws/agent.log"
t0=$(date +%s)
out=$(cd "$ws" && with_deadline 60 "$BIN" --config "$tmp/config.json" \
      -q --no-session --auto -p "run it in the background" < /dev/null)
printf '%s' "$out" > "$log_file"
rc=$?
t1=$(date +%s)
mm_stop

# Stop the probe
kill $probe_pid 2>/dev/null
wait $probe_pid 2>/dev/null

case "$out" in
    *BG_DONE*) t_ok "the start/read/read/answer sequence completed" ;;
    *) t_fail "turn incomplete (rc=$rc): $(printf '%s' "$out" | head_bytes 120)" ;;
esac

# The agent must exit promptly
if [ $((t1 - t0)) -lt 50 ]; then
    t_ok "the background child did not hold the agent ($((t1 - t0))s)"
else
    t_fail "run took $((t1 - t0))s -- the background child was not reaped"
fi

i=0
while [ ! -f "$sentinel" ] && [ $i -lt 5 ]; do
    i=$((i + 1)); sleep 1
done
if [ -f "$sentinel" ]; then
    t_ok "the background command really ran (sentinel written)"
else
    t_fail "no sentinel -- the detached command never ran"
fi

# The spool must have been FOUND while the child ran (max > 0: the bg-*.out
# glob matched a real spool). L-27: while running the on-disk spool is
# UNBOUNDED (the drain skips the rewrite), so a size PAST the cap mid-run is
# expected, not a failure -- the cap binds at reap, asserted below.
max_seen=$(cat "$max_size_file" 2>/dev/null || echo 0)
if [ "$max_seen" -gt 0 ]; then
    t_ok "spool found while running: max size seen mid-run $max_seen (L-27: unbounded until reap)"
else
    t_fail "spool not found while running: max size seen $max_seen (the probe's bg-*.out glob matched nothing)"
fi

# L-27/M984 (the contract the reap asserts; mirrors tests/test_bg.c): after
# the agent's run-end kill the child is reaped and its spool unlinked -- or,
# if the file still stands, the final reap-time drain has capped it to
# JC_BG_SPOOL_MAX. Capped-or-gone is the only green shape.
spool_after=""
if [ -d "$spool_dir" ]; then
    spool_after=$(ls "$spool_dir"/bg-*.out 2>/dev/null | head -1)
fi
if [ -z "$spool_after" ]; then
    t_ok "spool gone after the run (reap unlinked it)"
else
    spool_after_size=$(wc -c < "$spool_after" 2>/dev/null | tr -d ' ' || echo 0)
    if [ "$spool_after_size" -le 524288 ]; then
        t_ok "spool capped after the run (reap drain): size $spool_after_size <= JC_BG_SPOOL_MAX (524288)"
    else
        t_fail "spool not capped after the run: size $spool_after_size > JC_BG_SPOOL_MAX (524288)"
    fi
fi

t_done
