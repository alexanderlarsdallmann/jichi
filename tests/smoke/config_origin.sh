#!/bin/sh
# smoke: `jichi config origin` says which value of a key is in effect and where it came from.
#
# WHAT THIS EXISTS FOR. jichi reads a global file (~/.jichi) and a project file
# (local/config.json, else .jichi/config.json) and merges them: a scalar key
# takes the project's value, a list key joins both with the project's entries
# first, and a project file that is not trusted applies only its safe settings.
# An explicit --config replaces all of that with one file. Until this command
# the program could not be ASKED what the result was: `config path` names the
# files, `config show` prints five lines, `doctor` names the active model. The
# merge rule could be read in the tutorial and not checked on the machine
# (measured on 2026-11-28, report 15, case C3; the operator: "I find it a bit
# difficult to set up jichi configurations ... and their interdepencies").
#
# UNIVERSE: the cases of that measurement, each in its own home directory and
# project directory. No model is called and no endpoint is contacted.
#
# WHAT IS AND IS NOT CHECKED:
#   checked      -- for a scalar key and for a list key: the value printed and
#                   the file named, with one file, with both, with a project
#                   file that is not trusted, with an explicit --config; one
#                   key asked for by name; a key that is in no file; that the
#                   second project file is named as not read; that a value
#                   which looks like a secret is not printed; that the command
#                   writes nothing.
#   checked      -- (G2) from a SUBDIRECTORY of a project: `config origin`,
#                   a plain command and `doctor` each say that a parent
#                   directory has a project file which is not read from here;
#                   from the project's root none of them says it.
#   checked      -- (G3) the start script `jichi setup` writes gives the SAME
#                   configuration as plain `jichi` in the project's root, also
#                   when it is called from a subdirectory.
#   NOT checked  -- keys set by a command-line flag or by the environment after
#                   the files are read (the command reports FILES, and says so).
. "$(dirname "$0")/_smoke.sh"

t_plan 17
smoke_home
tmp=$(smoke_tmp)

model() { printf '{"name":"%s","provider":"openai","model":"%s","apiBase":"http://127.0.0.1:9/v1","roles":["chat"]}' "$1" "$2"; }
# newcase N -> H (home) and P (project), both empty
newcase() { H=$tmp/$1/home; P=$tmp/$1/project; mkdir -p "$H" "$P"; }
# origin [words...] -> runs `jichi [words] config origin [...]` in $P with HOME=$H
run() { (cd "$P" && unset JC_CONFIG && with_deadline 30 env HOME="$H" "$BIN" "$@" < /dev/null 2>&1); }
line() { printf '%s\n' "$1" | grep -E "^  $2 = "; }

# --- 1: the global file alone --------------------------------------------------------
newcase 1
printf '{"lowResource":false,"models":[%s],"contextLimit":64000,"testCommand":"echo global-test"}\n' "$(model global-one g-model)" > "$H/.jichi"
O=$(run config origin)
if line "$O" contextLimit | grep -q '= 64000 .*<- global'; then
    t_ok "one file: contextLimit = 64000 comes from the global file"
else
    t_fail "the global file alone: [$(line "$O" contextLimit)] (want: contextLimit = 64000 ... <- global); the command said: $(printf '%s' "$O" | head -3 | tr '\n' '|' | head_bytes 200)"
fi

# --- 2-4: both files, the project trusted -------------------------------------------
newcase 2
printf '{"lowResource":false,"models":[%s,%s],"contextLimit":64000,"testCommand":"echo global-test"}\n' "$(model global-one g-model)" "$(model shared s-model)" > "$H/.jichi"
mkdir -p "$P/local"
printf '{"models":[%s],"contextLimit":32000,"testCommand":"echo project-test"}\n' "$(model project-one p-model)" > "$P/local/config.json"
run trust > /dev/null
O=$(run config origin)
if line "$O" contextLimit | grep -q '= 32000 .*<- project' && line "$O" contextLimit | grep -q '64000'; then
    t_ok "both files: a scalar key takes the project's value, and the line names the global value it replaces"
else
    t_fail "both files, trusted: [$(line "$O" contextLimit)] (want: contextLimit = 32000 ... <- project ... 64000)"
fi
if line "$O" models | grep -q 'project-one, global-one, shared' && line "$O" models | grep -q '<- both'; then
    t_ok "both files: a list key joins both, the project's entries first, and the line says so"
else
    t_fail "both files, the models: [$(line "$O" models)] (want the three names in the order project-one, global-one, shared, and '<- both')"
fi
O1=$(run config origin testCommand)
if [ "$(printf '%s\n' "$O1" | grep -c ' = ')" = 1 ] && line "$O1" testCommand | grep -q 'echo project-test.*<- project'; then
    t_ok "one key asked for by name prints that key's line alone"
else
    t_fail "config origin testCommand printed $(printf '%s\n' "$O1" | grep -c ' = ') value line(s): [$(line "$O1" testCommand)]"
fi

# --- 5: a key that is in no file ------------------------------------------------------
O0=$(run config origin fuzzyEdit)
if printf '%s\n' "$O0" | grep -q 'fuzzyEdit is in no file' && printf '%s\n' "$O0" | grep -q 'built-in default'; then
    t_ok "a key that no file sets is said to be in no file, with its built-in default in effect"
else
    t_fail "a key in no file: [$(printf '%s' "$O0" | tail -2 | tr '\n' '|' | head_bytes 200)] (want: fuzzyEdit is in no file ... built-in default)"
fi

# --- 6-7: the project file NOT trusted ----------------------------------------------
newcase 3
printf '{"lowResource":false,"models":[%s],"testCommand":"echo global-test"}\n' "$(model global-one g-model)" > "$H/.jichi"
mkdir -p "$P/local"
printf '{"testCommand":"echo project-test","wisdom":false}\n' > "$P/local/config.json"
O=$(run config origin)
if line "$O" testCommand | grep -q 'echo global-test' && line "$O" testCommand | grep -q 'withheld until .jichi trust'; then
    t_ok "not trusted: a withheld key shows the GLOBAL value and says the project's is withheld until jichi trust"
else
    t_fail "not trusted: [$(line "$O" testCommand)] (want the global value and 'withheld until \`jichi trust\`')"
fi
if printf '%s\n' "$O" | grep -q 'NOT trusted'; then
    t_ok "not trusted: the list of files read says so"
else
    t_fail "not trusted: the header does not say NOT trusted: $(printf '%s' "$O" | head -4 | tr '\n' '|' | head_bytes 240)"
fi

# --- 8: an explicit --config ----------------------------------------------------------
printf '{"lowResource":false,"models":[%s],"contextLimit":8000}\n' "$(model explicit-one e-model)" > "$tmp/explicit.json"
O=$(run --config "$tmp/explicit.json" config origin)
if line "$O" contextLimit | grep -q '= 8000 .*<- the file given' && printf '%s\n' "$O" | grep -q 'NOT read'; then
    t_ok "--config: every key comes from the file given, and the command says the global and project files are NOT read"
else
    t_fail "--config: [$(line "$O" contextLimit)]; header: $(printf '%s' "$O" | head -3 | tr '\n' '|' | head_bytes 240) (want '<- the file given' and 'NOT read')"
fi

# --- 9: both project files exist ------------------------------------------------------
newcase 4
printf '{"lowResource":false,"models":[%s]}\n' "$(model global-one g-model)" > "$H/.jichi"
mkdir -p "$P/local" "$P/.jichi"
printf '{"contextLimit":22000}\n' > "$P/local/config.json"
printf '{"contextLimit":11000}\n' > "$P/.jichi/config.json"
run trust > /dev/null
O=$(run config origin)
if line "$O" contextLimit | grep -q '= 22000' && printf '%s\n' "$O" | grep '\.jichi/config\.json' | grep -q 'not read'; then
    t_ok "two project files: local/config.json is used, and .jichi/config.json is named as not read"
else
    t_fail "two project files: [$(line "$O" contextLimit)]; on .jichi/config.json: [$(printf '%s\n' "$O" | grep '\.jichi/config\.json' | head -1)] (want 22000, and the second file named as not read)"
fi

# --- 10: a value that looks like a secret is not printed -----------------------------
newcase 5
printf '{"lowResource":false,"models":[{"name":"m","provider":"openai","model":"x","apiBase":"http://127.0.0.1:9/v1","apiKey":"sk-ORIGIN-SECRET-1","roles":["chat"]}],"webSearchApiKey":"tok-ORIGIN-SECRET-2","apiKeyEnvHint":"NAME_ONLY"}\n' > "$H/.jichi"
O=$(run config origin)
if ! printf '%s\n' "$O" | grep -q 'ORIGIN-SECRET' && line "$O" webSearchApiKey | grep -q 'not shown'; then
    t_ok "a value under a key that names a key, token, secret or password is not printed"
else
    t_fail "a secret was printed, or its key is missing: $(printf '%s\n' "$O" | grep -c 'ORIGIN-SECRET') line(s) carry the secret; [$(line "$O" webSearchApiKey | head_bytes 120)]"
fi

# --- 11: the command writes nothing ---------------------------------------------------
newcase 6
printf '{"lowResource":false,"models":[%s],"contextLimit":64000}\n' "$(model global-one g-model)" > "$H/.jichi"
mkdir -p "$P/local"; printf '{"contextLimit":32000}\n' > "$P/local/config.json"
B1=$(cat "$H/.jichi" "$P/local/config.json" | cksum); L1=$(cd "$P" && find . -type f | sort | tr '\n' ' ')
run config origin > /dev/null; RC=$?
B2=$(cat "$H/.jichi" "$P/local/config.json" | cksum); L2=$(cd "$P" && find . -type f | sort | tr '\n' ' ')
if [ "$RC" = 0 ] && [ "$B1" = "$B2" ] && [ "$L1" = "$L2" ]; then
    t_ok "the command exits 0, changes neither file and creates no file in the project (configEditable is off)"
else
    t_fail "rc=$RC; files changed: $([ "$B1" = "$B2" ] && echo no || echo YES); project files before [$L1] after [$L2]"
fi

# --- 12: the usage names it ------------------------------------------------------------
U=$(run config nosuchverb)
if printf '%s\n' "$U" | grep -q 'origin'; then
    t_ok "the usage line of config names origin among the read-only verbs"
else
    t_fail "config's usage does not name origin: $(printf '%s' "$U" | head_bytes 200)"
fi

# --- 13-15: started in a subdirectory of a project (G2) ------------------------------
# jichi looks for the project file in the current directory only. From src/deep
# it read the global file alone and said nothing (report 15, case C7b).
newcase 7
printf '{"lowResource":false,"models":[%s]}\n' "$(model global-one g-model)" > "$H/.jichi"
mkdir -p "$P/local" "$P/src/deep"
printf '{"contextLimit":32000}\n' > "$P/local/config.json"
run trust > /dev/null
ROOT=$P
P=$ROOT/src/deep
O=$(run config origin)
if printf '%s\n' "$O" | grep 'a parent directory has a project file' | grep -q 'local/config.json' \
   && printf '%s\n' "$O" | grep -q 'NOT read from here' && ! line "$O" contextLimit | grep -q .; then
    t_ok "from a subdirectory: config origin names the parent's project file and says it is NOT read from here"
else
    t_fail "from a subdirectory, config origin: [$(printf '%s\n' "$O" | grep -i 'parent' | head -1 | head_bytes 200)] contextLimit line: [$(line "$O" contextLimit)] (want the parent's file named, 'NOT read from here', and no contextLimit)"
fi
E=$(run models)
D=$(run doctor)
if printf '%s\n' "$E" | grep -q 'A parent directory has one' \
   && printf '%s\n' "$D" | grep -q "a parent directory's project config is not read from here"; then
    t_ok "from a subdirectory: a plain command says it in one line, and doctor has a row for it"
else
    t_fail "from a subdirectory: the plain command said [$(printf '%s\n' "$E" | grep -i 'parent' | head -1 | head_bytes 160)], doctor [$(printf '%s\n' "$D" | grep -i 'parent' | head -1 | head_bytes 160)]"
fi
P=$ROOT
E=$(run models); D=$(run doctor); O=$(run config origin)
if ! printf '%s\n%s\n%s\n' "$E" "$D" "$O" | grep -q -i 'parent directory' && line "$O" contextLimit | grep -q '32000'; then
    t_ok "CONTROL: from the project's root nothing speaks of a parent directory, and the project file is read"
else
    t_fail "CONTROL: from the root: lines on a parent: $(printf '%s\n%s\n%s\n' "$E" "$D" "$O" | grep -c -i 'parent directory'); contextLimit: [$(line "$O" contextLimit)]"
fi

# --- 16-17: the start script and plain jichi agree (G3) ------------------------------
# The script used to pass --config local/config.json. An explicit --config
# replaces everything, so the global file was dropped: plain `jichi` in the
# same directory listed two models and `./run.sh` one (report 15, A5).
newcase 8
printf '{"lowResource":false,"models":[%s]}\n' "$(model global-one g-model)" > "$H/.jichi"
(cd "$P" && unset JC_CONFIG && with_deadline 60 env HOME="$H" "$BIN" setup --non-interactive \
    --preset generic --provider openai --api-base http://127.0.0.1:9/v1 --model wizard-model \
    --config-target local < /dev/null > "$tmp/setup8.out" 2>&1)
if [ -x "$P/run.sh" ] && [ -f "$P/local/config.json" ]; then
    PLAIN=$(run config path | tail -1)
    VIA=$( (cd "$P" && unset JC_CONFIG && with_deadline 30 env HOME="$H" JICHI="$BIN" ./run.sh config path < /dev/null 2>&1) | tail -1)
    NM=$( (cd "$P" && unset JC_CONFIG && with_deadline 30 env HOME="$H" JICHI="$BIN" ./run.sh models < /dev/null 2>&1) | grep -c -E 'global-one|wizard-model')
    if [ "$PLAIN" = "$VIA" ] && printf '%s' "$VIA" | grep -q 'merged' && [ "$NM" -ge 2 ]; then
        t_ok "the start script reads the same files as plain jichi: the global and the project file, merged"
    else
        t_fail "plain jichi reads [$PLAIN]; ./run.sh reads [$VIA] and lists $NM of the two models (want the same 'merged' line and both models)"
    fi
    mkdir -p "$P/src/deep"
    SUB=$( (cd "$P/src/deep" && unset JC_CONFIG && with_deadline 30 env HOME="$H" JICHI="$BIN" ../../run.sh config path < /dev/null 2>&1) | tail -1)
    if [ "$SUB" = "$PLAIN" ]; then
        t_ok "called from a subdirectory, the start script still starts jichi in the project's root"
    else
        t_fail "called from src/deep, ../../run.sh reads [$SUB] (want [$PLAIN])"
    fi
else
    t_fail "instrument: setup wrote no run.sh or no local/config.json: $(head_bytes 200 "$tmp/setup8.out")"
    t_fail "(not reached) the start script from a subdirectory"
fi

t_done
