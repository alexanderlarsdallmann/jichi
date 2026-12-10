# 2026-11-27: a detector for a registered secret in a request that leaves

Registered as def-427 in [`../DEFERRED.md`](../DEFERRED.md) at the operator's word (2026-11-27:
"As the other system recommended."). Design now; build after 0.15.1, and only after the
measurement of section 6 has been read. Written by the review of 2026-11-24, from its finding
F29 and from the recommendation of the drive's supervisor.

Each statement carries a mark: **[M]** measured, with where; **[V]** read in the code at master
`8592f9c0`; **[R]** from the project's record; **[P]** a proposal. Nothing marked [P] is built.

## 1. The gap

jichi knows some secrets by value: the key of each configured model, the search key, and what
a few other places register (`jc_redact_register`, six calls in `src/main.c` and one in
`src/command/jc_refs.c`) [V]. It scrubs them from everything it writes to disk, and from the
environment of every command it starts.

It does not look at what it **sends**.

- [M] After a model's shell command printed the key file, and after the file tool read a copy of
  it inside the workspace, the next request to the model server held the key in the tool
  message. The saved session held it starred. (A recording pass-through in front of a real
  model; the review's evidence, F29.)
- [M] With an `embed` model configured, `jichi index` sent a registered key that stood in an
  indexed file to the embeddings model, as it stood.
- [V] The history, tool messages included, is also sent to the fallback model when a request is
  re-routed (`src/chat/jc_agent.c`, the connect-fallback) and to the model of the `summarize`
  role at compaction (`src/chat/jc_compact.c`). Neither was run with a second server.
- [R] The design knew the first half. M802's record has the operator's decision of 2026-09-27
  to star the saved session "rather than keep the secret for replay -- the model has already
  seen the value". `SECURITY.md` said more than that until 0.15.1 corrected the sentence.

With one model server, a key that reaches it is that server's own key. The harm begins when a
key reaches a server it does not belong to.

## 2. What is decided, and what is not

**Decided** (the operator, 2026-11-27, on the supervisor's recommendation):

- a **detector**, not a scrub of tool results;
- at the point where a request leaves;
- for the key's **own** server: warn and record;
- for **any other** server: refuse or scrub, by a strictness setting;
- telemetry always, with a reader;
- not for 0.15.1.

**Decided the same day, on the five questions this page first put** (section 8 has each with
its reason):

- the default is `warn`, with a stated end;
- `warn` and `refuse` only. No `scrub` at first;
- a refused request ends the run only where nothing else is possible;
- a secret may have several own servers;
- the measurement is made twice: a count of what is on disk now, then the detector itself.

## 3. Why not scrub the tool result

It is the obvious fix, and it was this review's first proposal. Rejected, for two reasons.

1. **A model that sees stars writes stars.** A scrubbed tool result reads
   `JICHI_API_KEY=***`. A model asked to edit that file writes the stars back, and the user's
   key file is destroyed by a defence. [R] The same hazard already exists for a resumed session,
   which replays the starred text (the supervisor's reading of M802; not measured).
2. **The key's own server already has the key.** Scrubbing what goes to it protects nothing and
   pays the cost of point 1.

So the history stays as it is, and the look happens where the destination is known.

## 4. The design [P]

### 4.1 Where

`src/net/jc_http.c` has two ways out: `jc_http_perform` (called from 13 files) and
`jc_http_stream` (called from 2) [V]. Every request jichi itself sends passes one of them: the
chat loop, the model check, compaction, the one-shot helpers, embeddings, image and audio
generation, transcription, MCP over HTTP, `fetch_url`, web search, and reference fetching.

The detector stands at the top of both, before any byte is sent. *Rejected:* a check in each
caller. Thirteen callers is thirteen places to forget, and the next caller is not written yet.
*Implication:* `jc_http` learns about secrets, which it did not need to before. The look is one
function, `jc_secretwatch_check(request)`, in its own file, called from the two entry points.

### 4.2 What is looked at

- the request **body**, whole. `jc_http_stream` uploads the body from a buffer that exists
  before the upload starts [V: ARCHITECTURE's flow], so the whole body can be searched first;
- the **URL**, including the query string (a model can put a key into a URL it asks
  `fetch_url` to fetch);
- every **header**, except the one that carries this request's own credential.

Each registered secret is searched for in two spellings: as it is, and as JSON writes it (with
`"` and `\` escaped). *Honest limit:* a secret that was encoded (base64, URL encoding, split
over two fields, compressed) is not found. This is a detector for accidents and for the
straightforward leak. It is not a wall against a model that sets out to hide what it sends.

### 4.3 A secret's own server

Today a secret is registered as a bare value. The detector needs to know where each one
belongs, so registration gains an owner:

    int jc_redact_register_for(const char *secret, const char *owner_origin);

`owner_origin` is the scheme, host and port of the endpoint the secret is configured for: a
model's `apiBase`, the search endpoint, an MCP server's URL. A request whose destination has
the same origin is the secret's **own**. Every other destination is **other**.

**A secret may have several own servers** (decided). When two configured endpoints name the
same key, both are its own: the function is called once per endpoint, and the owners add up.
The user who gave two endpoints one key has decided that both may hold it, and each receives
it in every request's credential header anyway. Two endpoints with *different* keys stay
strangers to each other's key.

A secret registered without an owner (the generic registrations, such as a value named by a
reference) has no own server: every destination is "other" for it. `jc_redact_register` stays
and means exactly that, so no existing call changes meaning for the on-disk scrub.

**One origin, several receivers** (decided; the drive's supervisor's suggestion). A gateway on one
origin can serve an institution's own models and a vendor's side by side, and route by the
model's id. This project lives with exactly that, and its rule is the id's namespace: at one
gateway, an id with the institution's prefix stayed there, and the same id without the prefix
was routed to a vendor ([`../ANECDOTES.md`](../ANECDOTES.md), number 68; `CLAUDE.md`, "Models").
jichi cannot see the routing. The configuration can say it: an owner may carry an optional
model-id prefix, "this key's own server is this origin, for models whose id begins with this
prefix". A request to that origin for a model outside the prefix is then "other". Without a
prefix, one origin is one owner. The form of the configuration key is not designed here.

### 4.4 What happens

| Destination | The setting | What jichi does |
|---|---|---|
| the secret's own server | any but `off` | sends; one warning per run; a telemetry event |
| another server | `warn` | sends; a warning each time; a telemetry event |
| another server | `refuse` | does not send; the caller gets an error that says why; a telemetry event |
| any | `off` | nothing, as today |

The setting is one more dial of the existing `strictness` block:
`"strictness": { "secretInRequest": "warn" }`, with `"off"`, `"warn"` and `"refuse"`. The words
`on` and `off` are read as the tree's other dials read them.

**No `scrub` at first** (decided). A third behaviour, "send a copy with the secret starred",
was considered. For a fallback chat model it brings back the hazard of section 3: that model
sees stars and can write them into the file. If section 6's measurement shows that refusals of
compaction or of the index are common and costly, `scrub` is added then, and only for the
kinds of request whose receiver cannot write (`summarize`, `embed`), never for chat.

**The default is `warn`, PROVISIONAL, with a stated end** (decided). A `refuse` default that
fires on a false alarm stops a run that was doing nothing wrong, and how often an alarm is
false is not known. The end: after a named number of real runs with a registered key, the count
is read and the default is set; if it shows no false alarm, the default for another server
becomes `refuse`. The number and the date belong in the register row, so that "provisional"
cannot become permanent by being forgotten. Decided, with the drive's measured rhythm (about 8
lead runs a day, each of several hundred model requests): the count is read after one week,
and the default is decided at 200 runs or four weeks, whichever comes first. The detector counts
requests, so the count is stated in both units.

**A refused request is a value, not a crash** (decided, case by case):

| What was refused | What happens |
|---|---|
| the main chat request (the run's own model is the other server) | the run ends as a failed model call, stop reason `error`: every further request would carry the same history |
| a fallback | the re-route does not happen; the original failure stands, as without a fallback |
| compaction | no summary; the run goes on with its full history; one sentence in the run's final record, so that a later context overflow can be traced to it |
| the index, `fetch_url` | the tool call returns an error result that the model reads; the run goes on |

The message names the secret's label (never its value) and the destination's origin.

**A refused step is not tried again in the same run.** After a refused compaction the next
attempt would meet the same history and be refused again, and so on to the end of the run. The
first refusal of a kind is remembered: one warning, one event, and no further attempt of that
kind for that destination in this run.

**The warning must be useful to the person.** It names which configured secret (by its
configuration name: `the key of model "lab"`), the destination's origin, and the kind of request
(chat, summarize, embed, fetch). It does not say where in the history the secret came from: the
detector does not know. The journal's tool calls before the warning are where to look.

### 4.5 Telemetry, with its reader

Event `secret_in_request`, one per request in which a secret was found:

| Field | Value |
|---|---|
| `run` | the run's id |
| `secret` | the configuration label of the secret. Never the value, never its length |
| `dest` | `own` or `other` |
| `origin` | scheme, host and port of the destination |
| `kind` | `chat`, `fallback`, `summarize`, `embed`, `fetch`, `mcp`, `media`, `other` |
| `where` | `body`, `url` or `header` |
| `action` | `sent` or `refused` |

The reader, in the same patch: `jichi telemetry` gains one line, "secrets in requests: N to
their own server, M to another (K refused)", and `jichi doctor` names the setting and, when the
log has such events, their count. An event nobody reads is the gap this project has closed
several times already.

**A reader on the host, for unattended runs** (decided; the drive's supervisor's suggestion). The
strongest ground against a default of `warn` is that a warning in an unattended run is read
after the secret has gone. A drive's host already watches the telemetry log for model failures
and pages a person. The same watcher can page on a `secret_in_request` event, which makes
`warn` something a person acts on within one tick of the watcher, not after the run. That
reader is the host's, not jichi's.

## 5. How it would be tested [P]

Red first, each by effect, with the tree's own recorder (`tests/tools/mockmodel` keeps the
requests it received):

1. **The instrument.** A run in which a tool result holds the registered key: the mock's
   recorded request holds it (today's behaviour, the control), and with the detector at `warn`
   the event is in the telemetry log with `dest: own`.
2. **Another server.** Two mock servers, the second as the first's fallback, the first failing.
   At `refuse`: the second server's record holds **no** request, and the run's error names the
   secret's label. At `warn`: it holds one, and the event says `dest: other`.
3. **Compaction.** A `summarize` model on a second mock server and a history long enough to
   compact. At `refuse`: no request there.
4. **Embeddings.** `jichi index` over a workspace with the key in a file, the `embed` model on a
   second server. At `refuse`: no request there, and the index command says why.
5. **The URL.** `fetch_url` on an address whose query string holds the key. At `refuse`: no
   request.
6. **The escaped spelling.** A secret that contains a `"`: found in a JSON body.
7. **No value in any sink.** After all of the above: the key's value is in no telemetry file,
   no journal, no log line and no error message.
8. **`off` is today.** With the setting `off`, the recorded requests are byte-identical to
   those of a build without the detector.
9. **The own header is not an alarm.** An ordinary run with a key: zero events. The request's
   own `Authorization` header carries the key by design.

10. **Two owners.** One key configured for two endpoints: zero `other` events for either, and
    an `other` event for a third server.
11. **A refused compaction is refused once.** The run goes on, the final record names the
    refused summary, and the second server's record holds no request however long the run.

Check 9 is the one that decides whether the feature is bearable. If it fails, every run warns.

## 6. The measurement the decision waits for

**The question:** in ordinary work, how often is a registered secret in a request at all, and
how often would it go to another server?

**Measured once, on the drive's host, by the drive's supervisor, on 2026-11-27** [M; only
numbers left that host]:

| | |
|---|---|
| saved sessions of both drives on that host | 258 |
| tool messages in them | 29,985 |
| occurrences of the star marker in tool messages | 342 |
| of those, `make`'s own error marker | 188 |
| of those, text that looks like a redaction and is not | 15 |
| of those, ordinary text (test output, C's `char ***`, banners, the redactor's own code and tests) | 139 |
| **a registered secret, starred** | **0** |
| the actual values of 18 keys of that host, searched in both session directories | 0 found |

The second search was first shown to work: a planted value was found.

**What the zero means, and does not.** It is the behaviour of a drive, not of a user. Its lead
is told never to print a key, and its children's environment is scrubbed. Its two models share
one endpoint and one key, so nothing there could go to another server. And the raw count of the
marker would have been 342, not 0: without reading each hit, the count would have manufactured
a rate. The method of way 1 below works only with that reading.

This review's own three sessions with a starred key were made on purpose and say nothing about
ordinary work.

Two ways to get the number, cheapest first:

1. **From what is already on disk** [P]. The on-disk scrub stars every registered secret it
   meets. A count of saved sessions in which a *tool* message holds the star marker is a lower
   bound on "a registered secret was in the history". The marker is three stars, which also
   occur in ordinary text, so each hit must be looked at; on a corpus of a few hundred sessions
   that is an afternoon. The drive's hosts have such a corpus. This workstation does not.
2. **From the detector itself, set to `warn`** [P]. Built first with no `refuse`, it counts
   exactly the thing in question, on real runs, with the destination. The setting's default and
   the question of `scrub` are decided from that count after a stated number of runs.

The second is the supervisor's proposal, and the better one: it measures the real quantity and
not a marker. The first can be done this week and tells whether the second will find anything.

**Decided: both, in that order.** The first count is made on the drive's own host by the
drive's supervisor, and only numbers leave that machine. It is the table above. It decides
nothing by itself: a drive mostly uses one server, so a zero means "not seen in the drive's
sessions", not "does not happen", and it says almost nothing about a second server. Then the
detector at `warn` gathers the real figure. The default telemetry cannot serve: by design it
holds numbers and names and no content, so it does not say whether a secret was in a request.

## 7. What this does not cover

- **A secret jichi does not know.** Measured: another exported variable of the shell that
  started jichi was readable by the model's shell and was saved, unstarred, in a session. The
  detector looks for registered values only.
- **What a command sends by itself.** Measured: in `--auto` a model's shell command reached the
  network. A `curl` that a model writes does not pass `jc_http`. That is the job of a user of
  its own and a network rule for that user (`docs/AGENT_SECURITY.md`, sections 4 and 5).
- **An MCP server over stdio**, and any other child process: the same.
- **An encoded secret** (section 4.2).
- **One origin, several receivers** (section 4.3): a gateway that forwards to other providers.
- **The repo map**, which goes into the system prompt and walks the same files as the index:
  what it carries of a file's content was not measured.
- **The secret on its way in.** By the time the detector sees it, the secret is in the history
  and has been in every request to its own server. The detector bounds where it goes next.

## 8. The five questions, as the operator decided them on 2026-11-27

Each was put with the grounds for and against, and with a recommendation. The operator took
the recommendation each time; the words are the operator's.

1. **The default: `warn` until measured, or `refuse` from the first day?** "Go with your
   recommendation here." `warn`, with the stated end of section 4.4. The strongest ground
   against it stays on the page: a warning in an unattended run is read after the key has gone,
   and the people most exposed are the least likely to change a setting.
2. **Is `scrub` offered?** "Go with your recommendation. We must measure, first. Maybe, the
   other system has telemtetry that can be used. Or we must gather that data, later." Not at
   first; later, if measured to be needed, and only for receivers that cannot write.
3. **What does a refusal do to the run?** "Go with your recommendation, please." The table of
   section 4.4: the run ends only for the main chat request and for a fallback.
4. **One key for two endpoints?** "Go with your recommendation, please." Several owners
   (section 4.3).
5. **The measurement: who, from what, when?** "Go with your recommendation, please." Both
   ways of section 6, in order; the first on the drive's host, numbers only, if feasible.

**Answered since, by the drive's supervisor:** the first count was feasible and is in section
6. In that drive the `refuse` path does not arise: both of its models share one endpoint and
one key, so every request is "own". Decision 3 costs the drive no run.

**Three proposals of the drive's supervisor, accepted by the operator the same day** ("Let's
accept the other system's proposals."): the model-id prefix of an owner (section 4.3), the
host's reader (section 4.5), and the unit of the stated end (section 4.4).

## 9. Cost and order [P]

- One new file for the look and the event, a second registration function, two calls in
  `jc_http.c`, the registrations of model keys moved to the new function, one strictness dial,
  one line each in `jichi telemetry` and `jichi doctor`. Estimated at two to three days with its
  tests. An estimate: nothing is written.
- The search is one pass over the body per registered secret. Bodies reach megabytes and the
  secrets are few. Its time must be measured on a long session before a default is set.
- Order: the count on disk, if feasible; the detector with `warn` and `refuse`, its event and
  its reader, default `warn`; the stated number of runs; then the default is set, and `scrub`
  is taken up only if the count asks for it.

## 10. What was not done for this page

- No line of the design was written or run.
- The exits of section 4.1 were listed from a search for the two functions' callers. The
  callers were not read one by one, and a request built outside `jc_http` (none was found)
  would escape the design.
- The fallback and the summarize paths were read, not run with a second server.
- The time of the search was not measured.
- The row def-427 as registered was not read: it was not yet on a branch this review could
  fetch.
