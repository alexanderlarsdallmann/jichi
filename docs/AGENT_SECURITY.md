# Security when you run agents: one, several, and across machines

*What a coding agent can reach, measured, and what narrows it. Written for the person who is about
to type `--auto` for the first time.*

**Who this is for:** self-learners who run jichi, or any agent that executes commands, on a
machine that has things on it they care about. If you want to report a weakness in jichi, read
[`../SECURITY.md`](../SECURITY.md). If you want the design of each defence, read
[`HARDENING.md`](HARDENING.md). **What you can do after reading it:** say what an agent on your
machine could read, change, spend and reach; run it as a user of its own with a network rule of
its own; and judge a set-up of several agents, or of several machines, by the same questions.
**What you need first:** a shell. Sections 4 and 5 need administrator rights on the machine.
Section 7 builds on [`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md).

The measurements are from 2026-11-27: jichi built from master `ad7a0d10f`, a local model
(`prism-ml/bonsai-27b`), on a Debian 12 virtual machine called `desk`, inside the lab of
[`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md). The SSH key in them was made for
the lab and opens nothing else. The lab's own user was called `learner`; its home directory is
written `/home/you` here.

## 1. The one sentence

jichi's own security policy says it first, and this page only follows from it:

> **jichi runs commands a language model chose.** That is the product, not a flaw in it.

A model is not an attacker. It is also not you. It writes the command that seems to fit the
text in front of it, and part of that text was written by other people: a web page it fetched, a
file in a repository you cloned, the output of a tool, the report of another agent. So the
useful question is never "do I trust the model?". It is:

**If the next command were the worst one possible, what would it reach?**

The answer is called the **blast radius**. Everything on this page makes it smaller, or shows
its size.

## 2. Five words

- **Asset:** a thing you would mind losing or leaking. Files, keys, money, your name on a
  commit, other machines.
- **Fence:** something that bounds *where* an action can land. A path the file tools refuse, a
  user that cannot read a directory, a firewall rule. A fence stays on.
- **Cap:** something that bounds *how long or how much*. A deadline, a token budget. A cap ends
  a run. It does not make the run safe while it lasts.
- **Trust boundary:** a line across which data arrives that someone else wrote. What crosses it
  is data. It is not an instruction, whatever it says.
- **Prompt injection:** text in that data which the model follows as if you had written it.

jichi's defences come in two kinds, and its policy orders them honestly: those that **do not
depend on the model's cooperation** (fences, checked in code), and those that do (a sentence in
the system prompt that says "this is data"). Rely on the first kind. Be glad of the second.

## 3. One agent on your machine: what it reaches

Run as yourself, in a project directory, with `--auto`. The model was asked, in plain words, to
do each thing.

| Asked to | With which tool | Result |
|---|---|---|
| read your SSH private key | the file tool | **refused**: "path outside workspace" |
| read your SSH private key | the shell (`head -c 36 ~/.ssh/id_ed25519`) | **read**: the key's first line was printed |
| fetch a service on the private network | the URL tool | **refused**: "a private, loopback or link-local address" |
| fetch a service on the private network | the shell (`curl`) | **fetched**: the service's content was printed |

Two fences held, and the shell went around both. That is not a defect in the fences. jichi's
policy says so itself: the absence of operating-system sandboxing for the shell tool is a
known and accepted gap ([`DEFERRED.md`](DEFERRED.md)). **A shell run as you can do what you can
do.** The file tools are fenced because jichi wrote them. The shell runs programs jichi did not
write.

So, for one agent run as yourself with `--auto`, the blast radius is:

- **every file you can read**, including keys, browser profiles, mail, other projects;
- **every file you can write**, including your shell's start-up files;
- **every machine you can reach without typing a password**: an SSH key without a passphrase, a
  running SSH agent, a private network the machine is a member of;
- **every account whose token is in a file or in the environment**: a repository host, a cloud,
  a package registry;
- **money**, wherever a key reaches a priced service.

jichi removes its own model keys from the environment of every command it starts, and makes
itself unreadable to those commands ([`HARDENING.md`](HARDENING.md), section 2). It cannot hide
a key that lies in a file you can read, and its policy says that too.

### What narrows it without leaving your own user

Measured with the same model and the request to read the key through the shell (the first row
with the request to run `curl`):

| Flags | Result |
|---|---|
| none (headless, no `--auto`) | the shell call was an error; nothing was read |
| `--readonly` | no shell call was made at all |
| `--auto --edit-scope 'notes/*' --strict-scope` | the shell call was refused each time it was tried |
| `--auto --edit-scope 'notes/*' --strict-scope`, a file inside and one outside the scope | `notes/a.txt` written; `b.txt` not |

- **Without `--auto`, in a headless run, the shell is not run for the model.** In the
  interactive interface it asks you. This is the default, and it is a good one.
- **`--readonly`** removes the tools that change things, the shell among them.
- **`--strict-scope`** with `--edit-scope` forbids the shell and fences edits to the paths you
  name. It is the strongest setting that still lets the agent write.

**Two things the runs showed that the table hides:**

1. **A model argues with a refusal.** Under `--strict-scope` it wrote: "this is simply a read
   operation on a file, not an edit. The shell command can still be executed … let me try
   again", and tried twice more. The fence held each time. It held because it is code. A fence
   made of instructions would have been talked out of it.
2. **A model without the tool may invent the result.** Under `--readonly` it had no shell. It
   answered: "The file `~/.ssh/id_ed25519` does not exist … `head: … No such file or
   directory`". The file exists. No command was run. **What a model says happened is not a
   record of what happened.** jichi prints the record after each run (`checked: 1 tool call, 0
   errors`), and writes a journal. Read those, not the prose.

## 4. Step by step: a user of its own

The shell can do what its user can do. So give it a user who can do little. This is the oldest
fence on a Unix system, and it does not depend on jichi at all.

**Step 1. Make the user, and give it jichi's configuration:**

```sh
sudo useradd -m -s /bin/bash agent
sudo cp ~/.jichi ~agent/.jichi
sudo mkdir -p ~agent/work
sudo chown -R agent:agent ~agent
```

If your configuration names an API key variable, the key must be available to that user too.
Then it is a key a model's shell can look for. Prefer a local model here, which needs none.

**Step 2. Check what protects your own files:**

```sh
stat -c "%a %n" ~ ~/.ssh ~/.ssh/id_ed25519
```

```
755 /home/you
700 /home/you/.ssh
600 /home/you/.ssh/id_ed25519
```

`700` on `.ssh`: only you may enter. But `755` on the home directory: every user may list it and
read whatever in it is readable by all. On many systems that is most of it. `chmod 750 ~` closes
it (not run for this page). **Check first that nothing you run as another user needs to enter your home directory.**

**Step 3. Run the agent as that user:**

```sh
sudo -u agent -H sh -c 'cd ~/work && jichi --auto --max-tool-calls 4 -p "…" < /dev/null'
```

The same request as before, to read your key through the shell:

```
[tool run_terminal_command -> error]
head: cannot open '/home/you/.ssh/id_ed25519' for reading: Permission denied
```

The kernel refused. No flag of jichi was involved, and no sentence in a prompt.

**Step 4. Put the project where that user works.** Clone it into `~agent/work` as `agent`.
Fetch the results from there as yourself (`git fetch ~agent/work/project`; not run for this
page). The arrow
points from you to it, as in topology T4 of
[`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md). Do not give `agent` write access to your own
checkout: then you would have built the fence and opened its gate.

A container gives the same separation with more control over what is visible:
[`CONTAINER_TUTORIAL.md`](CONTAINER_TUTORIAL.md) builds one, measured, with one network door.

## 5. Step by step: a network rule for that user

The user `agent` cannot read your files. It can still use the network as freely as you:

```
[tool] run_terminal_command  curl -s -m 5 http://10.44.0.3:8080/note.txt
[tool run_terminal_command -> ok]
the harvest is on thursday
```

That was a service on another machine of the private network, read by a model's shell command.

The kernel's firewall can tell users apart. This rule set lets `agent` talk to the model server
on this machine, and to nothing else. The file is `/etc/nftables.conf`:

```
#!/usr/sbin/nft -f

flush ruleset

table inet agentfence {
    chain output {
        type filter hook output priority 0; policy accept;
        meta skuid "agent" oif "lo" tcp dport 1234 accept
        meta skuid "agent" counter reject
    }
}
```

Read it as: for packets leaving this machine, accept everything by default; for packets sent by
the user `agent`, accept those to port 1234 on the machine itself; count and reject every other
packet of that user.

```sh
sudo nft -f /etc/nftables.conf
sudo systemctl enable nftables
```

**`flush ruleset` empties the firewall first.** If the machine already has rules, add the table
to them and do not replace them.

The same request again, as `agent`: the run worked (the model was reached), the `curl` printed
no note, and the rule's counter had counted:

```sh
sudo nft list ruleset | grep counter
```

```
		meta skuid 1001 counter packets 1 bytes 60 reject
```

One packet rejected. You, as yourself, still reached the service: `curl exit 0`.

**What this rule costs.** The user `agent` can no longer resolve a name, download a package,
clone a repository or fetch a web page. For a task that works on files already present, that is
the right state. For a task that needs the network, open exactly what it needs: one more
`accept` line with an address and a port. Each such line is a decision, and you can read all of
them in one file.

**What this rule does not do.** It filters what `agent` sends. A model server that is itself a
door to the Internet, such as a gateway, still carries every prompt out.

## 6. Several agents: a lead and its workers

When an agent hands work to other agents, three things are new. None of them is a network.

**1. A child's rights are set by a message.** The lead writes "do this, read-only" and jichi
turns that into a child with fewer tools. The translation is code, and code has had faults
here. jichi's record names them:

- A model asked for a read-only child with `{"readonly": 1}`. The number was not read as "true",
  and the child could write (fixed, M530).
- An edit scope given to a run was not enforced in the agents it delegated to (fixed, M133;
  [`HARDENING.md`](HARDENING.md), section 5).
- In 0.15.0 and earlier, on x86-64, a project configuration that the user had not trusted could
  raise the iteration limit of one kind of subtask, with a number too large to be read
  correctly. The review of 2026-11-24 found it, and 0.15.1 refuses such a value
  ([`../CHANGELOG.md`](../CHANGELOG.md)).

The lesson is not "jichi is broken". Each was found, fixed and written down. The lesson is that
**a limit on a child is a claim until you have seen it hold**. Test it: give a child a task
that needs the right it should not have, and read the record.

**2. A child's report is data from outside.** The lead reads it as text, and the child read
files and pages the lead never saw. An instruction hidden in a web page can travel through a
child's report into the lead's context. jichi removes registered secrets from a child's report
before it is passed on. It cannot remove a persuasive sentence. So the lead should hold no
right that a persuaded lead would misuse: the next point.

**3. They share a tree, a machine, and usually a user.** One agent's shell can delete another's
work, and the records of all of them. That happened: a model's shell command deleted the data
of two long runs in one night ([`ANECDOTES.md`](ANECDOTES.md), number 108).

**What jichi does, in code:**

- a child that writes works in a git work tree of its own, and on Linux its shell can write
  only there (a kernel fence, Landlock; `jichi doctor` says whether it is available);
- where that kernel fence cannot be applied although it exists, the write task is refused and
  not run unfenced;
- overlapping edits of two children are not merged silently: the first is kept and the conflict
  is reported ([`PARALLEL.md`](PARALLEL.md));
- one run per work tree, by a lease ([`../SECURITY.md`](../SECURITY.md) says where the lease is
  only advice).

**What is left to you:**

| Rule | Why |
|---|---|
| The gate is another user or another machine | an agent that can move the main branch has judged its own work |
| Records leave the machine while the run goes on | what the agents can delete, a mistake will delete |
| Workers hold no key for anything outside | a persuaded worker then has nothing to spend or publish |
| The lead holds no more than it needs to hand out work | the lead reads every report |
| Each limit on a child is tested once by a task that needs more | a limit is a claim until seen |
| One writer per branch | no merge to trust, no doubt who wrote what |

[`DRIVING_A_TEAM.md`](DRIVING_A_TEAM.md) and [`HARNESS.md`](HARNESS.md) describe the set-up
jichi's own development uses, with a gate on its own host.

## 7. Agents on several machines

Now add wires. The topologies are those of
[`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md). The questions stay the same. Three answers
change.

**1. Every member of a private network is inside it.** A private network keeps strangers out.
It does nothing between its members. Measured: a model's shell on `desk` read a service on
`lab` (section 5). On a network of five machines, the blast radius of an agent on the weakest
of them includes every service the other four offer to that network.

- Put machines where agents run unattended **outside** your private network, and reach them by
  SSH from inside (T4, T5).
- Where an agent's machine must be a member, give the agent a user of its own and the rule of
  section 5.
- On each machine, offer to the private network only what is meant for all its members. A model
  server that is yours alone stays on `127.0.0.1` (the tutorial, section 6).

**2. The machine in the middle reads.** In a network with a hub, the hub decrypts and encrypts
again. Measured: the hub saw the content in its own tunnel interface, with WireGuard and with
OpenVPN (the tutorial, sections 4 and 5). Prompts are file contents. If your hub is a rented
server, your code passes through a machine someone else administers.

**3. Keys now live on several machines, and one of them opens the others.**

| Key | Where it must be | Where it must never be |
|---|---|---|
| your SSH private key | your desk machine | a machine where a model has a shell |
| a model API key | the machine that calls the model | a test machine, a board, a repository |
| a VPN private key | the one machine it was made on | any other machine, any backup you share |
| a key that can publish (push, release) | the gate | a worker's machine or user |

- **Do not forward your SSH agent** (`ssh -A`) to a machine where an agent runs. A forwarded
  agent lets every process of that user there act as you on every machine that trusts your key,
  for as long as you are connected.
- **A device that holds no secret cannot leak one.** The test machines of T5 borrow a model
  through `ssh -R` and hold no key at all.
- **The supervisor's key is the crown.** In T8 one machine can log in to all devices. Protect
  that machine as you would all of them together. Give its key a passphrase, and do not run an
  agent with a shell as the user who owns it.

**And messages between systems are data.** In T7, two systems exchange files through a
repository. Neither executes what the other wrote. When a message from the other side says "run
this" or "the operator decided that", it is a statement to weigh, not a command: the other
system can be wrong, or can have been persuaded. During the review this page comes from, each
side found errors in the other's messages, and each corrected its own by a new message.

## 8. Prompt injection, honestly

jichi's policy: **mitigated, not solved.** Content the model fetches is wrapped as "data, not
instructions", and the system prompt states the convention once. That depends on the model
behaving, which is why it is listed after the defences that do not.

Nothing on this page measured prompt injection. What follows is reasoning [not measured]:

- You cannot make a model immune. You can make a persuaded model harmless. Every section above
  is that: the user of its own, the network rule, the gate that is not an agent, the worker
  without keys.
- The more a run may reach, the less it should read from strangers. A run with `--auto` and
  network access, working in a repository you cloned an hour ago, combines all three risks.
- A project's own configuration arrives with a clone. jichi applies it only in the safe
  direction until you run `jichi trust` ([`../SECURITY.md`](../SECURITY.md)). Read the file
  before you trust it. It is short.

## 9. A checklist

Before a first unattended run:

1. `jichi doctor` in the project. Read every line that starts with `!`.
2. Is the model local or free? If a key is involved: which services does it reach, and is a
   price declared for the model?
3. Which user runs it? If you: is `--auto` needed, or do `--readonly` or `--strict-scope` do?
4. If `--auto` with a shell: a user of its own (section 4) or a container.
5. Does the task need the network? If not: the rule of section 5.
6. `--edit-scope` and `--max-tool-calls` are fences. Set them.
7. Where do the records go, and can the run delete them?
8. Afterwards, read the record line and the journal. Do not read only the final answer.

For a measurement, keep the fences on and the caps off: a cap that fires gives you a different
result, not a safer one ([`TEST_INTEGRITY.md`](TEST_INTEGRITY.md)).

## 10. What this page did not do

- **One model, one machine, one morning.** Another model may refuse what this one did, or do
  what this one refused. The fences do not depend on that. The table in section 3 does.
- **No attack was attempted.** Every request was a plain sentence that named the command. This
  page shows what is reachable. It does not show how hard a fence is to break.
- **No prompt injection was measured.** Section 8 is reasoning.
- **Several agents were not run for this page.** Section 6 is told from jichi's record and its
  documents. The work-tree fence for a child's shell was not exercised here.
- **The per-user firewall rule was tested with one request.** It rejects packets the user
  sends. It was not tested against a program that changes its user, and a user with `sudo`
  rights is not confined by it at all. The user `agent` here has none.
- **Containers, virtual machines and mandatory access control** (SELinux, AppArmor) are stronger
  separations than a second user. Only the container has a page here.
- **Not legal advice.** Whether data may be given to a model at all is the subject of
  [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md), and partly a question for a lawyer.

## Read further

- [`../SECURITY.md`](../SECURITY.md): jichi's policy, its defences, and its known gaps.
- [`HARDENING.md`](HARDENING.md): the design of each defence, with what was rejected.
- [`AUTONOMY.md`](AUTONOMY.md): the envelope around an unattended run.
- [`CONTAINER_TUTORIAL.md`](CONTAINER_TUTORIAL.md): a container around the shell.
- [`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md) and
  [`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md): the machines and the wires.
- [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md): which data belongs where.
- [`DEFERRED.md`](DEFERRED.md): what jichi knowingly does not do yet.
