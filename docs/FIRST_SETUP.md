# Your first setup, on one screen

Four steps, from a built `jichi` to one answered question. Each step says what you
should see. This page is short on purpose: it holds the path and nothing else. The
reasons are in [`CONFIG_STEP_BY_STEP.md`](CONFIG_STEP_BY_STEP.md).

**Who this is for:** anyone setting jichi up for the first time, a person or an agent
with a small context window. **What you can do after reading it:** have one question
answered by a model you chose. **What you need first:** a built `jichi`
([`INSTALL.md`](INSTALL.md)) and a model server, or a gateway's address and key.

jichi names no company's server and picks no model. You point it at an endpoint: a
model server on your own machine first, a gateway second.

## 1. Have a model server running

Any server that speaks the OpenAI-compatible protocol works. On your own machine:

| Server | Its usual address |
|---|---|
| LM Studio | `http://localhost:1234/v1` |
| llama.cpp's `llama-server` | `http://localhost:8080/v1` |
| Ollama | `http://localhost:11434/v1` |

Load a model in it, then ask the server what it calls that model:

```sh
curl -s http://localhost:1234/v1/models
```

You should see a list with an `"id"` per model. Copy the id of the model you loaded.

## 2. One command, in your project's directory

```sh
cd your-project
jichi setup --preset generic --provider openai \
  --api-base http://localhost:1234/v1 --model <the id you copied>
```

`--provider openai` names the protocol, not a company. A server on your own machine
needs no key. You should see, near the end:

```
Config:
  + local/config.json

Start script:
  + run.sh (chmod +x)
...
4 ok, 0 warnings, 0 problems
```

## 3. Check it

```sh
jichi doctor
```

You should see these two rows, and a last line with `0 problems`:

```
✓ model server reachable
✓ the server lists this model
```

Warnings (`!`) about a missing key, pricing or an embed model are expected for a
local server.

## 4. Ask one question

```sh
jichi -p "Reply with the single word PONG and nothing else." < /dev/null
```

You should see `PONG`. Keep the `< /dev/null`: without it a question asked this way
waits for the keyboard.

From here: plain `jichi` in this directory, or `./run.sh`, opens the interactive
session.

## If you use a gateway instead

A gateway is one address in front of many models, usually with a key. The key stays
out of the config: the config names an environment variable, and you put the key in a
private file.

```sh
jichi setup --preset generic --provider openai \
  --api-base https://your-gateway.example/v1 --model <id> --key-env JICHI_API_KEY
( umask 077; echo "export JICHI_API_KEY='<your key>'" >> ~/.jichi.env )
. ~/.jichi.env
jichi doctor
```

A model behind a gateway may cost money. Which one you choose is your decision.

## If a step fails

| You see | It means | Do |
|---|---|---|
| `No model is configured` | no config file was found here | run step 2 in this directory |
| `states no "apiBase"` | a model entry has no address | add `"apiBase"` to the entry |
| `✗ active model's server is unreachable` | the server is not running, or the address is wrong | start it; compare the address with step 1 |
| `setup: --api-base is required` | step 2 without an address | give `--api-base` |
| the answer never comes | the question waits for the keyboard | add `< /dev/null` |

## Read further

- [`CONFIG_STEP_BY_STEP.md`](CONFIG_STEP_BY_STEP.md): the global file and the project file,
  in nine steps.
- [`SETUP_WIZARD.md`](SETUP_WIZARD.md): `jichi setup` in full, the presets and every flag.
- [`DOCTOR.md`](DOCTOR.md): what each row of `jichi doctor` means.
- [`TUTORIAL_BEGINNER.md`](TUTORIAL_BEGINNER.md): a first real project.

*Measured: steps 2 to 4 were run as written on 2026-11-28 against LM Studio with a
27B model, in an empty home directory and an empty project. The addresses for
`llama-server` and Ollama are those servers' usual defaults and were not driven for
this page. Both were driven on 2026-11-05 on the project's development machine, with jichi
0.13.0 and the 9B model qwen3.5-9b on a CPU, through a text turn and a tool turn:
`llama-server` (llama.cpp b11836) at `http://127.0.0.1:8080/v1`, and Ollama (v0.40.14) at
`http://127.0.0.1:11434/v1`. The gateway form was run offline: it writes the entry shown and makes no
model call.*
