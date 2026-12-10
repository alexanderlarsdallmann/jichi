# 2026-11-27: jichi without libcurl — local models over plain sockets, a helper, or a relay

A plan, asked for by the maintainer on 2026-11-27: "check the options of using jichi without
libcurl via addressing local models (llama), a relay, or similar options. Write a plan, and
honest documentation with design decisions, alternatives, and implications". Written by the
review of 2026-11-24. Nothing in it is built in jichi; section 3's experiment is a file outside
the tree.

Each statement carries a mark: **[M]** measured on 2026-11-27, with where; **[V]** read in the
code at master `8592f9c0`; **[R]** from the project's record; **[P]** a proposal.

**A word about "relay".** In jichi's documents a *relay* is a run handed from one model to the
next ([`../RELAY.md`](../RELAY.md)). On this page it means something else: a program that
stands between jichi and a model server and carries the request. Where the two could be
confused, this page says "network relay".

## 1. The short answer

- **A build without libcurl exists today, and it cannot call a model at all** [M].
- **A local model server speaks plain HTTP,** and a client for that needs sockets and nothing
  else. An experiment of 218 lines of C89 streamed answers from a real llama.cpp server, over a
  TCP port and over a UNIX socket [M].
- **What libcurl gives that 218 lines do not is TLS.** Every server that is not yours wants it.
  jichi should never implement TLS itself.
- **So the plan is:** a small built-in transport for plain HTTP to local servers; libcurl
  wherever TLS is needed; and, later, a helper program as a third transport for everything
  else. A network relay is a recipe, not a feature: it is already possible, and one form of it
  was measured.

## 2. Where jichi stands

- **One dependency** [R]. jichi links libcurl and nothing else, and vendors no third-party
  source.
- **The whole network sits behind two functions** [V]. `jc_http_perform` (13 calling files) and
  `jc_http_stream` (2) in `src/net/jc_http.c`, with one request structure: method, URL,
  headers, body, four timeouts, a progress callback. The providers build bytes and read
  events. They do not know what carries them.
- **Without libcurl those two functions are stubs** [V][M]. The build is supported
  (`make HAVE_CURL=`), `make ci` has two stages that use it, and the binary runs:

  | | With libcurl | Without |
  |---|---|---|
  | size of `jichi`, default build | 2,451,704 bytes | 2,422,192 bytes |
  | shared objects it loads | 34 | 4 |
  | of those, TLS, compression and authentication libraries | 15 | 0 |
  | a model call | works | "built without libcurl: networking unavailable" |

  The size of the binary hardly changes. What changes is what it drags in at start.
- **A finding on the way** [M]. `docs/DEPLOYMENT.md` says that without libcurl "model calls
  then fail fast". Measured: the call is retried four times as a "transient error", and the run
  gives up after 7.6 seconds. A build that has no network cannot succeed on a retry. The
  failure should not be classed as transient.
- **A minimal libcurl is already a documented path** [R]. `scripts/minimal-curl.sh` builds a
  small libcurl with one TLS backend for static linking, for the tier that
  [`../LOW_MEMORY.md`](../LOW_MEMORY.md) describes, and the smallest rig has a mode that
  carries a curl-enabled binary and recorded a verified model turn at 80 MB of memory
  ([`../DEFERRED.md`](../DEFERRED.md), the correction of M680).
- **Some rows have no sockets at all** [R]. The FreeDOS build compiles with a further switch
  that removes them. Nothing on this page helps there.
- **What already says "libcurl and nothing else"** [R], and would change its wording with O2:
  `CLAUDE.md` ("Dependencies: libcurl and nothing else"), `docs/BUILD.md` (its opening lines
  and the list of build knobs), the stub itself, and the curl-free stage of `make ci`. No
  earlier decision on a second transport was found, in `DECISIONS.md` or elsewhere; that is
  "not found" by two readers, not "never discussed".

## 3. What was measured for this plan

All on one workstation, with real model servers and no mock.

**A plain-socket client.** `plainhttp.c`, 218 lines of C89, compiled with jichi's own flags
(`-std=c89 -pedantic -Wall -Wextra`) and no warning, 17 kilobytes, no library but the C
library. It sends one streaming chat request, decodes the chunked transfer encoding, splits
the event stream into lines and prints the text.

| Server | How it was reached | Result |
|---|---|---|
| LM Studio, a 27B model | TCP, `127.0.0.1:1234` | status 200, 811 events, the answer printed |
| llama.cpp's `llama-server`, a small model on the CPU | TCP, `127.0.0.1:18080` | status 200, 284 events, the answer printed |
| the same `llama-server` | a UNIX socket | status 200, 230 events, the answer printed |
| the same, first try over the socket | a UNIX socket, with the socket's path as the `Host` header | **status 400** |

The last row is a mistake of mine, and worth keeping: a UNIX socket has no host name, and the
server still wants a valid `Host` header.

`llama-server` listens on a UNIX socket when its host option is a path that ends in `.sock`
(its own help text; the version LM Studio ships) [M].

**The control.** jichi itself, built with libcurl, against the same `llama-server` over TCP: a
text turn, exit 0, 13 seconds on the CPU [M]. So the server is a valid peer for jichi, and the
experiment reached the same endpoint without libcurl.

**A helper program as the transport.** The `curl` program, the request body on its standard
input, the response on its standard output:

| Case | Exit code | Standard error |
|---|---|---|
| a streaming request | 0 | empty; 4 events, the last `data: [DONE]` |
| a wrong path | 22 | "The requested URL returned error: 404" |
| nothing listening | 7 | "Failed to connect …" |

A helper's exit code and its last line of standard error are enough to tell these three apart.

**A network relay.** In the network tutorial's lab, jichi reached a model on another machine
through an SSH tunnel: jichi spoke plain HTTP to `127.0.0.1`, and SSH carried it encrypted
([`../PRIVATE_NETWORK_TUTORIAL.md`](../PRIVATE_NETWORK_TUTORIAL.md), section 6) [M]. That is a
network relay that adds encryption, and jichi needed no TLS for it.

**What the experiment does not do,** and a real transport must: timeouts, an interrupt in the
middle of a stream, a response that is not chunked, redirects, a proxy, connection reuse,
jichi's check of the address before it connects, and every failure path. 218 lines is the size
of the easy half.

## 4. What libcurl does for jichi

A replacement must do each of these, or say that it does not [V: the options `jc_http.c`
sets].

| libcurl gives | Needed for a local model? | In a small plain transport |
|---|---|---|
| TLS, certificates | no | **never**: refused with a message |
| HTTP/1.1, chunked bodies, streaming | yes | yes, about what the experiment has |
| connect, total, stall and dead-stream timeouts | yes | yes, with `select` or `poll`; the largest part of the work |
| an interrupt while a stream is open | yes | yes |
| the upload of a large body from a buffer that is freed when sent | yes | yes; simpler than with libcurl |
| a look at the address before connecting (the egress guard) | yes, it is a defence | yes; simpler, since the transport resolves the name itself |
| redirects | no (a model server does not redirect) | no: a redirect is an error |
| proxies | no | no: a proxy setting is an error, not ignored |
| connection reuse | no (a help, not a need) | no at first; measure the cost |
| HTTP/2, compression | no | no |
| diagnosis of a failed handshake | no | not applicable |

The row to read twice is the egress guard. jichi's defence against a model that asks for an
internal address works through hooks that libcurl calls at connect time
([`../HARDENING.md`](../HARDENING.md), section 3). A transport of jichi's own must make the
same check at the same moment, and must have a test that shows it red without the check.

## 5. The options

### O1. A minimal libcurl, linked statically (exists)

- **What:** `scripts/minimal-curl.sh`, then `make STATIC=1`.
- **For:** everything works, TLS included. Measured on the smallest rig [R].
- **Against:** it is still a dependency with a TLS library under it, to build for each target.
  A self-learner on a small board first has to cross-compile two libraries before jichi says a
  word.
- **Verdict:** stays the answer whenever the model server needs TLS.

### O2. A built-in transport for plain HTTP [P; recommended first]

- **What:** when jichi is built without libcurl, the two functions of section 2 are no longer
  stubs. They carry `http://` requests over POSIX sockets, to a TCP port or to a UNIX socket.
  An `https://` URL is refused with one sentence that names O1 and O4.
- **For:** a build with no dependency at all reaches llama.cpp, LM Studio, Ollama and every
  other local server. That is the case this request named. The rigs that today ship without
  libcurl could then be driven by a model. A static binary of about one megabyte could run on
  a board and call a model over a tunnel.
- **Against:** a second implementation of a network client, in a project that has one
  dependency precisely so that it need not write one. Every timeout and failure path of the
  first must be matched and tested in the second, for ever.
- **Verdict:** worth it, because it is small, the interface is two functions, and the test
  peer (the mock model server) already exists. Bounded by section 6.

### O3. A helper program as the transport [P; second]

- **What:** the configuration names a command. For each request jichi starts it, writes the
  body to its standard input, passes the URL and the headers, and reads the response from its
  standard output. The `curl` program is the obvious helper. `ssh host curl …` makes another
  machine do the network. A script can do anything.
- **For:** one mechanism reaches every case that O2 does not: TLS without linking it, a
  company proxy, a model that is not an HTTP server at all. No library.
- **Against:**
  - **A configuration that starts a program is a capability.** A project's own configuration
    must not be able to set it until the project is trusted, like every other key that starts
    a program ([`../../SECURITY.md`](../../SECURITY.md)).
  - **The key travels to the helper.** On a command line it is readable by other programs. It
    must go by a file descriptor or the environment of that one child, and the redaction of
    what the helper prints must hold.
  - **One process per request.** Measured for one small request: 313 ms in all. For a run of
    several hundred requests that is tolerable, and it should be measured on a slow board
    before it is promised.
  - **No sockets is still no helper** on the rows that cannot start a process either.
- **Verdict:** a real feature with a real design to do. After O2, and only with the trust rule.

### O4. A network relay that adds TLS and holds the key [recipe, not code]

- **What:** jichi speaks plain HTTP to a relay on the same machine or the same private network.
  The relay speaks TLS to the real server and adds the key.
- **Measured form:** an SSH tunnel to a machine that has the model ([M], the tutorial).
- **Other forms, not run here:** a TLS-terminating proxy (stunnel, socat, a small web server)
  in front of a gateway; a jichi with libcurl on a bigger machine acting as the relay for
  small ones.
- **For:** the key is no longer in jichi's process, nor in any file the agent's user can read.
  The relay can run as another user. That answers, for this path, the finding that a model's
  shell can read the key file ([`../SECRETS.md`](../SECRETS.md), section 4).
- **Against:** one more program to run, to keep alive and to secure. Whoever reaches the
  relay's port uses your key: its bind and its firewall rule are now what protects the key
  ([`../PRIVATE_NETWORK_TUTORIAL.md`](../PRIVATE_NETWORK_TUTORIAL.md), section 2).
- **Verdict:** document it as a recipe once O2 exists, since O2 is what makes a jichi without
  libcurl able to use it. A relay program of jichi's own is *rejected* for now: it would be the
  TLS dependency again, moved into a second binary.

### O5. The model inside the process

- **What:** link llama.cpp's library and call it directly. No server, no network.
- **Rejected.** It replaces one dependency by a far larger one, in C++, with a build per
  graphics card, and it puts the model's memory and its crashes into the agent's process. It
  also breaks the rule that the agent never branches on the provider.

### O6. Leave it as it is

- **What:** a build without libcurl stays offline-only.
- **For:** nothing to maintain.
- **Against:** the self-learner on a small or odd machine, who is this project's stated first
  reader, gets a binary that cannot do the one thing it is for.
- **Verdict:** rejected, but its one true point stands: do not start O2 without the tests of
  section 8.

## 6. Design decisions for O2, each with what was rejected

1. **Plain HTTP only. No TLS, ever, in jichi's own code.** *Rejected:* a small TLS
   implementation, or linking a TLS library directly. Cryptography that a project writes or
   wires by itself is where the worst faults are. *Implication:* a remote server needs O1 or
   O4, and the refusal must say so in one sentence.
2. **Chosen at build time, not at run time.** With libcurl present, libcurl carries
   everything, as today. Without it, the plain transport carries `http://`. *Rejected:* both
   in one binary with a switch. Two paths in one program is two sets of behaviour to compare
   on every bug report. *Implication:* the two builds must pass the same transport tests, and
   `make ci` already builds both.
3. **Loopback and UNIX sockets without a question. Any other address only when the
   configuration allows it by name.** Plain HTTP on a shared network is readable by whoever
   carries it: the tutorial measured a third machine reading a request off the wire. A private
   network is a fair place for it, and jichi cannot know that an address is one. *Rejected:*
   allowing every `http://` URL. (Whether the libcurl build refuses any `http://` address today
   was not measured for this page.)
   *Implication:* one configuration key, and a sentence in `jichi doctor`.
4. **A key is not sent over plain HTTP to a machine that is not this one,** unless the same
   key allows it. A key in a clear-text header on a network is a key given away.
5. **A UNIX socket is named by a key of its own, not by a URL.** [P] `"apiSocket":
   "/run/user/1000/llama.sock"` beside `apiBase`, which then gives only the path part.
   *Rejected:* a URL scheme of jichi's own for sockets. Several exist in other tools and none
   is standard. *Implication:* the `Host` header is `localhost` (section 3's fourth row).
6. **The egress guard is checked in the new transport, with its own red test.** Five things
   the transport must do, the first four from what the libcurl path learned
   (`src/net/jc_http.c` and the records it cites; the list is the drive's supervisor's, by
   reading, and none of it is tested for a transport that does not exist yet):
   1. check **every** address it tries, not the first: a name can resolve to several, and the
      second attempt is a connection too (M1124 met a dead IPv6 attempt before the one that
      answered);
   2. never reuse a connection for a guarded request (M1026: a pooled connection to the
      provider's own host and port skipped the check at connect time). Decision 8 below gives
      this for free at first;
   3. ignore a proxy from the environment (M1027: the guard judged the proxy's address).
      Decision 7 makes a proxy an error;
   4. if it ever follows a redirect: a fresh resolve and a fresh check for each hop (M1124's
      rule). Decision 7 follows none;
   5. resolve once, and connect to exactly the address that was checked, so that nothing can
      change between the check and the connect.

   **Which guarded paths remain in a build without libcurl.** The guard protects requests whose
   address a model chose: `fetch_url`, feeds, fetched documentation, the image reply. Almost
   all of those go to `https://` addresses, which this transport refuses. What remains is
   `fetch_url` and its relatives on an `http://` address, and those need the five points.
7. **No redirects, no proxy.** Each is an error with a message. *Rejected:* ignoring a proxy
   variable in the environment. A user who set one believes it is in use.
8. **No connection reuse at first.** Measure what a new connection per request costs on
   loopback before writing the code that avoids it.
9. **"No transport for this URL" is not a transient error.** The retry of section 2's finding
   goes, in both builds.

**Why a UNIX socket is more than a curiosity.** A TCP port on `127.0.0.1` is open to every user
of the machine. Measured in the security guide's lab: a second user, made to confine an agent,
used the model on the loopback port with no permission from anyone
([`../AGENT_SECURITY.md`](../AGENT_SECURITY.md), sections 4 and 5). There that was wanted. On a
machine with other users it is not. A socket is a file. Its mode says who may use it,
and no firewall is needed. For a model that is yours alone on a shared machine, the socket is
the better door. That it works with llama.cpp is measured here. Whether LM Studio or Ollama
offer one was not checked.

## 7. Implications

- **For the gate:** the mock model server becomes the peer of two transports. 354 of the 588
  smoke drivers name it (counted by the drive's supervisor at `49d845c6`). They could run in
  the build without libcurl, which today runs the unit suite only; `make ci` already has a
  curl-free stage where such a run belongs. How many of them would skip there today was not
  counted: that needs the run. This is also the strongest ground for decision 2: a second
  transport *inside* one binary would put two paths under each of those 354.
- **For platforms:** rows that ship without libcurl can be driven. "A row is not tested until
  a model has been driven on it" then applies to them, and some will fail.
- **For small machines:** a static build without libcurl loads 4 shared objects, not 34, or
  none when fully static. What that saves in memory at start was not measured here;
  `scripts/minimal-curl.sh` records 8.6 MB against 0.5 MB for the two ends [R].
- **For security:** less code from outside in the process is a gain. A second network client
  written here is a risk. The two do not cancel; the tests decide.
- **For the documents:** `INSTALL.md`, `DEPLOYMENT.md`, `BUILD.md` and `LOCAL_MODELS.md` each
  say "offline-only" somewhere. Each needs its sentence changed in the same patch as the code.
- **For a self-learner:** an HTTP client small enough to read in one sitting, beside the
  libcurl one, is teaching material this project does not yet have. The experiment could
  become a page of its own.

## 8. The plan, in phases, each with its check

Every phase goes through the drive's gate as patches, red first.

| Phase | What | The check that shows it |
|---|---|---|
| 0 | the retry of a build without a transport stops | a driver: such a model call ends at once, with one message and no retry line |
| 1 | the plain transport: `http://` to loopback, streaming, the four timeouts, an interrupt | the existing mock-model drivers, run in the build without libcurl; each timeout seen to fire |
| 2 | the egress guard in it | a name that resolves to a private address is refused; red without the check |
| 3 | UNIX sockets (`apiSocket`) | the mock model on a socket; a socket with mode 600 owned by another user is refused by the kernel, and jichi says so |
| 4 | other addresses by an allowing key; no key in clear text off this machine | two drivers, each red first |
| 5 | the documents, and a driven row: a board or a guest without libcurl, a real model, one text turn and one tool turn | the platform table's "Driven" column |
| 6 | O4 as a recipe page: an SSH tunnel (measured), a TLS-terminating proxy (to be run) | every command run as published |
| 7 | O3, the helper transport, after a design note of its own | the trust rule: red from an untrusted project |

Phases 0 to 2 are one batch. Phase 0 can go alone, now: it is a small fault with a clear fix.

**Estimates** [P]: phases 0 to 2 about a week with their tests; 3 and 4 two days each; 7 is a
design first. These are guesses. The 218 lines took an hour and do the easy half.

## 9. What was not done for this plan

- **Nothing was built in jichi.** The experiment is a separate file and has no timeout, no
  interrupt and no failure handling.
- **One workstation.** No board, no other operating system, no slow link.
- **A tool-calling turn was not run through the experiment,** only text. The request and the
  events are the same protocol, but it was not shown.
- **Ollama and LM Studio were not asked for a UNIX socket.** Only `llama-server` was.
- **A TLS-terminating relay was not run.** Only the SSH form.
- **The helper transport was run by hand,** as three `curl` commands, not from jichi.
- **Speed was not compared.** The experiment's runs and libcurl's produced answers of
  different length, so their times say nothing about the transports.
- **Memory at start, with and without libcurl, was not measured here.** The figures quoted are
  the project's own, from another build.
- **The 13 callers of `jc_http_perform` were not read one by one.** Some (image and audio
  generation, web search, fetching a URL) talk to servers that need TLS, and will simply be
  refused in a build without libcurl, as they are unavailable today.

## 10. Questions for the maintainer

1. **Is O2 wanted?** It is a second network client in a project that chose one dependency so as
   not to write one. The case for it is the self-learner's small machine and the rows that
   cannot be driven today.
2. **Loopback and sockets only by default** (decision 3), with other addresses behind a key?
   Or is a private network common enough in your use to allow `http://` to any private address
   without a key?
3. **Phase 0 now?** It needs no decision about the rest. (Done since, at the supervisor's word:
   it is a patch of its own in the same batch as this page.)
4. **O3, the helper:** a feature you want, or one more way to start a program from a
   configuration that is better left out?
5. **A board or a guest for phase 5:** which one should be the first row driven without
   libcurl?
