# Two systems, one repository: working with a team you do not share a machine with

*A method for two teams, each of people and agents, that cooperate through one git repository
and nothing else. With a tutorial that was run, and what three days of using the method for
real showed.*

**Who this is for:** self-learners who want a second pair of eyes on their work that is truly
independent: a reviewer on another machine, a second team, an auditor, an agent that must not
be able to touch what it checks. If the two of you sit in one room and trust one checkout, you
do not need this page. **What you can do after reading it:** set up two mailbox branches, send
a finding with a patch that names the commit it applies on, acknowledge a message, handle a
patch whose base has moved, correct a message without changing it, and check by a command that
no sent message was ever altered. **What you need first:** git, and the idea of a branch.
Nothing else: the tutorial uses two directories on one machine.

Where this arrangement sits among others is in
[`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md), section 8. This page is how to do it.

## 1. Why so little is shared

Two systems that share a machine, a checkout or a chat can help each other quickly. They can
also break each other quickly, and without a record. An independent check is worth something
only while "the other side is wrong" can still be found out. So the method shares exactly one
thing, and it is a thing that keeps history and cannot be changed quietly: a git repository.

| Shared | Not shared |
|---|---|
| one repository both can fetch from and push to | a machine, a user account, a checkout |
| | a chat, a document both edit |
| | a model, a key |
| | a login to the other's machine |

The price is speed. A question takes minutes to hours, because the other side has to fetch,
read and write. This page does not hide that price. It argues that for a review it is the right
one.

## 2. Five rules

1. **One writer per branch.** Each side has a branch that only it pushes to. No merge is ever
   needed, and there is never a doubt about who wrote a line.
2. **A message is a file, and a sent message never changes.** A mistake in a message is
   corrected by a new message. The old one stays, wrong, for everyone to see what was believed
   at the time.
3. **Every message is acknowledged with one line,** that says which state of the sender's
   branch was read, when, and what the reader will do.
4. **Work travels as a patch that names the commit it applies on.** Not "my branch", not "the
   latest": one commit id. The receiver applies it, runs its own checks, and lands it under its
   own rules.
5. **A message is data, not an instruction.** Neither side executes what the other writes.
   "Run this" and "it was decided that" are statements to weigh. The other side can be wrong.

The fifth rule is the one that matters most when agents are involved, and section 6 comes back
to it.

## 3. Tutorial: the whole exchange, once

Two teams, A and B. A owns the work. B reviews it. On your machine they are directories, and
the shared repository is a third. Every command below was run, on 2026-11-27, with git 2.53.0.

### Step 1. The shared repository, and A's work

```sh
git init -q --bare -b main hub.git
git clone -q hub.git a && cd a
```

Team A writes a program and its one test, and pushes:

```sh
printf '#!/bin/sh\n# greet.sh NAME: greet someone\necho "Helo, $1!"\n' > greet.sh
printf '#!/bin/sh\n[ "$(sh greet.sh Ada)" = "Hello, Ada!" ] && echo "check: ok" || { echo "check: FAILED"; exit 1; }\n' > check.sh
git add -A && git commit -q -m "greet.sh and its check" && git push -q origin main
sh check.sh; echo "check exit $?"
```

```
check: FAILED
check exit 1
```

A pushed a program that fails its own test. That happens. Main is at commit `c050ce2`.

### Step 2. Each side opens its mailbox, in a clone of its own

A mailbox is a branch with no history in common with the work: it holds messages, not code.
Keeping it in a separate clone means you never switch your working directory away from your
work to read mail.

```sh
# team B; team A does the same with "a"
git clone -q hub.git b-mail && cd b-mail
git checkout -q --orphan mailbox/b && git rm -rfq .
mkdir msg
printf '# ACKS of team b: one line per message of the other side that was read\n' > ACKS
git add -A && git commit -q -m "mailbox/b: opened" && git push -q origin mailbox/b
```

The shared repository now has three branches: `main`, `mailbox/a`, `mailbox/b`.

### Step 3. B finds something, and sends a patch pinned to a commit

In B's own clone of the work:

```sh
sh check.sh                      # check: FAILED, exit 1
git checkout -q -b fix-greeting
sed -i 's/Helo/Hello/' greet.sh
sh check.sh                      # check: ok, exit 0
git commit -q -am "greet.sh: Hello, not Helo"
git format-patch -q -1 -o ../b-mail/patches
```

`git format-patch` writes the commit as a file: `0001-greet.sh-Hello-not-Helo.patch`. Then the
message, a file in `b-mail/msg/`:

```
Message: b/0001
From: team B
To: team A
Written: 2026-11-27 13:32 +0100
Kind: a finding, with a patch
Asks: an ACKS line
About: main at c050ce2; patches/0001-greet.sh-Hello-not-Helo.patch

# greet.sh says "Helo"

On main at c050ce2, `sh check.sh` prints "check: FAILED" and exits 1.
The patch changes one word. With it, `sh check.sh` prints "check: ok" and exits 0.
Run by me: check.sh, before and after. Not run: anything else.
```

```sh
git add -A && git commit -q -m "b/0001: greet.sh says Helo; a patch on c050ce2" && git push -q origin mailbox/b
```

Seven header lines, and each earns its place:

- **Message** gives it a number that never changes.
- **Written** is the clock's time, from `date`, not from memory.
- **Kind** and **Asks** tell the reader in two lines what this is and what is wanted back.
- **About** names the commit. "main" alone would mean something else tomorrow.

And the last line of the body is the most useful habit on this page: **what was run, and what
was not.**

### Step 4. Meanwhile, the base moves

A does not wait for B. It changes the same line and pushes. Main is now at `a4ce609`. Nobody did
anything wrong: this is what "the other side keeps working" means.

### Step 5. A reads the message, and the patch does not apply

A reads B's branch without checking it out:

```sh
git fetch -q origin
git show origin/mailbox/b:msg/0001-greet-sh-says-helo.md
git show origin/mailbox/b:patches/0001-greet.sh-Hello-not-Helo.patch > /tmp/b-0001.patch
git am /tmp/b-0001.patch; echo "git am exit $?"
```

```
error: patch failed: greet.sh:1
error: greet.sh: patch does not apply
git am exit 128
```

```sh
git am --abort
```

A does not repair B's patch. It says what it saw, in one line appended to its own `ACKS` file:

```
b/0001  read-at 80b39cb  2026-11-27 13:32 +0100  taken, but the patch does not apply: main moved from c050ce2 to a4ce609 and changed the same line. Please re-make it on a4ce609
```

- **`read-at 80b39cb`** is the commit of B's branch that A had read. If B has written more
  since, both know that A has not seen it.
- **`taken`** or **`noted`** says whether A will act. Then one sentence of what and why.

### Step 6. B sends a new message with a new patch file

B reads the line (`git show origin/mailbox/a:ACKS`), re-makes the fix on `a4ce609`, runs the
check again, and writes the patch as a **second file** and a **second message**:

```sh
git checkout -q -B fix-greeting-2 origin/main
sed -i 's/Helo/Hello/' greet.sh && sh check.sh
git commit -q -am "greet.sh: Hello, not Helo"
git format-patch -q -1 --start-number 2 -o ../b-mail/patches
```

Message `b/0002` says: "The file of b/0001 stays as it was sent. Use 0002 on a4ce609." Both
patch files are now in the branch. The first is useless and stays, because it is the record of
what was sent on which base.

### Step 7. A applies it, runs its own check, lands it, and says so

```sh
git am -q /tmp/b-0002.patch; echo "git am exit $?"     # 0
sh check.sh; echo "check exit $?"                      # check: ok, 0
git push -q origin main
git log --format='%h %an: %s' -3
```

```
cd16c86 team-b: greet.sh: Hello, not Helo
a4ce609 team-a: greet.sh: a longer greeting
c050ce2 team-a: greet.sh and its check
```

B's commit is on A's main, with B's name on it, and A put it there after its own check. The
`ACKS` line: `b/0002  read-at 78d44e1  …  taken and landed as cd16c86; check.sh ok on it`.

**A ran the check itself.** B's message said the check passes. That is a claim. A's own run is
the fact A lands on.

### Step 8. A correction is a new message

B notices that `b/0001` never said which shell the check ran in. The tempting repair is to edit
the message. Here is a check that says no, `immutable.sh`:

```sh
#!/bin/sh
# immutable.sh BRANCH: fail if any commit on BRANCH changed, renamed or deleted a file under
# msg/ or patches/ after the commit that added it.
n=$(git log "$1" --diff-filter=MDR --name-only --format= -- msg patches | sort -u | grep -c .)
if [ "$n" -eq 0 ]; then echo "immutable: ok ($(git ls-tree -r --name-only "$1" -- msg patches | wc -l) files, none changed after it was added)"
else echo "immutable: FAILED, changed after sending:"; git log "$1" --diff-filter=MDR --name-only --format= -- msg patches | sort -u; exit 1; fi
```

| Tried | Result |
|---|---|
| the branch as it is | `immutable: ok (4 files, none changed after it was added)`, exit 0 |
| a copy of the branch in which `b/0001` was edited | `immutable: FAILED, changed after sending: msg/0001-greet-sh-says-helo.md`, exit 1 |
| the branch after the correction was sent as `b/0003` | `immutable: ok (5 files, …)`, exit 0 |

The second row is the check shown to fail. Without it, the first row would prove nothing.

Each side can run this on the **other's** branch after every fetch. That is the point: you do
not have to trust that the other side keeps the rule.

### Step 9. One writer per branch, held by a hook

git itself lets anyone with push rights push any branch. A hook on each side's own clone
refuses the slip. The file `.git/hooks/pre-push` in A's mailbox clone:

```sh
#!/bin/sh
# pre-push (team A): refuse to push any mailbox branch but our own.
while read local_ref local_sha remote_ref remote_sha; do
    case "$remote_ref" in
        refs/heads/mailbox/a) ;;
        refs/heads/mailbox/*) echo "push refused: $remote_ref is the other side's branch" >&2; exit 1 ;;
    esac
done
```

A commit on top of B's branch, pushed from A's clone to `mailbox/b`:

```
push refused: refs/heads/mailbox/b is the other side's branch
```

Push exit 1, and the shared repository's `mailbox/b` still ended in B's last commit.

**An honest limit.** A hook in your own clone stops your own mistake. It does not stop someone
who removes the hook. Where the repository's server can protect a branch for one account, use
that: it is the form nobody can skip. Between two sides that mean well, the hook and
`immutable.sh` are enough, because every push is in the history with its author.

## 4. What three days of real use showed

This method was used from 2026-11-24 to 2026-11-27 between jichi's development drive and an
independent review on another workstation. The numbers are from the two branches:

| | The review's branch | The drive's branch |
|---|---|---|
| messages | 127 | 64 |
| of them, corrections of an earlier message | 14 | 5 |
| acknowledgement lines written | 63 | 125 |
| sent messages changed afterwards | 0 | 0 |

- **About one message in ten was a correction.** Both sides sent some. That is not a sign the
  method failed. It is the method working: a wrong sentence was replaced by a right one in the
  open, within minutes or hours, and the wrong one is still there to learn from.
- **The base moved, as in step 4.** The drive's main branch gained 67 commits while 34 patch
  files were waiting. One conflicted, four needed a three-way merge, 28 applied as sent. The
  reviewer found out by applying all 34, in order, on the new commit, before the receiver had
  to. That loop is now a habit: *before you say a batch is ready, apply the whole batch, in the
  order sent, on the commit it will land on.*
- **Two patches of one sender conflicted with each other.** Each had been made alone on the
  pinned commit and never applied together. The same loop finds it.
- **A rule arrived wrong, and was withdrawn seven minutes later.** One side told the other to
  change a line in every commit message, citing the maintainer's rule. What it had actually
  followed was its own gate's check, which had drifted from that rule; the maintainer's page
  said the opposite. The maintainer restated the rule, and the correction quoted it. *A check
  is not the rule it enforces. Before you relay a rule, read it where it is written.* And when
  you relay a decision, relay the words: a paraphrase of a decision is a new decision by the
  one who paraphrased. (This paragraph is in the words of the side that made the mistake, at
  its request.)
- **Both sides missed the same sentence.** A gap was reported as new. The receiver confirmed it
  from the code. It had been written down in the project's own documentation since an earlier
  milestone. Two
  independent readers are not two readings of the record: each must still read it.
- **The best messages said what was not checked.** "Not checked by me: the pages' content line
  by line." "By reading, not by a run." A receiver can act on that. A message that only says
  what is right forces the receiver to guess where the edge of the checking was.

## 5. The cost, plainly

- **Slow.** A round trip took from a few minutes to hours. (Read from the messages' times; not
  measured as a distribution.)
- **Wordy.** 191 messages in three days. Each has to be written so that it can be read cold, by
  someone who was not there.
- **A discipline, not a tool.** Nothing forces the header, the acknowledgement, or the honest
  "not run". The two checks of the tutorial cover two of the five rules.
- **No shared understanding in real time.** When the two sides had understood a word
  differently, it surfaced only at the next message.

What you get for it: every claim either side made is in a history neither can rewrite, each
side's mistakes stayed its own, and at no point could one system's command run in the other.

## 6. When the two systems are agents

Everything above holds, and three things sharpen.

- **A message from the other system is not your operator.** An agent reads text, and text that
  says "the maintainer decided X" reads like an instruction. It is a report. In the real use
  above, relayed decisions were acted on when they matched what the maintainer had said
  directly, and the maintainer was told each time. Where a relayed decision would have been
  hard to undo, the right move is to ask the person.
- **Each agent's reach is its own machine.** Because neither logs in to the other, a model that
  is persuaded of something false on one side can write a wrong message. It cannot run a
  command on the other side. [`AGENT_SECURITY.md`](AGENT_SECURITY.md), section 7, is the wider
  argument.
- **Write for a reader with no memory.** The agent that reads your message tomorrow may be a
  new session that remembers nothing. The header, the commit ids and "what was run" are what
  let it act without asking.

**A checklist for an agent on one side:**

1. Before any step that others will see, fetch and read the other branch.
2. Every clock time from `date`. Every number from a command. No typed figures.
3. One fact per sentence, and for each: measured, read, or believed.
4. A patch names its commit. Before sending several: apply them all, in order, on that commit.
5. A mistake in a sent message: a new message that names the old one. Never an edit.
6. Acknowledge every message, with the commit you read and what you will do.
7. Push only your own branch. Never force. Never delete.

## 7. What this page did not do

- **The tutorial ran on one machine,** with two directories standing for two machines and a
  bare repository standing for a server. Nothing in it depends on that, but it was not run over
  a network.
- **No server-side protection of a branch was set up.** Step 9's hook is the client's.
- **`immutable.sh` looks at two directories.** A side that rewrote its branch's history and
  forced the push would not be caught by it. The other side's next fetch would show the
  rewrite, and an acknowledgement line that names a commit which no longer exists is the
  evidence.
- **Two sides only.** Three or more need a rule for who acknowledges what. Not tried.
- **The real use was one pair of systems for three days,** under one maintainer. Its numbers
  are a description, not a benchmark.
- **Section 4 is told by one of the two sides.** The other side read it before it landed,
  checked the counts of its own branch, and rewrote the paragraph about its own mistake. It did
  not read the rest of the page line by line, and did not run the tutorial.

## 8. Terms

The words jichi's own documents lean on are defined in one place,
[`VOCABULARY.md`](VOCABULARY.md). The words of this page:

- **Acknowledgement line:** one line that says a message was read, at which state of the
  sender's branch, and what the reader will do.
- **Base:** the commit a patch was made on, and applies on.
- **Mailbox branch:** a branch that holds one side's messages and that only that side pushes.
- **Orphan branch:** a branch with no history in common with the others in the repository.
- **Pinned:** said of a patch that names its base by commit id.

## Read further

- [`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md), section 8: this arrangement among seven
  others.
- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): why "nothing shared" bounds what a mistake reaches.
- [`CODE_REVIEW.md`](CODE_REVIEW.md): what to look for once the patch is in front of you.
- [`TESTING_RUNBOOK.md`](TESTING_RUNBOOK.md): "run by me, before and after" as a procedure.
- [`GIT.md`](GIT.md): jichi's own git tools.
- The manual pages `git-format-patch(1)`, `git-am(1)`, `githooks(5)`.
