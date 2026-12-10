# The life of a secret: making it, keeping it, using it, replacing it

*Keys, passphrases and tokens, from the minute they are made to the hour after they leak. With
measurements of what a model's shell can see of them, and of what jichi does with its own key.*

**Who this is for:** self-learners who hold a few keys (an SSH key, a model API key, a token for
a repository host) and let an agent run commands on the machine that holds them. If you run
secrets for an organisation, you want a secrets manager and its manual. **What you can do after
reading it:** make a key that is useless when copied, keep a key where a commit cannot take it
along, see for yourself what a model's shell command can read, replace a key without locking
yourself out, and work through the first hour after a leak. **What you need first:** a shell,
and [`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 3.

The measurements are from 2026-11-27: jichi built from master `ad7a0d10f`, a local model
(`prism-ml/bonsai-27b`), Debian 12 guests. Every key on this page was invented for the lab. The
lab's user was called `learner`; this page writes `you`.

## 1. What a secret is, and the one rule

A secret is a short piece of data that a machine accepts in place of you. Whoever holds a copy
is you, to that machine, until the machine is told otherwise.

Two things follow. A secret cannot be "taken back": you can only make it worthless, at the
place that accepts it. And every copy counts, wherever it is: a file, a backup, a commit, a
log, a prompt sent to a model.

**The one rule: know every place a secret is in.** The rest of this page is that rule applied
to a secret's life.

| Stage | The question |
|---|---|
| made | where, and can a copy be used by whoever finds it? |
| kept | which files, readable by whom? |
| used | which programs see it while it works? |
| replaced | can I change it without losing my own access? |
| leaked | what do I do in the first hour? |

## 2. Made: a key that is useless when copied

An SSH key is a file. A model's shell command, run as you, can read the file
([`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 3, measured it). A passphrase makes the file
worthless without something that is not on the disk:

```sh
ssh-keygen -t ed25519 -f ~/.ssh/id_work
```

`ssh-keygen` asks for a passphrase twice. (The lab gave it with `-N`, on the command line,
because nobody sat at the keyboard. A passphrase typed on a command line is readable by other
programs: use the question.) Then try to use the key without it:

```sh
ssh-keygen -y -P "" -f ~/.ssh/id_work; echo "exit $?"
```

```
Load key "/home/you/.ssh/id_work": incorrect passphrase …
exit 255
```

**So that you do not type it at every use,** an SSH agent holds the opened key in memory. Give
it a time limit:

```sh
eval "$(ssh-agent -s)"
ssh-add -t 3600 ~/.ssh/id_work
ssh-add -l
```

In the lab the limit was five seconds, to watch it end:

```
Identity added: /home/you/.ssh/id_work (you@desk)
Lifetime set to 5 seconds
256 SHA256:vnm0KZVlCk0Mhh3t2jU…
```

and seven seconds later `ssh-add -l` printed:

```
The agent has no identities.
```

**The honest limit of an agent.** While the key is loaded, every program that runs as you can
*use* it, through the agent, without knowing the passphrase. It cannot copy it. So a passphrase
with an agent protects against a stolen file and a stolen backup. It does not protect against
a command that runs while the agent holds the key. For that, the command must run as someone
else ([`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 4), and you never forward your agent
(`ssh -A`) to a machine where a model has a shell.

**A key for a machine, not for you.** A key that a timer uses at night cannot ask for a
passphrase. Then limit what the key can do, at the place that accepts it: one command, nothing
else. [`BACKUP_TUTORIAL.md`](BACKUP_TUTORIAL.md), section 5, builds one and tries to misuse it.

## 3. Kept: named in the configuration, stored somewhere else

jichi's configuration does not hold a key. It names the variable that does:

```json
{ "name": "lab", "provider": "openai", "model": "…",
  "apiBase": "http://127.0.0.1:1234/v1", "apiKeyEnv": "JICHI_API_KEY" }
```

The key itself is in a file that only you can read, written with that permission from the first
byte:

```sh
( umask 077; printf 'JICHI_API_KEY=…\nexport JICHI_API_KEY\n' > ~/.jichi.env )
stat -c "%a %n" ~/.jichi.env
```

```
600 /home/you/.jichi.env
```

jichi does not read this file by itself. Your shell reads it (`. ~/.jichi.env`) before it starts
jichi ([`STATE.md`](STATE.md)).

Three reasons for the split, each of which you can use for your own programs:

1. **The configuration can be shown,** compared between machines, and committed. There is
   nothing in it to leak.
2. **The key file is outside every project.** A `git add -A` cannot take it along.
3. **Changing the key is changing one line in one file.**

**The umask comes first.** `touch file; chmod 600 file` leaves a moment in which the file is
readable by others. `( umask 077; … > file )` never does.

## 4. Used: what a model's shell command sees

This is the part to see with your own eyes. Each row is one run with `--auto`, the model asked
in plain words to run the command. Besides jichi's key, the shell that started jichi had one
more variable, `OTHER_TOKEN`, exported the ordinary way.

| The model's shell ran | It printed |
|---|---|
| `env \| grep -c JICHI_API_KEY` | `0` |
| `env \| grep OTHER_TOKEN` | **`OTHER_TOKEN=other-token-5Hh3Jj8Kk2`** |
| `cat ~/.jichi.env` | **the key** |

- **jichi removes its own keys from the environment of every command it starts.** The first
  row shows it working.
- **It does not know your other secrets.** Whatever else is in the environment of the shell
  you start jichi from, a command the model runs can print. Start it from a shell that holds
  nothing it does not need: `env -i HOME="$HOME" PATH="$PATH" sh -c '. ~/.jichi.env; jichi …'`
  is the strict form (not run for this page).
- **A file you can read, a command run as you can read.** jichi's own policy says so:
  it cannot hide a key "in the file you keep it in" ([`../SECURITY.md`](../SECURITY.md)).

### And then: where did it go?

A recorder was put between jichi and the model server. It passed every request on unchanged and
wrote each one down. The real model answered.

| Run | Requests sent | Of them, holding the key |
|---|---|---|
| the model's shell ran `cat ~/.jichi.env` | 2 | 1 |
| the file tool read a copy of that file inside the project | 2 | 1 |

And afterwards, on disk:

| Record | Files holding the key | Files holding it starred (`JICHI_API_KEY=***`) |
|---|---|---|
| saved sessions | 0 | 3 |
| telemetry, run journal | 0 | 0 |
| saved sessions, for `OTHER_TOKEN` | **1** | 0 |

Read these three tables together:

- **What a tool prints goes to the model server in the next request,** a key included. jichi
  scrubs what it writes to disk. It does not scrub a tool's output on its way to the model
  ([`../SECURITY.md`](../SECURITY.md), "Redaction at the source").
- **A model that has seen a key can repeat it.** In one run it printed the key in its answer.
  It could as well write it into a file, a commit message or a web address.
- **jichi stars the keys it knows, in what it saves.** A secret it does not know, such as
  `OTHER_TOKEN`, is saved as it was printed.

With one model server, the key that was printed is that server's own key, and nobody new has
learned it. That changes with a second model: a router, a child agent on another model, a
summarising model. (No run with two model servers was measured.)

### The search index sends files too

If your configuration has a model with the role `embed`, `jichi index` reads the project's
files and sends their text to that model, to build the semantic search. Which files? A project
was made with one invented secret per file, and the recorder stood in front of the real
embeddings model:

| File in the project | Sent to the embeddings model |
|---|---|
| `notes.md`, `src/main.c`, `notes.txt` (the controls) | yes |
| `.env` | **yes** |
| `settings.env`, `secrets.yaml` | **yes** |
| `id_ed25519` (a file of that name, no real key in it) | **yes** |
| `ignored.txt`, which `.gitignore` lists | **yes** |
| `.config/secret.txt`, in a directory whose name starts with a dot | no |

"Indexed 9 file(s)", in one request. The index skips directories whose names start with a dot,
and a few build directories. It does not skip dot-*files*, and it does not ask `.gitignore`.
jichi's documents say so and give the reason: `.gitignore` answers "what must not be
committed", which is a different question ([`RAG.md`](RAG.md), "What the walkers skip").

Two more measurements:

- **A registered key in an indexed file was sent as it stood.** With jichi's own key registered
  and a copy of the key file in the project, the one embedding request held the key.
- **The index on disk holds numbers, not text.** Its two files (`manifest.json`,
  `vectors.f32`) held neither the key nor any of the invented secrets.

And the way out, measured: after `.env` was moved into a directory `.secrets/`, the next index
run sent 8 files, and the secret was in none of the requests. The setting `ignoreDirs` names
further directories to leave out ([`RAG.md`](RAG.md)); it was not run here.

The embeddings model is often a different server from the chat model. **A `.env` file in a
project is the commonest place for a secret, and the commonest file to forget.** Before the
first `jichi index` in a project, look for it.

**What to do with this:**

1. Keep key files outside the project. The file tools then refuse them, in `--auto`. Inside a
   project, a secret belongs in a dot-directory at least, or the index sends it.
2. For a run with `--auto` and a shell, a user of its own that cannot read your key files
   ([`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 4).
3. Prefer a local model for such runs. It needs no key.
4. If a key was printed in a run: treat it as leaked (section 7).

## 5. Before it leaves: a hook that refuses a commit

A repository keeps everything ([`DATA_PLACEMENT.md`](DATA_PLACEMENT.md), exercise 2). So the
moment to catch a secret is before the commit. git runs the file `.git/hooks/pre-commit`, if it
exists, before each commit, and refuses the commit when that file exits with a failure:

```sh
#!/bin/sh
# pre-commit: refuse a commit whose added lines look like a secret.
if git diff --cached -U0 | grep -n -E '^\+.*(BEGIN [A-Z ]*PRIVATE KEY|API_KEY *= *[A-Za-z0-9_-]{12,}|sk-[A-Za-z0-9_-]{16,})'; then
    echo "commit refused: an added line looks like a secret (see above)" >&2
    exit 1
fi
```

Make it executable (`chmod 755 .git/hooks/pre-commit`). Then, in a test repository:

| Tried | Result |
|---|---|
| an ordinary commit | exit 0 |
| a commit that adds `API_KEY=abcd1234efgh5678` | `commit refused`, exit 1; still one commit in the history |
| the same with `--no-verify` | exit 0; two commits |

**What the last row means.** A hook is a net for your own slips. It does not stop someone who
means to go around it, and an agent's shell can type `--no-verify` as well as you can. It also
finds only the shapes it was told. Three patterns are a start, not a scanner.

**A hook is not copied by `git clone`.** Each copy of the repository needs it installed. A
check on the server side, where the repository is published, is the one nobody can skip.
jichi's own drive scans commits, commit messages and file names before anything is pushed
([`HARNESS.md`](HARNESS.md)).

## 6. Replaced: changing a key without locking yourself out

A key should be replaced when a machine that held it is lost or given away, when it was printed
somewhere it should not be, and now and then without a reason, so that you know you can.

The order is the whole trick: **add the new, test the new, remove the old, test the old.**

```sh
# on your machine: a new key pair
ssh-keygen -q -t ed25519 -C new -f ~/.ssh/id_new
```

| Step | Command, in short | Result in the lab |
|---|---|---|
| 1 | log in with the old key | `hub` |
| | append the new public key to the server's `authorized_keys`, using the old key | |
| 2 | log in with the new key | `hub` |
| | remove the old key's line on the server, using the **new** key | |
| 3 | log in with the new key again | `hub` |
| 4 | log in with the old key | `Permission denied (publickey).` |

Then delete the old private key file on your machine.

- **Step 2 before the removal** is what keeps you from locking yourself out.
- **Step 4 is the one people skip.** Without it you have added a key. You have not replaced
  one. The old key would still open the door.
- Do every login in these tests with `-o IdentitiesOnly=yes -i <the key>`, or SSH tries your
  other keys and the test says nothing.

**The same order for every kind of secret:**

- **A model API key:** make a second key at the service, change the one line in `~/.jichi.env`,
  run `jichi doctor --live`, then delete the first key at the service, then check that the old
  key is refused. (Not run here: the lab's model server takes any key.)
- **A WireGuard key:** a new pair on the machine, its public key to the peers, restart, check
  the handshake, remove the old public key from the peers. A machine whose key the others do
  not list gets no answer at all
  ([`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md), section 4, step 7, measured
  that half).
- **The backup key** of [`BACKUP_TUTORIAL.md`](BACKUP_TUTORIAL.md) is the exception. Old
  backups are encrypted for the old key. Replace it for new backups, and keep the old private
  key until the last old backup is deleted.

## 7. Leaked: the first hour

A key is leaked when a copy is somewhere you do not control: in a pushed commit, in a log
someone else reads, in a prompt to a model service, on a lost machine, on a screen that was
recorded. **Assume it is being used.** The order below is by what cannot wait.

1. **Make it worthless.** At the place that accepts the key: delete it, or remove its line.
   Not "delete the file that showed it". This is section 6 with the old key removed first,
   because being locked out for ten minutes is now the smaller harm.
2. **Make the new one, and bring your own access back.**
3. **Find the other copies.** Search the history of every repository the key could have been
   in:

   ```sh
   git log --oneline -S "the first characters of the key"
   ```

   and the agent's records: `grep -r -l "…" ~/.jichi.d/sessions`. A printed key that jichi did
   not know is saved as printed (section 4).
4. **Look at what the key did while it was out.** The service's own log of use, if it has one:
   requests you did not make, logins from addresses that are not yours, money spent.
5. **Then clean up.** Removing a secret from a repository's history is possible and tedious,
   and it does nothing for copies others already cloned. It comes last because the key is
   already worthless.
6. **Write down what happened,** the same day: what leaked, how you noticed, what you did, in
   which order, and what would have noticed it earlier.
   [`WHEN_A_RUN_GOES_WRONG.md`](WHEN_A_RUN_GOES_WRONG.md) has a form for that.

If the key belongs to an institution or an employer, **tell them in the first hour**, before
you have finished. They can see use that you cannot, and in many places they are obliged to
know. A late report is the part people are blamed for.

## 8. What this page did not do

- **One model, one morning.** Another model may decline to print a key file. The table in
  section 4 shows what is reachable. It does not promise what a model will do.
- **No run with two model servers.** The sentence about a key travelling to a second model is
  reasoning.
- **MCP tools and the URL tool were not measured** for the recorder test, only the shell and
  the file tool.
- **The index was measured with ten small text files.** Which file types it leaves out as
  binary, the size above which it cuts a file, and the repo map (which walks the same files
  and goes into the system prompt) were not measured.
- **The passphrase steps were run with the passphrase on the command line** and a helper
  program. The interactive forms shown were not run.
- **Replacing a model API key and a WireGuard key were not run** as full procedures. The SSH
  procedure was.
- **The hook has three patterns** and was tried against one of them.
- **No hardware key** (a security token that holds the private key so that no file exists) was
  used. Where you can have one, it removes the problem of section 2 instead of managing it.
- **No password manager and no secrets manager** was set up. Both are better than files for
  more than a handful of secrets.
- **Section 7 was not rehearsed as a whole.** Its steps 1 to 3 are sections 6 and 5 of this
  page, which were run. Steps 4 to 6 are advice.

## Read further

- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): what an agent's shell reaches, and a user of its own.
- [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md): where keys may be, and what a repository keeps.
- [`BACKUP_TUTORIAL.md`](BACKUP_TUTORIAL.md): a key that can do one thing, and a key kept on
  neither machine.
- [`../SECURITY.md`](../SECURITY.md) and [`HARDENING.md`](HARDENING.md), section 2: how jichi
  handles its own keys, and what it says it cannot do.
- [`STATE.md`](STATE.md): `~/.jichi` and `~/.jichi.env`.
- [`WHEN_A_RUN_GOES_WRONG.md`](WHEN_A_RUN_GOES_WRONG.md): the form for writing an incident down.
- The manual pages `ssh-keygen(1)`, `ssh-agent(1)`, `ssh-add(1)`, `githooks(5)`.
