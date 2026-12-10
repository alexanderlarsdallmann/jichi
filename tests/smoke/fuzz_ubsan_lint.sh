#!/bin/sh
# smoke lint: in a fuzzing build, a finding of the undefined-behaviour sanitizer
# STOPS the fuzzer and leaves a crash file.
#
# WHY. UBSan recovers by default: it prints "runtime error: ..." and the program
# carries on. Under libFuzzer that means the run ends with exit 0 and writes no
# crash file, so the input that showed the fault is lost and a job that looks at
# the exit code sees nothing. The SAN=1 build has carried
# -fno-sanitize-recover=all for this reason since M470; the FUZZ=1 build, which
# `make libfuzz` uses, did not. Measured on 2026-11-28 with a planted signed
# overflow and the tree's own FUZZ=1 flags: the diagnostic was printed, the exit
# code was 0, no file was written.
#
# CHECKED
#   1  the instrument: `make` prints the three flag sets this driver reads, and
#      the FUZZ=1 set is the fuzzing one (it names fuzzer-no-link)
#   2  every flag set that names the undefined-behaviour sanitizer (SAN=1's
#      SANFLAGS, FUZZ=1's SANFLAGS, LF_SAN) carries -fno-sanitize-recover=all
#   3  by effect, with clang and its libFuzzer: a harness with a planted signed
#      overflow, built with FUZZ=1's flags and linked with LF_SAN, ends a
#      fuzzing run with a non-zero exit AND a crash-* file
#   4  the control for 3: the same harness without the overflow ends the same
#      run with exit 0 and no crash file (so 3 cannot pass by a fuzzer that
#      always fails)
# NOT CHECKED -- that jichi's own fuzz targets are free of such findings (that
# is what `make libfuzz` is for), and ASan's findings, which abort by themselves.
# Checks 3 and 4 are skipped, one by one, where clang cannot link a libFuzzer
# program; checks 1 and 2 need only make.
. "$(dirname "$0")/_smoke.sh"

t_plan 4
tmp=$(smoke_tmp)
MK=$(smoke_make)

# flags VAR [ASSIGNMENT] -- what the Makefile gives VAR, as make itself computes it
flags() {
    _v=$1; shift
    ( cd "$SMOKE_ROOT" && "$MK" -s --eval="jc_print_flags: ; @echo \$($_v)" "$@" jc_print_flags < /dev/null 2>/dev/null )
}
F_SAN=$(flags SANFLAGS SAN=1)
F_FUZZ=$(flags SANFLAGS FUZZ=1)
F_LF=$(flags LF_SAN)

# --- 1: the instrument ---------------------------------------------------------
case "$F_SAN" in *-fsanitize=*undefined*) s_ok=1 ;; *) s_ok=0 ;; esac
case "$F_FUZZ" in *fuzzer-no-link*undefined*) f_ok=1 ;; *) f_ok=0 ;; esac
case "$F_LF" in *-fsanitize=fuzzer*undefined*) l_ok=1 ;; *) l_ok=0 ;; esac
if [ "$s_ok" -eq 1 ] && [ "$f_ok" -eq 1 ] && [ "$l_ok" -eq 1 ]; then
    t_ok "make prints the three flag sets, and FUZZ=1's is the fuzzing one"
else
    t_fail "could not read the flag sets from the Makefile (SAN=1: [$F_SAN] FUZZ=1: [$F_FUZZ] LF_SAN: [$F_LF]) -- every check below would be vacuous"
fi

# --- 2: every set that names the sanitizer makes its findings fatal -------------
MISSING=""
for pair in "SAN=1 SANFLAGS:$F_SAN" "FUZZ=1 SANFLAGS:$F_FUZZ" "LF_SAN:$F_LF"; do
    name=${pair%%:*}; val=${pair#*:}
    case "$val" in
        *undefined*)
            case "$val" in *-fno-sanitize-recover=all*) ;; *) MISSING="$MISSING [$name]" ;; esac ;;
    esac
done
if [ -z "$MISSING" ]; then
    t_ok "every flag set that names the undefined-behaviour sanitizer carries -fno-sanitize-recover=all"
else
    t_fail "a sanitizer that reports and passes:$MISSING lacks -fno-sanitize-recover=all, so a UBSan finding prints and the run goes on (under libFuzzer: exit 0, no crash file)"
fi

# --- 3 and 4: by effect ---------------------------------------------------------
harness() { # harness FILE PLANT -- a libFuzzer entry point; PLANT=1 adds the overflow
    {
        echo '#include <limits.h>'
        echo '#include <stddef.h>'
        echo 'int LLVMFuzzerTestOneInput(const unsigned char *d, size_t n);'
        echo 'int LLVMFuzzerTestOneInput(const unsigned char *d, size_t n)'
        echo '{'
        echo '    int x = INT_MAX - 300;'
        echo '    if (n > 0) {'
        if [ "$2" -eq 1 ]; then
            echo '        x += 300 + d[0];   /* planted: signed overflow for every byte but 0 */'
        else
            echo '        x -= d[0];'
        fi
        echo '    }'
        echo '    return x == 7 ? 0 : 0;'
        echo '}'
    } > "$1"
}
CLANG=""
if command -v clang > /dev/null 2>&1; then
    harness "$tmp/probe.c" 0
    # shellcheck disable=SC2086
    if clang $F_FUZZ -c "$tmp/probe.c" -o "$tmp/probe.o" > /dev/null 2>&1 &&
       clang "$tmp/probe.o" $F_LF -o "$tmp/probe" > /dev/null 2>&1; then
        CLANG=clang
    fi
fi
if [ -z "$CLANG" ]; then
    t_skip_one "by effect: no clang here that links a libFuzzer program"
    t_skip_one "the control: no clang here that links a libFuzzer program"
else
    run_one() { # run_one NAME PLANT -> sets RC and NCRASH
        mkdir -p "$tmp/$1/corpus"
        harness "$tmp/$1/t.c" "$2"
        # shellcheck disable=SC2086
        ( cd "$tmp/$1" && clang $F_FUZZ -c t.c -o t.o > build.log 2>&1 &&
          clang t.o $F_LF -o t >> build.log 2>&1 ) || { RC=build; NCRASH=0; return; }
        ( cd "$tmp/$1" && ./t -runs=200 -seed=1 corpus > run.log 2>&1 ); RC=$?
        NCRASH=$(find "$tmp/$1" -name 'crash-*' | wc -l | tr -d ' ')
    }
    run_one planted 1
    if [ "$RC" != build ] && [ "$RC" -ne 0 ] && [ "$NCRASH" -ge 1 ]; then
        t_ok "a planted signed overflow stops the fuzzing run (exit $RC) and leaves a crash file"
    else
        t_fail "a planted signed overflow did not stop the fuzzing run: exit $RC, $NCRASH crash file(s); diagnostic printed: $(grep -c 'runtime error' "$tmp/planted/run.log" 2>/dev/null) time(s) -- the finding is reported and lost"
    fi
    run_one clean 0
    if [ "$RC" = 0 ] && [ "$NCRASH" -eq 0 ]; then
        t_ok "the control: the same harness without the overflow ends with exit 0 and no crash file"
    else
        t_fail "the control failed: a harness with no fault ended with exit $RC and $NCRASH crash file(s), so check 3 proves nothing here"
    fi
fi
t_done
