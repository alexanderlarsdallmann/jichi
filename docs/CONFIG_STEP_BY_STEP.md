# The global file and the project file, step by step

jichi can read two configuration files at once: one for you (the **global** file,
`~/.jichi`) and one for the project you are in (the **project** file,
`local/config.json`). Most confusion about jichi's configuration comes from not
knowing which of the two a value came from, or which of them was read at all.

This page builds both files in nine steps. Every step has a command and the output
it printed when the page was written. After each step you ask the program what is in
effect, with one command:

```sh
jichi config origin
```

Learn that command and the rest of this page is practice. It reads the files and
writes nothing.

**Who this is for:** anyone who uses jichi on more than one project, or who has been
surprised by which model or setting a run used. **What you can do after reading it:**
say, for any setting, which file it comes from and why; and lay out your files so that
a new project needs no setup. **What you need first:** a built `jichi`, and a model
server you can reach. If you have
no working setup yet, do [`FIRST_SETUP.md`](FIRST_SETUP.md) first; it takes four
steps. The examples here use a server on the same machine at
`http://localhost:1234/v1`. In the outputs, `/home/you` stands for your home
directory and `/home/you/project` for your project.

| Step | You learn |
|---|---|
| [1](#step-1-nothing-configured) | what jichi says when no file exists |
| [2](#step-2-the-global-file) | the global file: your models, on every project |
| [3](#step-3-a-project-file-on-top) | a project file, and why jichi holds part of it back |
| [4](#step-4-trust-the-project-file) | `jichi trust`, and what an edit does to it |
| [5](#step-5-a-model-in-both-files) | how two lists of models are joined |
| [6](#step-6-a-subdirectory) | why a subdirectory behaves differently |
| [7](#step-7-two-project-files) | which of two project files is read |
| [8](#step-8-one-file-alone) | `--config`: one file, and nothing else |
| [9](#step-9-what-fenced-means) | what the path fence stops, and what it does not |

---

## The rule, once

Read this now and come back to it after the steps.

1. **`--config <file>` (or `$JC_CONFIG`) means that file alone.** Neither the global
   nor the project file is read.
2. **Otherwise both are read and merged.** The global file first, the project file
   on top.
   - A single value (`contextLimit`, `testCommand`): the project's value replaces
     the global one.
   - A list (`models`): the two lists are joined, the project's entries first. The
     first model of the joined list is the active one.
3. **The project file is looked for in the current directory only**:
   `local/config.json`, and if that is not there, `.jichi/config.json`.
4. **A project file you did not create through `jichi setup` is not trusted.**
   Until you run `jichi trust`, only its harmless settings apply.

---

## Step 1: nothing configured

In an empty directory, with no `~/.jichi`:

```sh
jichi config path
```

```
No model is configured, so jichi cannot call one yet.
  jichi setup              guided setup -- it asks which provider and model YOU want
  jichi doctor             what is missing, line by line
Any OpenAI-compatible endpoint works, including a server on your own machine
(LM Studio, llama.cpp, Ollama) and an institutional gateway. jichi picks no
provider and no model for you -- see docs/CONFIG_TUTORIAL.md.
built-in defaults
```

The last line is the answer to `config path`: no file. jichi's built-in defaults
name no model and no server, so nothing can be called.

## Step 2: the global file

The global file holds what is true on every project: which servers you use and
which models they serve. Write it with one command:

```sh
jichi setup --preset generic --provider openai \
  --api-base http://localhost:1234/v1 --model <the id your server lists> \
  --config-target global
```

```
Config:
  + /home/you/.jichi

Start script:
  + run.sh (chmod +x)
```

Two things to know about this command:

- `--config-target global` chooses where the **config** goes. The preset's other
  files (an `AGENTS.md`, a `.jichi/` directory with agents, commands and skills, and
  `run.sh`) are still written into the directory you are in. Run it in a project,
  not in your home directory.
- Without `--config-target`, the config goes to `local/config.json` in the current
  directory: a project file, and no global one.

Now ask what is in effect:

```sh
jichi config origin
```

```
files read:
  global   /home/you/.jichi
  project  (none in this directory: local/config.json or .jichi/config.json)
keys set by a file (the value in effect <- where it comes from):
  models = [1: chat]   <- global
  maxParallelAgents = 8   <- global
A key that is not listed is in no file: its built-in default is in effect.
```

Change to any other directory and `jichi config path` prints the same file. That is
what "global" means.

## Step 3: a project file on top

A project needs a few things of its own: how its tests run, a smaller window for a
small model. Write them by hand:

```sh
mkdir -p local
cat > local/config.json <<'EOF'
{
  "contextLimit": 12000,
  "testCommand": "make test"
}
EOF
jichi config origin
```

```
[jichi] the project config /home/you/project/local/config.json is not trusted, so 1 setting(s) from it are not applied: testCommand -- run `jichi trust` here to apply them (`jichi doctor` lists what each would do)
files read:
  global   /home/you/.jichi
  project  local/config.json   (NOT trusted: only its safe settings apply; `jichi trust` applies the rest)
keys set by a file (the value in effect <- where it comes from):
  models = [1: chat]   <- global
  maxParallelAgents = 8   <- global
  contextLimit = 12000   <- project
  testCommand = (nothing)   <- not applied: in the project file, withheld until `jichi trust`
```

Read the last two lines. `contextLimit` applies at once: a smaller window can only
make jichi more careful. `testCommand` is held back: it is a command that jichi
would run on your machine.

Why the difference? A project file can arrive with a `git clone`. If jichi applied
all of it, a stranger's repository could start programs or send your key to a
server of its choosing. So a project file gets only its harmless settings until you
say you have read it.

`jichi config path` now prints `/home/you/.jichi + local/config.json (merged)`.

## Step 4: trust the project file

```sh
jichi trust
```

```
Trusting /home/you/project/local/config.json applies these settings from it:
  - testCommand: run `make test`
trusted /home/you/project/local/config.json (sha256 9c24ea9b4a55...; an edit makes it untrusted again)
```

`jichi trust` lists what it is about to let through. Read the list. Then:

```sh
jichi config origin testCommand
```

```
  testCommand = "make test"   <- project
```

**Trust belongs to the file's content.** Edit the file in an editor and it is
untrusted again: the held-back settings stop applying until you run `jichi trust`
once more. The line starting `[jichi] the project config ... is not trusted` tells
you when that has happened. A project file that `jichi setup` wrote for you is
trusted from the start.

(`jichi config set` can change a value and keep the file trusted, but it is off
unless you allow it: it answers `config editing is off; set configEditable:true in
your config, or pass --config-editable`.)

## Step 5: a model in both files

Add a model to the project file, then trust the file again:

```json
{
  "contextLimit": 16000,
  "testCommand": "make test",
  "models": [
    { "name": "project-model", "provider": "openai", "model": "<id>",
      "apiBase": "http://localhost:1234/v1", "roles": ["chat"] }
  ]
}
```

```sh
jichi trust
```

```
Trusting /home/you/project/local/config.json applies these settings from it:
  - testCommand: run `make test`
  - models: send model requests (and the API key each entry names) to project-model at http://localhost:1234/v1
```

```sh
jichi config origin models
```

```
  models = [2: project-model, chat]   <- both: the project's 1 first, then the global file's 1
```

The lists are joined, not replaced. The project's model comes first, so it is the
active one; `jichi models` marks it with `*`.

Two things follow:

- **Give a project's models their own names.** If the project file repeats an entry
  that is already in the global file, the joined list holds it twice.
- **Every entry states its address.** jichi names no company's server. An entry
  without `"apiBase"` is refused:

  ```
  error: model "no-address" states no "apiBase". jichi names no company's address: add the address of your endpoint to the entry, for example "apiBase": "http://localhost:1234/v1" for a server on this machine, or your gateway's.
  ```

## Step 6: a subdirectory

```sh
cd src
jichi config origin contextLimit
```

```
files read:
  global   /home/you/.jichi
  project  (none in this directory: local/config.json or .jichi/config.json)
  a parent directory has a project file, /home/you/project/local/config.json -- it is NOT read from here; start jichi in that directory to use it.
keys set by a file (the value in effect <- where it comes from):
  contextLimit is in no file that was read: its built-in default is in effect.
```

This is rule 3. jichi does not search upwards. In `src/` the project file does not
exist for it, so the project's model, its window and its test command are gone, and
jichi runs on the global file alone. It still answers questions, which is why this
is easy to miss.

Two ways to avoid it:

- Start jichi in the project's root.
- Use `./run.sh`, the start script that `jichi setup` wrote. It changes to its own
  directory first, so it works from anywhere:

  ```sh
  ../run.sh
  ```

## Step 7: two project files

jichi knows two places for a project file. If both exist, back in the project's
root:

```sh
jichi config origin contextLimit
```

```
files read:
  global   /home/you/.jichi
  project  local/config.json   (trusted)
  .jichi/config.json is not read: local/config.json is there and is used instead.
```

`local/config.json` wins and the other is not read at all. Keep one. `local/` is
the usual choice for a file you do not commit.

## Step 8: one file alone

```sh
jichi --config alone.json config origin
```

```
files read:
  alone.json   (given with --config or $JC_CONFIG)
  the global file (~/.jichi) and a project file are NOT read: an explicit file replaces both.
```

This is rule 1. `--config` is for an experiment, or for a script that must behave
the same on every machine. It needs no `jichi trust`: naming the file is your
decision. But the file must then hold everything, the models included.

A common trap: `jichi --config local/config.json` looks like "use my project
file". It also means "do not read my global file". If your models are in the global
file, that run has none.

## Step 9: what fenced means

When jichi works on its own (`--auto`), its **path fence** keeps the file tools
inside the project. Asked to write a file outside it, a model got a refusal and
said so:

```
It didn't work — the path `/home/you/outside.txt` is outside the allowed
workspace, so the safety fence blocked the write.
```

What the fence does **not** cover is the shell. A shell command is not
path-checked, because jichi cannot know what a command will write. In ten repeats
of this request on one setup, the file tool was refused every time, and four times
the model then wrote the file with a shell command instead.

So "fenced" means: the file tools stay in the project. It does not mean: nothing
can be written outside it. To close the shell route:

- `--readonly` takes the changing tools away, the shell among them. In one run with
  it, the model was offered no shell and wrote nothing.
- For unattended work, run jichi where a stray command cannot hurt: a container, a
  virtual machine or a separate user account.
  [`AUTONOMY.md`](AUTONOMY.md) has the bounds for such runs.

---

## A layout that works

| File | Holds | Why there |
|---|---|---|
| `~/.jichi` | your servers and models | the same on every project; written once |
| `~/.jichi.env` | keys, as `export NAME='...'`, mode 600 | never in a config file |
| `local/config.json` | this project's test command, window, extra models | differs per project |
| `run.sh` | nothing of its own | starts jichi in the project's root |

With this layout a new project needs no model setup at all: plain `jichi` in it
already finds your models.

## When something looks wrong

| You see | Look at | Usual cause |
|---|---|---|
| the wrong model answers | `jichi config origin models` | the project file's model comes first |
| a setting has no effect | `jichi config origin <key>` | the project file is not trusted, or you are in a subdirectory |
| `No model is configured` in a project that has a file | `jichi config path` | you are in a subdirectory, or used `--config` |
| `is not trusted` after it was | the file | you edited it; run `jichi trust` |

`jichi config origin` reports the files. A flag on the command line can change a
value after they are read; `jichi doctor` shows what a run would use.

## Read further

- [`CONFIG_TUTORIAL.md`](CONFIG_TUTORIAL.md): keys in the environment, several servers,
  routing, bounded autonomy. Its section 0 is the reference for what this page walks.
- [`STATE.md`](STATE.md): every place jichi keeps a file.
- [`AUTONOMY.md`](AUTONOMY.md): what bounds an unattended run, the path fence among them.
- [`DOCTOR.md`](DOCTOR.md): what each row of `jichi doctor` means.

*Measured: every command on this page was run on 2026-11-28 with the program built
from this tree, against LM Studio with a 27B model, each part in its own empty home
directory. The outputs are what it printed, with the home directory's path replaced
and unrelated lines left out. The ten repeats in step 9 are from the fresh-start
measurement of the same day.*
