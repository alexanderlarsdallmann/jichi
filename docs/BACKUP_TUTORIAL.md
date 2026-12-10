# Tutorial: a backup you have restored

*An encrypted backup that another machine fetches, a key that can do one thing, and a restore
drill on a machine that has nothing. Every step was run on 2026-11-27, and the drill found three
faults in my own set-up.*

**Who this is for:** self-learners whose work lives on one machine, and who let an agent run
commands on it. If you administer backups for an organisation, use its system and its rules.
**What you can do after reading it:** say what a `git push` saves and what it does not; set up
a backup that the machine being backed up cannot delete or read back; and restore it on an
empty machine, with a check that proves the restore is complete. **What you need first:** a
shell, two machines that reach each other by SSH (the machine you work on and one that keeps
the backups), and a third place for one small file. The connections are those of
[`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md).

A backup that has never been restored is a claim. This page is built around the restore.

## 0. What was used

| Thing | Value |
|---|---|
| The machine with the work | `desk`, Debian 12, a user `you` |
| The machine that keeps backups | `lab`, with a user `vault` that does nothing else |
| The "new machine" of the drill | `hub`, which had never seen the work |
| Tools | `git` 2.39.5, GnuPG 2.2.40, `tar`, OpenSSH; all from Debian's packages |
| The work | a small git project, jichi's configuration and jichi's state directory |

The lab's user was called `learner`. This page writes `you`. The private network between the
machines is the one of the network tutorial: `desk` is `10.44.0.2` there.

## 1. Why, when an agent is at work

jichi's own project lost the data of two long runs in one night. A model's shell command
deleted them. The records lay where that shell could write
([`ANECDOTES.md`](ANECDOTES.md), number 108).

Three things follow, and they are the design of this page.

1. **The backup must be out of reach of the machine it protects.** If `desk` can delete the
   backup, a command on `desk` will, one day. So `desk` does not send the backup. `lab` fetches
   it.
2. **The fetching side gets a key that can do one thing.** `lab` must log in to `desk` to fetch.
   A key that can fetch a backup and nothing else gives `lab` no shell on `desk`.
3. **The backup is encrypted for a key that is on neither machine.** Then the keeper of the
   backups cannot read them, and the working machine cannot read old ones back.

## 2. What needs saving, and what `git push` saves

```sh
# on desk
cd ~/work && git status --short
```

```
?? draft.txt
```

One file is not committed. Make a complete copy of the repository in one file and restore it:

```sh
git bundle create ~/work.bundle --all
git bundle verify ~/work.bundle
git clone -q ~/work.bundle /tmp/r1 && ls -A /tmp/r1
```

```
.git notes plan.txt
```

`git bundle verify` said the bundle "is okay". The clone has both commits. It does not have
`draft.txt`. **git saves what was committed.** A push to a second place is a good backup of
exactly that, and of nothing else:

| Not saved by a push | Why it matters |
|---|---|
| files not yet committed, and files git ignores | today's work is usually there |
| `~/.jichi`, your configuration | small, and written by hand |
| `~/.jichi.d/sessions/`, the agent's conversations | what was asked and done, with the contents read |
| `~/.jichi.d/runs/`, the run journal | the record of unattended runs |

[`STATE.md`](STATE.md) lists everything under `~/.jichi.d/`, says what is lost if it is
deleted, and names a small irreplaceable set.

**What I leave out:** the file with your keys (`~/.jichi.env`). `STATE.md` counts it among the
irreplaceable. I leave it out because a key can be replaced at the service that issued it, and a
key in a backup is one more copy to protect for years. If a key of yours cannot be reissued,
add the file to the `tar` line.

## 3. A key pair for backups, and its private half leaves the machine

The backup will be encrypted with a public key. Only the matching private key opens it.

```sh
# on desk
gpg --quick-generate-key backup-of-desk default default never
```

GnuPG asks for a passphrase. Choose a long one, and write it on paper. (In the lab the passphrase
was given on the command line with `--batch --pinentry-mode loopback --passphrase …`, because
nobody sat at the keyboard. Do not do that: a passphrase on a command line is readable by every
program on the machine.)

```sh
gpg --list-keys backup-of-desk
```

```
pub   rsa3072 2026-11-27 [SC]
      912DBA6CA7DF87E7440E762F57AF5D0A4CE1E18E
uid           [ultimate] backup-of-desk
sub   rsa3072 2026-11-27 [E]
```

Now export the private half to a file, move that file to a place that is neither `desk` nor
`lab`, and delete it from `desk`:

```sh
( umask 077; gpg --export-secret-keys --armor backup-of-desk > ~/backup-key.asc )
```

Copy `backup-key.asc` to a memory stick, or print it. Then:

```sh
gpg --delete-secret-keys 912DBA6CA7DF87E7440E762F57AF5D0A4CE1E18E
rm ~/backup-key.asc
gpg --list-secret-keys | grep -c "^sec"
gpg --list-keys | grep -c "^pub"
```

```
0
1
```

No private key is left on `desk`, and one public key. `desk` can now make backups that it cannot
open. **The stick and the passphrase are the backup's whole security, and its whole
availability.** Lose either and every backup is noise. Keep the stick where a fire in the room
with `desk` does not reach it.

## 4. The command that makes one backup

The file `~/bin/backup-stream` on `desk`:

```bash
#!/bin/bash
# backup-stream: write one encrypted archive of this user's work to standard output.
set -euo pipefail
cd "$HOME"
tar -cz work .jichi .jichi.d | gpg --batch --trust-model always --encrypt --recipient backup-of-desk
```

```sh
chmod 700 ~/bin/backup-stream
~/bin/backup-stream | wc -c
```

```
33813
```

- It writes to standard output. It stores nothing on `desk`, so there is nothing on `desk` to
  delete.
- **`set -o pipefail` is the line that matters.** Without it, the script's exit code is `gpg`'s.
  If `tar` fails, `gpg` still encrypts the little it got and reports success. Section 7 shows
  the failure being caught. This is why the script names `bash`: a plain `sh` may not have the
  option.
- `--trust-model always` tells GnuPG to use the key without asking whether you trust it. You
  made it a minute ago.

## 5. The keeper fetches, with a key that can do one thing

**On `lab`, a user that does nothing else:**

```sh
# on lab
sudo useradd -m -s /bin/bash vault
sudo chmod 700 ~vault
```

As that user (`sudo -u vault -H bash`), a key pair without a passphrase, since a timer will use
it, and a name for `desk`:

```sh
mkdir -p ~/backups ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/backup_key
cat ~/.ssh/backup_key.pub
```

The file `~/.ssh/config` of `vault`:

```
Host desk-private
    HostName 10.44.0.2
    User you
    IdentityFile ~/.ssh/backup_key
    IdentitiesOnly yes
```

**On `desk`, one line** appended to `~/.ssh/authorized_keys`. It is the public key of `vault`
with two words in front:

```
command="/home/you/bin/backup-stream",restrict ssh-ed25519 AAAA… vault@lab
```

- `command="…"` means: whoever logs in with this key gets this command run, whatever they asked
  for.
- `restrict` switches off everything else SSH can do with a login: a terminal, forwarding of
  ports, forwarding of the agent.

**The fetching script,** `~/bin/pull-backup` of `vault`:

```sh
#!/bin/sh
# pull-backup: fetch one backup from desk. A failed pull leaves no file that looks like a backup.
f=$HOME/backups/desk-$(date +%Y%m%d-%H%M%S).tar.gz.gpg
if ssh desk-private > "$f.part"; then
    mv "$f.part" "$f" && echo "backup: $f ($(wc -c < "$f") bytes)"
else
    echo "backup FAILED: nothing kept" >&2; rm -f "$f.part"; exit 1
fi
```

```sh
~/bin/pull-backup
```

```
backup: <the home of vault>/backups/desk-20261127-085630.tar.gz.gpg (33813 bytes)
```

To run it every night, one line in `vault`'s timetable (`crontab -e`):
`15 3 * * * $HOME/bin/pull-backup`. (The timetable was not run in the lab. The script was, by
hand, twelve times; two of those were the failures of section 7.)

## 6. Check what each side can do to the other

A design is a claim until it has been tried. Four tries.

**The keeper asks `desk` for a shell command:**

```sh
# on lab, as vault
ssh desk-private cat /etc/hostname | head -c 2 | od -An -tx1
```

```
 85 01
```

Not the host name. `85 01` are the first two bytes of an encrypted GnuPG message: `desk` ran
`backup-stream` and ignored the request.

**The keeper asks for a forwarded port** (`ssh -N -L 9999:127.0.0.1:1234 desk-private`, then
`curl` on port 9999): `curl` ended with exit code 56. The connection was refused inside SSH.

**`desk` asks for the backups:**

```sh
# on desk
ssh lab-private "ls ~vault/backups"
ssh -o BatchMode=yes vault@198.51.100.3 true
```

```
ls: cannot access '<the home of vault>/backups': Permission denied
vault@198.51.100.3: Permission denied (publickey).
```

Your own login on `lab` cannot enter `vault`'s directory, and you have no login as `vault`.
(The lab ran the second command against `lab`'s address in the private network.)

So: a command on `desk`, yours or a model's, can neither read nor delete the backups. The
keeper can fetch an encrypted archive and do nothing else on `desk`. And neither of them can
open an archive.

**What remains:** the administrator of `lab` can delete the backups. That is why section 9 asks
for a second copy.

## 7. A backup that fails must say so

On `desk` the project directory was moved away, and the keeper fetched:

```
tar: work: Cannot stat: No such file or directory
tar: Exiting with failure status due to previous errors
backup FAILED: nothing kept
```

`pull-backup` ended with exit code 1 and left no file. The number of backups was unchanged, and
no `.part` file remained.

Try this yourself, once, on purpose. A backup script that has never been seen to fail has not
shown that it can.

## 8. The drill: restore on a machine that has nothing

`hub` had never seen the work. It received two things: the newest backup file, and the stick
with `backup-key.asc`.

```sh
# on the new machine
gpg --import ~/usb-backup-key.asc
mkdir -p ~/drill
gpg --output ~/drill/backup.tar.gz --decrypt ~/newest.tar.gz.gpg; echo "gpg exit $?"
tar -xzf ~/drill/backup.tar.gz -C ~/drill; echo "tar exit $?"
ls -A ~/drill
```

```
gpg exit 0
tar exit 0
.jichi .jichi.d backup.tar.gz work
```

Two commands and two exit codes, on purpose: decrypt into a file, then unpack the file. In a
pipe you would see only the second program's code.

**Now prove it is complete.** Not "it looks right": a check that could fail.

```sh
# on the new machine
cd ~/drill
git -C work fsck; echo "fsck exit $?"
git -C work log --oneline | wc -l
git -C work status --short
find work -type f ! -path "work/.git/*" | sort | xargs sha256sum | sha256sum | cut -c1-16
ls .jichi.d/sessions | wc -l
```

```
fsck exit 0
2
?? draft.txt
4f8f1de0b1e3562e
15
```

The same `find … | sha256sum` line on `desk`, run when the backup was made, printed
`4f8f1de0b1e3562e`. It is one number for the content of every file of the project outside
`.git`. Both commits are there, the uncommitted `draft.txt` is there, and so are the fifteen
session files. With jichi installed on the new machine, `jichi ls` in the restored project
listed the old conversations.

**A damaged backup.** One byte of a copy of the backup was changed:

```
gpg: Fatal: zlib inflate problem: incorrect data check
gpg exit 2
```

GnuPG noticed. This is the other half of "prove the check can fail".

**The time.** Decrypting and unpacking took one second, for 34 kilobytes. That figure says
nothing about your data. Measure yours: the drill is also how you learn how long you would be
without your work.

## 9. Keeping old backups, and a second copy

Keep the newest seven and delete the rest:

```sh
# on lab, as vault
ls -1t ~/backups/*.gpg | tail -n +8 | xargs -r rm --
```

With ten backups present, seven remained, and the newest was among them.

Seven nightly backups protect you for a week. A file you damaged eight days ago is gone. Decide
how far back you must be able to go, and keep some older ones too: one a week, one a month.
(That longer scheme was not built here.)

**One keeper is one place.** The usual rule asks for three copies, on two kinds of medium, one
of them elsewhere. A second keeper on another machine, set up exactly as section 5, costs one
more line in `authorized_keys`. Because the archives are encrypted for a key on neither
machine, the second keeper may be a machine you trust less. (A second keeper was not set up
here.)

## 10. Three faults the drill found in my set-up

The drill was meant to prove the backup. It found things that had nothing to do with the
backup, which is what drills are for.

1. **The keeper could not reach `desk`.** The first fetch failed with "No route to host". In the
   private network of the network tutorial, `lab` knew `desk` as a peer without an address: it
   learned the address only when `desk` spoke first. After a restart of `lab`'s tunnel the
   address was gone (`wg show wg0 endpoints` printed `(none)`), and in one run it took 70
   seconds until `desk` spoke again. A backup that works only if the other side happened to
   speak is not one. *The fix:* both sides name each other's address (`ListenPort` on `desk`,
   `Endpoint` on `lab`). After that, a fetch right after a restart worked.
2. **The new machine had no `git`.** `git fsck` failed with "command not found". The data was
   restored and I could not check it. *What stops it:* the restore needs a short list of
   programs, and the list belongs with the stick: `gpg`, `tar`, `git`, and jichi if you want
   the conversations.
3. **Twice I read the exit code of the wrong program.** I wrote
   `pull-backup | grep -v … ; echo $?` and recorded "exit 0" for the failed fetch of section 7.
   It was `grep`'s. And my first restore was one pipe, `gpg --decrypt | tar -x`, whose "exit 0"
   was `tar`'s. Both are repeated above in a form where each program's own code is read.

## 11. What this page did not do

- **Small data, one morning.** 34 kilobytes. Nothing here says how the method behaves with
  hundreds of gigabytes. For that, a tool made for backups (`restic`, `borg`) stores only what
  changed. Neither was tried here. The design of section 1 applies to them unchanged.
- **Each backup is a full copy.** That is simple, and wasteful for large data.
- **The nightly timer was not run**, only the script by hand.
- **No second keeper, and no weekly or monthly backups**, were set up.
- **A backup taken while files change may hold a file half written.** A git repository is safe
  to copy while nothing is being committed. A database is not. Nothing here tested that.
- **The passphrase was given on a command line in the lab.** The interactive form shown in
  section 3 was not run.
- **The restore was proved for the project's files and counted for the sessions.** The other
  parts of jichi's state directory were restored and not compared.
- **Losing the stick was not rehearsed.** It cannot be: then there is no restore.

## 12. Terms

The words jichi's own documents lean on are defined in one place,
[`VOCABULARY.md`](VOCABULARY.md). The words of this page:

- **Bundle:** a whole git repository in one file.
- **Drill:** doing the restore when nothing is wrong, to find out whether it works.
- **Forced command:** a command tied to an SSH key, run in place of whatever the key's holder
  asks for.
- **Keeper:** here, the machine and user that store the backups.
- **Pull:** the keeper fetches the backup. The opposite, push, is the working machine sending
  it.
- **Retention:** how long backups are kept before they are deleted.

## Read further

- [`STATE.md`](STATE.md): every place jichi stores something, and what is lost with it.
- [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md): which data may be in which place, backups among
  them.
- [`AGENT_SECURITY.md`](AGENT_SECURITY.md): what an agent's shell can reach.
- [`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md): the connections this page uses.
- [`SNAPSHOTS.md`](SNAPSHOTS.md): jichi's own snapshots and undo. They protect against the last
  run, on the same disk. They are not a backup.
- The manual pages `sshd(8)` (the section on `authorized_keys`), `gpg(1)`, `git-bundle(1)`.
