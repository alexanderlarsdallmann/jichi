# Network topologies for development and testing with agents

*Eight arrangements of machines, from one laptop to two teams that never connect. For each: what
travels over which connection, where the key is, what goes wrong, and when to choose it.*

**Who this is for:** self-learners who run jichi, or any coding agent, on more than one machine,
or are about to. If you have one machine and one model on it, section 2 is all you need, and you
may stop there. **What you can do after reading it:** draw your own setup, name every connection
in it, and say for each what would happen if the wrong party read it or wrote to it. **What you
need first:** the six ideas of
[`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md), section 2. That page builds the
connections. This page decides which ones to build.

Each statement here carries one of three marks:

- **[M]** measured, in the tutorial's lab or in jichi's own record, and the place is named;
- **[R]** from jichi's project record: it happened, and the page that tells it is linked;
- **[P]** a proposal or a judgement of mine. Nobody measured it.

## 1. Four questions to ask of every connection

A topology is a set of machines and the connections between them. Before the pictures, the
questions. Ask them of each line you draw.

1. **What travels on it?** Prompts and file contents (to a model), commands (to a machine you
   drive), source code (to a repository), results (back to you).
2. **Who is on the wire?** Nobody (one machine), your own cable, your institution, a provider,
   the Internet.
3. **Which secret opens it, and where does that secret live?** An SSH key on your desk machine.
   An API key in a file. A VPN key on each machine.
4. **What can the far end do to the near end?** A model server only answers. A machine you log
   in to with SSH can do nothing to yours. A machine that logs in to **yours** can do what its
   user can do.

The fourth question is the one people skip. It decides the direction of every arrow below.

## 2. T1: one machine

```
+--------------------------------------+
|  your machine                        |
|  jichi ----> 127.0.0.1:1234  model   |
+--------------------------------------+
```

- **Travels:** everything, and none of it leaves the machine.
- **On the wire:** nobody. There is no wire.
- **Secret:** none. A local model server needs no key.
- **Goes wrong:** the model server is started bound to `0.0.0.0` and the whole network can use
  it. Check with `ss -ltn`: the line must read `127.0.0.1:1234`, not `0.0.0.0:1234` or `*:1234`.
- **Choose it:** always first. Every other topology on this page is this one with a part moved
  away, and each move must have a reason.

**For learning, T1 is enough.** A model of a few gigabytes on your own machine teaches the whole
loop: a prompt, a tool call, a result, an answer. [`LOCAL_MODELS.md`](LOCAL_MODELS.md) has the
set-up, and [`LOW_MEMORY.md`](LOW_MEMORY.md) says what small machines can carry.

## 3. T2: the model on another machine of yours

```
+-----------+      SSH tunnel, or a private network      +----------------------+
|  desk     | ========================================== |  model host          |
|  jichi    | ---> 127.0.0.1:1234 ~~~~~~~~~~~~~~~~~~~~~> |  127.0.0.1:1234      |
+-----------+                                            +----------------------+
```

- **Travels:** every prompt, which includes the contents of every file the agent read, and every
  answer.
- **On the wire:** whoever runs the network between the two machines. So the connection is
  encrypted: an SSH tunnel, or a private network, or both.
- **Secret:** the SSH key on `desk`, and the VPN keys on both.
- **Far end can:** answer. It cannot reach into `desk`.
- **Goes wrong:** the tunnel closes, and a run fails at once with `error: http error` and exit
  code 1 [M: tutorial, section 6]. Or the model server is bound to the private network's
  address "to make it simpler", and every program on every machine of that network can use it.
- **Choose it:** when the machine with the graphics card is not the machine you sit at.

**The decision in it:** the model server stays on `127.0.0.1`, and the connection comes to it.
*Rejected:* binding the model server to an address others reach. A bind is the first lock, and a
firewall the second. Giving up the first means every later mistake in the second is an open
door. *Measured* [M: tutorial, section 4, step 8]: a server bound to every address was reachable
from the ordinary network although a private network existed.

## 4. T3: a model behind a gateway you do not run

```
+-----------+          HTTPS, an API key           +---------------------------+
|  desk     | -----------------------------------> |  gateway (an institution, |
|  jichi    |                                      |  a company), many models  |
+-----------+                                      +---------------------------+
```

- **Travels:** the same as in T2. **It leaves your machines.**
- **On the wire:** HTTPS hides it from the network. The gateway's operator can read all of it,
  and so can whoever the gateway passes it on to.
- **Secret:** the API key. In jichi it lives in a file readable by you only, and the config
  names the environment variable, never the key itself ([`STATE.md`](STATE.md)).
- **Goes wrong, three ways** [R]:
  - **Money.** A key that reaches free models often reaches priced ones too. jichi's own project
    lost about ten dollars of a shared key to a model that had no price declared, past a warning
    that said so ([`ANECDOTES.md`](ANECDOTES.md), number 63).
  - **A name that is nearly right.** One model id answered with an error. The same id without
    its prefix answered correctly, because it was routed to a different, priced provider
    ([`ANECDOTES.md`](ANECDOTES.md), number 68).
  - **Data you may not send.** [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md) is about this.
- **Choose it:** when the task needs a model your own machines cannot run, and the data may
  leave them.

**Behind a VPN you do not run.** Many institutions offer their gateway only inside their VPN.
Then the picture has one more layer, and one more party: the VPN's operator sees which machines
you talk to, and the gateway's operator sees what you say. Your own tunnel or private network
can run inside the institution's VPN [P: not run here].

## 5. T4: the agent on another machine, driven from your desk

```
+-----------+     ssh (you log in THERE)     +---------------------------+
|  desk     | -----------------------------> |  work machine             |
|  you      |                                |  jichi, the repository,   |
+-----------+                                |  the build, the tests     |
                                             +---------------------------+
```

- **Travels:** your commands, and what the agent prints.
- **Far end can:** nothing to `desk`. The arrow points away from you. This is the safe
  direction.
- **Secret:** your SSH key on `desk`. And the model's key, **on the work machine**: an agent
  that runs there needs it there.
- **Goes wrong:** you forward your SSH agent (`ssh -A`) "to push from there", and a command the
  model runs on the work machine can use your identity on every machine that trusts it. Do not
  forward your agent to a machine where a model has a shell [P].
- **Choose it:** when the code must be built and tested on that machine: a server, a board, a
  different operating system.

[`REMOTE_SSH.md`](REMOTE_SSH.md) is the working guide: one-shot runs, long runs in `tmux`, the
config sent inline so that nothing is left on the far machine.

## 6. T5: a test rig that borrows your model

```
+----------------------------+   ssh -R 1234:127.0.0.1:1234   +----------------------+
|  workstation               | -----------------------------> |  guest / board       |
|  model on 127.0.0.1:1234   | <~~~~~~~ model requests ~~~~~~ |  jichi under test    |
+----------------------------+                                +----------------------+
```

- **What it is:** T4 turned around for the model. The machine under test is small, or old, or
  another operating system. It cannot hold a model. The workstation logs in to it and, on that
  same connection, lends it one port.
- **Travels:** the guest's prompts come back to the workstation's model.
- **Far end can:** use that one port. Nothing else of the workstation.
- **Secret:** the workstation's SSH key. **No key at all on the guest.**
- **Choose it:** for every test machine. jichi's platform rows are driven this way, with the
  model server staying bound to `127.0.0.1` on the workstation [R:
  [`PLATFORMS.md`](PLATFORMS.md)]. The tutorial's lab used the same line [M: tutorial,
  section 6].

**Three rules for test networks:**

1. **A test machine gets no secret it does not need.** With T5 it needs none. A test that
   requires a real credential on the rig is a test to redesign [P].
2. **A test machine has no way to anything that matters.** It may be reached. It reaches one
   port. Not the home directory, not the institution's network, not the repository's push
   address.
3. **A rig's output goes outside the tree it tests** [R]. A rig that writes into the repository
   it is testing has been three separate mistakes in jichi's record.

**An honest limit** [R]: every gate a rig runs is offline. All of them can be green on a machine
where no model was ever called. jichi's rule is that a platform counts as tested only when a
model has been driven on it: one text turn and one turn that uses a tool
([`PLATFORMS.md`](PLATFORMS.md), "Driven").

## 7. T6: several agents on one machine, and a gate they cannot touch

```
+------------------------- one host -------------------------+
|   lead agent                                               |
|     |  hands out tasks                                     |
|     v                                                      |
|   worker   worker   worker    (each in its own work tree)  |
|     \        |        /                                    |
|      +---> a branch of proposals                           |
+-------------------------|----------------------------------+
                          v
        +-----------------------------------+        +----------------------+
        |  the gate: another user, or       | -----> |  the main branch,    |
        |  another machine. Runs the tests. |        |  the published copy  |
        |  It alone may move the main       |        +----------------------+
        |  branch.                          |
        +-----------------------------------+
        +-----------------------------------+
        |  the records: where no agent's    |
        |  shell can write or delete        |
        +-----------------------------------+
```

- **What is new:** agents hand work to agents. The dangerous connection is no longer a network
  line. It is the file system and the repository they share.
- **Goes wrong** [R]:
  - **A model's shell deleted the data of two drives** in one night. The records lay where the
    agents' shell could reach them ([`ANECDOTES.md`](ANECDOTES.md), number 108).
  - **Two writers, one tree.** jichi takes a lease per work tree for this. On a file system
    without locking, the lease is advice and not a guarantee ([`../SECURITY.md`](../SECURITY.md)).
  - **An agent that judges its own work.** A worker that can move the main branch has no gate.
- **Three decisions, each with what was rejected:**
  - **The gate is a different user or machine, and only it moves the main branch.** *Rejected:*
    "the lead agent merges when the tests pass". The lead ran the tests it merges on. [R:
    [`HARNESS.md`](HARNESS.md).]
  - **Records are pushed off the machine as they are written.** *Rejected:* "we will copy them
    at the end". The end was the deletion. [R]
  - **Workers get no credentials for anything outside.** No push key for the published
    repository, no priced model. The gate holds those. [P, and it is how the drives are set up.]
- **Choose it:** when one task is too large for one agent's attention.
  [`DRIVING_A_TEAM.md`](DRIVING_A_TEAM.md) and [`TUTORIAL_ORCHESTRATION.md`](TUTORIAL_ORCHESTRATION.md)
  are the guides.

## 8. T7: two systems that never connect

```
+----------------------+                                +----------------------+
|  system A            |      a shared repository       |  system B            |
|  its agents, its     | --> branch "mailbox/A"         |  its agents, its     |
|  gate, its main      |        branch "mailbox/B" <--  |  review, its patches |
|  branch              |                                |                      |
+----------------------+                                +----------------------+
       each reads the other's branch. Neither logs in to the other.
```

- **What it is:** two teams, each of people and agents, on two machines. They cooperate through
  one git repository and nothing else. Each writes numbered messages as files into a branch of
  its own. Each reads the other's branch and writes an acknowledgement line. Work travels as
  patch files that name the exact commit they apply on.
- **Travels:** text files and patches, through a repository both may already use.
- **Far end can:** nothing. No login, no shared file system, no shared model, no shared key.
  **A message is data.** Neither side executes what the other writes. Each decides what to do
  with it.
- **Goes wrong** [R: jichi's independent review of 2026-11-24 worked this way]:
  - **A patch made for a commit that is no longer the newest.** One side's main branch moves
    while the other works. Of 34 patch files sent, one conflicted after 67 new commits, and four
    needed a three-way merge.
  - **A message that says more than was checked.** The receiver acts on it. Corrections travel
    as new messages, never as edits: a message, once sent, does not change.
  - **Slowness.** A question takes minutes to hours. This is a cost, and the price of the next
    point.
- **The decision in it:** the only shared thing is one that keeps history and cannot be changed
  silently. *Rejected:* a chat between the two agents, a shared directory, one side logging in
  to the other. Each is faster. Each lets one system's mistake act in the other without a
  record. *Rejected too:* either side pushing to the other's branches. One writer per branch
  means no conflict to resolve and no doubt about who wrote what.
- **Choose it:** for an independent review, for two institutions, for a team and its auditor.
  Whenever "the other side is wrong" must stay a possible finding.

## 9. T8: a fleet of small machines

```
                      +--> ssh --> board 1   (jichi, a scratch workspace)
+----------------+    |
|  supervisor    | ---+--> ssh --> board 2
|  the model     |    |
+----------------+    +--> ssh --> a guest
        ^                                 |
        +-------- ssh -R, the model ------+
```

- **What it is:** T5 many times, with a task pushed to each device over the connection the
  supervisor already holds.
- **The decision in it** [R: [`DISTRIBUTED.md`](DISTRIBUTED.md), section 1c]: no shared file
  system and no queue. *Rejected:* a network file system under a task queue. The queue's safety
  rests on a rename that is atomic on a local disk and is not on a network one. Pushing the
  task over the supervisor's own connection gives each task to exactly one device, with nothing
  to lock.
- **Three things it inherits:** devices hold no model; each device's time limit follows its
  measured speed while its token budget does not; each agent is fenced into a scratch workspace
  that it owns.
- **Honest state:** jichi's own analysis calls this "what works today, what does not, and what
  it would cost". Read it before you build on it.

## 10. Choosing, for development and for testing

| You want to | Take | Because |
|---|---|---|
| learn how an agent works | T1 | nothing leaves the machine, nothing to secure |
| use a stronger machine's model | T2 | the model moves, your files and keys stay |
| use a model you cannot run | T3 | and read [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md) first |
| build on a server or a board | T4 | the arrow points away from your desk |
| test on another system | T5 | the test machine holds no secret |
| let several agents share a task | T6 | a gate they cannot touch |
| have work checked independently | T7 | nothing shared but a history |
| measure many small devices | T8 | one task per device, by push |

**Development and testing want opposite things.** A development set-up should be convenient,
because you live in it. A test set-up should be poor: no secrets, no way out, nothing you would
miss. So they are different networks [P]:

- **your own machines** (desk, model host): a private network, as in the tutorial;
- **test machines and rigs:** reached by SSH from the workstation, one borrowed port, and not
  members of the private network at all;
- **machines where agents run unattended:** as for test machines, and
  [`AGENT_SECURITY.md`](AGENT_SECURITY.md) says why.

*Rejected:* one private network with every machine in it. It is the least work. It also means
that the weakest machine, the board on the shelf with a default password or the guest with an
old kernel, is a member of the network your desk trusts. In the tutorial's lab, a model's shell
command on one member read a service on another [M: tutorial, section 7].

## 11. What this page did not do

- **T2, T5 and parts of T4 were run** for this page, in the tutorial's lab of three virtual
  machines. **T1** is every local run in jichi's record.
- **T3, T6, T7 and T8 are told from jichi's record**, not re-run here. T7 is the arrangement
  this page was written in.
- **Nothing was measured over a real Internet connection**, with real loss, delay or a changing
  address.
- **The split into three networks in section 10 is a judgement.** It was not built as three
  networks and attacked.
- **No topology with a second person's machines** (a team's shared model server, a class of
  students) was run. Section 3's warning about binding applies there with more force, and the
  right design for it is not on this page.

## Read further

- [`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md): building the connections, step
  by step.
- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): what an agent can do from inside each topology.
- [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md): which data may be on which machine.
- [`REMOTE_SSH.md`](REMOTE_SSH.md), [`DISTRIBUTED.md`](DISTRIBUTED.md),
  [`HARNESS.md`](HARNESS.md), [`DRIVING_A_TEAM.md`](DRIVING_A_TEAM.md): the working guides
  behind T4, T8 and T6.
- [`PLATFORMS.md`](PLATFORMS.md): the test machines jichi has been driven on.
