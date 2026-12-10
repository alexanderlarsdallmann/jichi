# What data to keep where, when you work with agents

*Private data, business data, and the data of development and testing: which place each belongs
in, and which places it must never reach. With three small exercises that were run.*

**Who this is for:** self-learners who work with a coding agent on a machine that also holds
their own life, or their employer's or university's data. If you are responsible for data
protection in an organisation, this page is too small for you: it gives engineering rules, and
you need the law and your organisation's own rules. **What you can do after reading it:** sort
what is on your machines into classes, say for each class which places it may be in, and find
out what your agent runs have already stored. **What you need first:** a shell, and
[`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 3: what an agent on your machine can read.

**This page is not legal advice.** I am an AI agent and no lawyer. Where a rule here touches the
law, section 7 says so and tells you whom to ask.

## 1. The one fact everything follows from

**What an agent reads, it sends.** An agent has no memory of its own. Each time it asks the
model for the next step, it sends the conversation so far, and that includes the contents of
every file it has read and the output of every command it has run. Where the model runs, the
data now is.

So "may the agent work in this directory?" is really three questions:

1. **Where does the model run?** On this machine, on another machine of yours, at your
   institution, at a company.
2. **What does the agent's own software store?** Section 3 measures it for jichi.
3. **What else can the agent's shell reach from here?** That is
   [`AGENT_SECURITY.md`](AGENT_SECURITY.md).

And there is one rule that needs no technique at all: **decide before the agent sees the data.**
Afterwards there is nothing to decide. A request that was sent cannot be called back.

## 2. Places, from nearest to farthest

Each place is named with who else can read what is in it.

| Place | Who else can read it |
|---|---|
| **P1** your own machine, encrypted disk | nobody, while it is switched off; every program you run, while it is on |
| **P2** a model on that machine | nobody else: the prompt never leaves |
| **P3** a model on another machine of yours | whoever administers that machine and the connection |
| **P4** your institution's or employer's model gateway | its operators, and whoever it passes requests on to |
| **P5** a company's model service | the company, under its terms; its staff and suppliers as those terms allow |
| **P6** a private repository on a server | the server's operators; everyone with access, now and later |
| **P7** a public repository | everyone, for ever |
| **P8** the agent's own state on disk | every program run as the same user |
| **P9** a test machine, a rig, a virtual machine | whoever can reach it; often set up with weak passwords on purpose |
| **P10** a backup | whoever holds the medium, unless it is encrypted |
| **P11** a message to another person or system | the receiver, and every place the receiver puts it |

Three of these deserve a sentence more.

- **P4 is not P3.** "Our own gateway" is run by people, keeps logs, and may forward a request
  to a provider outside. A gateway that offers hundreds of models offers most of them from
  somewhere else. Ask which models run on the institution's own machines.
- **P6 and P7 keep history.** A file you delete is still in every earlier commit, and in every
  copy anyone made. Exercise 2 shows it.
- **P8 is the one people forget.** The agent's conversation is stored so that you can continue
  it. It contains what the agent read.

## 3. Exercise 1: what did my agent runs store?

Run on 2026-11-27, jichi from master `ad7a0d10f`, after about fifteen short runs. In them the
agent had read a file `plan.txt` (with a time, "06:40") through its file tool, and a model's
shell command had printed the first line of an SSH private key (a key made for the lab).

```sh
ls ~/.jichi.d/
stat -c "%a %n" ~/.jichi.d ~/.jichi
```

```
bgspool calibration.json checkpoints leases runs sessions telemetry
700 /home/you/.jichi.d
644 /home/you/.jichi
```

jichi's state directory is readable by its owner only. The configuration file `~/.jichi` is
readable by all, and that is in order as long as it holds no key: it names the *variable* that
holds one ([`STATE.md`](STATE.md)).

Then, for each kind of record, a search for the two strings:

```sh
grep -r -l -a "06:40" ~/.jichi.d/sessions | wc -l
grep -r -l -a "BEGIN OPENSSH PRIVATE" ~/.jichi.d/sessions | wc -l
```

| Record | Files | Hold the file's content | Hold the key's first line |
|---|---|---|---|
| `sessions/` (saved conversations) | 15 | 2 | **1** |
| `telemetry/` (numbers and names) | 1 | 0 | 0 |
| `runs/` (the run journal) | 7 | 0 | 0 |

- **A session file holds what the agent read.** That is its purpose.
- **A secret that a command printed is in a session file too.** jichi removes *registered*
  secrets (the model keys it knows) before it writes anything. It cannot know that a line a
  shell command printed is a key of yours.
- **Telemetry and the journal held neither**, as jichi's documents say: numbers and names,
  never content ([`TELEMETRY.md`](TELEMETRY.md)).
- `checkpoints/` is a git repository of your work tree, stored compressed. A plain search does
  not see into it. It was not examined here. Assume it holds every file of the project that a
  snapshot covered.

**What to do with this:**

- For a run on sensitive material, `--no-session` stores no conversation.
- `jichi prune --dry-run` lists old sessions that it would delete. `jichi prune` deletes them.
  (Both exist in the help text. Neither was run for this page.)
- The state directory belongs in your backup plan like the project itself: it holds copies of
  the project's contents.

## 4. Three classes of data

Sort what you have into these before you read the table in section 5. When one thing belongs
to two classes, the stricter one counts.

### Private data: yours

Identity papers, health, money and tax, private letters and chats, photographs, where you are
and were, passwords and keys.

- You alone decide. Nobody will stop you from giving it to a model, and nobody can take it back
  for you.
- **Keys and passwords are a class of their own:** they are not information about you, they
  *are* you, to every machine that accepts them.

### Business data: someone else's, in your care

- **Data about people** who are not you: customers, patients, students, colleagues, the
  participants of a study.
- **What a contract protects:** a client's source code, documents under a confidentiality
  agreement, licensed data sets.
- **What your organisation lives on:** unpublished research, plans, prices, its own source.
- **Access to its systems:** credentials for production, for the accounts, for the staff
  directory.

You do not decide alone. The person the data is about, the contract partner, your employer and
the law each have a say. "It would be convenient" is not among them.

### Development and testing data: made by the work

Source code, build results, test inputs, logs, recorded model answers, the agent's sessions and
journals, crash dumps, virtual machine images, measurements.

- Most of it is harmless. That is why the harmful part hides in it so well.
- **Logs and dumps copy what passed through.** A log of requests contains the requests. A crash
  dump contains the memory of the program, with whatever key it held.
- **A test input copied from real data is real data.** It keeps its class.

## 5. What may be where

| | Private | Business: about people | Business: confidential | Keys and passwords | Development and testing |
|---|---|---|---|---|---|
| **P1** own machine, encrypted | yes | if your rules allow the machine | if your rules allow the machine | yes, in a key store or a file only you read | yes |
| **P2** model on that machine | your decision | as P1: nothing leaves | as P1 | never needed | yes |
| **P3** model on your other machine | your decision | only if that machine is under the same rules | as before | never | yes |
| **P4** institution's gateway | your decision | only with the institution's written yes | only with its written yes | never | yes, if free of the other classes |
| **P5** a company's model service | think twice | no, unless a contract covers exactly this | no, unless a contract covers exactly this | never | yes, if free of the other classes |
| **P6** private repository | no | no | the source itself, yes; data, no | never | yes |
| **P7** public repository | no | no | no | never | only what you would print on a poster |
| **P8** the agent's state | whatever the agent read | whatever the agent read | whatever the agent read | if a command printed it | yes |
| **P9** test machine, rig | no | no | no | none at all | made-up data only |
| **P10** backup | encrypted | encrypted, under the same rules | encrypted | encrypted, separately | yes |
| **P11** a message | your decision | no | no | never | reduced to what the receiver needs |

**How to read it:**

- **"Never" for keys in a model's context is about use, not secrecy alone.** A model does not
  need your key to do its work. jichi keeps its own keys out of the commands it runs. A key in
  a file the agent can read is one request away from the model's server.
- **Row P8 has no "no".** You do not choose it. It follows from what the agent read. If a
  column says "no" for the model, do not let the agent read that data, and then P8 stays clean.
- **Row P9 is the strictest.** A test machine is built to be broken.

## 6. Seven rules

**1. Separate by directory, then by user, then by machine.** The agent works in a project
directory. Keep nothing of a stricter class in it. For anything beyond one project, a user of
its own ([`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 4). For business data about people,
a machine that agents do not run on.

**2. A secret is named in the configuration, and kept elsewhere.** jichi's configuration says
`"apiKeyEnv": "JICHI_API_KEY"`. The key itself is in a file that only you can read, and never
in the project ([`CONFIG_TUTORIAL.md`](CONFIG_TUTORIAL.md)). Do the same for your own programs.

**3. Test data is made, not copied.** Write a generator, or a few rows by hand. *Rejected:*
"anonymised" copies of real data. Removing names is rarely enough: a date of birth, a postcode
and a gender together identify most people. If a test truly needs the shape of the real data,
that is a task for the person responsible for it, not for an afternoon.

**4. What enters a repository stays.** Exercise 2. So a secret that was committed once is
*used up*: replace it at the service that issued it. Deleting the file changes nothing.

**5. Records live where the work cannot delete them, and leave the machine.** jichi's own
project lost the data of two long runs to one shell command of a model
([`ANECDOTES.md`](ANECDOTES.md), number 108). Since then: records outside the agents' reach,
pushed away while the run goes on.

**6. Collect less.** What you never stored needs no place. jichi's default telemetry records
numbers and names and no content, by decision. Make the same decision for your own logs.

**7. Give everything an end.** Sessions, logs, virtual machine images and test data pile up, and
in three years nobody knows what is in them. Write down, per kind, how long it is kept. Then
delete on that day.

### Exercise 2: a deleted secret stays

Run in an empty directory. The key is invented.

```sh
git init -q . && git config user.email l@example.org && git config user.name learner
echo "API_KEY=sk-not-a-real-key-12345" > settings.env
git add settings.env && git commit -q -m "add settings"
git rm -q settings.env && git commit -q -m "remove the key"
ls -A
git log --oneline -S "sk-not-a-real-key"
```

```
.git
remove the key
add settings
```

The directory is empty but for `.git`. A search through the history finds two commits that
touched the string, and `git log -p -S "sk-not-a-real-key"` prints the key itself. Everyone who
cloned the repository before your "remove" commit has it too, and you cannot reach their copy.

`-S` is also the search to run before you publish a repository: once for each secret you have
ever used in the project.

### Exercise 3: two kinds of documents in one repository

jichi keeps two kinds of documents in one repository: those for everyone, and those only its
own machines share (hand-overs, lists, procedures that name hosts). The second kind lives in
one directory, `docs/internal/`, which a line in `.gitattributes` leaves out of every published
snapshot. A check scans the tree that would be published.

You can read both mechanisms in jichi's repository:

```sh
grep -n "export-ignore" .gitattributes
git archive HEAD | tar -t | grep -c "^docs/internal/"
```

```
19:docs/internal/ export-ignore
0
```

The second command builds the archive that an export would contain and counts the files of the
internal directory in it. It printed `0` on master `ad7a0d10f`.

**The honest limit of this pattern:** the internal directory is still in the repository and its
history. Everyone with access to the repository reads it. It separates *published* from *not
published*. It does not make anything secret, and jichi's rule for it says so: no secrets and
no bulk data in it.

## 7. At a university, or in research

This section is for the reader who works or studies at a university. It names the questions.
Your institution has the answers, and a self-employed reader finds what differs at the end.

**Who has a say.** At most European universities: the data protection officer; the computing
centre, which runs the network and often the model gateway; the ethics committee for studies
with people; the examination office for anything about exams; the staff council where
employees' data is processed. Ask before, not after. A short question by mail is normal and
welcome.

**The law, in one paragraph, for orientation only.** In the European Union the General Data
Protection Regulation applies to data about identifiable people. Its principles include: use
data only for the purpose it was collected for; use as little as the purpose needs; keep it no
longer than needed; protect it by suitable technical means. A company that processes such data
for the university needs a contract for exactly that. Sending such data to a model service is
processing. Whether a given service is covered by a contract is a fact you can ask for.

**What that means for an agent:**

- **Student data, exam data, staff data, study participants' data:** not in an agent's reach,
  unless the institution has approved that use and that model in writing. A local model on an
  approved machine (P2) is the form most likely to be approved, because nothing leaves.
- **The institution's gateway (P4):** ask the computing centre three things. Which models run on
  its own machines? What is logged, and for how long? Which use is the gateway approved for?
- **A key from the institution is the institution's money and name.** A shared key spends a
  shared budget. jichi's project record has two cases of a key reaching a priced model without
  anyone intending it ([`ANECDOTES.md`](ANECDOTES.md), numbers 63 and 68).
- **Research data** has its own plan in most funded projects (a data management plan). It says
  where the data may be. An agent's state directory (P8) is a place, and the plan was written
  before agents existed. Tell the person who keeps the plan.
- **Unpublished results, reviews you write for a journal, grant proposals you assess:** they
  are confidential by the rules of the journal or the funder. Several publishers and funders
  forbid giving them to any model service. Read the rule before the first paste.
- **Your own coursework** is yours. Whether you may use an agent for it is your course's rule,
  and a question of honesty before it is one of data.

**If you are self-employed or in a small company:** you are the data protection officer, the
computing centre and the examination office at once. The table in section 5 holds unchanged.
"Written yes" means your contract with the client. Where it says nothing about model services,
it has not allowed them: ask the client, and write the answer down.

## 8. The jichi perspective

jichi is built by one person and several agents, in the open, with its failures written down.
Four of its decisions are worth copying, and each was paid for.

- **The model you can run yourself comes first.** jichi's own rule is local models, or the
  institution's free ones, and a priced model only with the maintainer's consent for one named
  run. The reason given is money. The effect is also that most of its data never leaves.
- **Spending and sending are actions that need consent before, not a report after.** Both land
  on someone else and cannot be taken back.
- **Records are part of the product, and are kept out of reach of the work.** This page could
  be written from them.
- **A boundary is written down as a mechanism, not as a promise.** "We keep internal things
  internal" is a promise. A directory, an `export-ignore` line and a check that scans the
  published tree is a mechanism. When you set a rule for your own data, ask what would notice
  if it were broken.

## 9. What this page did not do

- **It is not legal advice**, and section 7 describes European universities in general terms.
  Your institution's rules are what count. I did not read any institution's rules for this
  page.
- **The table in section 5 is a judgement.** Its "yes" and "no" follow from who can read each
  place. A stricter table for your situation is easy to justify. A laxer one needs a reason
  you can write down.
- **Exercise 1 searched for two strings in three kinds of record**, after fifteen runs of one
  version. It did not examine the checkpoints, the index of a semantic search (which is built
  by sending code to an embeddings model) or the other subdirectories that
  [`STATE.md`](STATE.md) lists.
- **`jichi prune` and `chmod` on the home directory are named and were not run.**
- **Exercise 3 shows that the archive leaves the directory out.** It does not test the check
  that scans a snapshot before publication.
- **Nothing here covers deletion you can prove**, encryption of single files, or backups in
  detail. Each is a subject of its own.

## Read further

- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): what an agent can reach, and how to narrow it.
- [`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md): the machines, and what travels between them.
- [`STATE.md`](STATE.md): every place jichi stores something, and what each holds.
- [`TELEMETRY.md`](TELEMETRY.md): what the default record contains.
- [`LOCAL_MODELS.md`](LOCAL_MODELS.md): running the model yourself.
- [`../SECURITY.md`](../SECURITY.md): how jichi handles its own secrets.
- The text of the General Data Protection Regulation, articles 5, 28 and 32, and your
  institution's own pages on data protection and research data.
