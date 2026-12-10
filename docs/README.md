# The documentation map

**180** pages sit beside this one at the top level, and **823** once the
whole tree is counted (including the translated pages and the working
directories). They are not all for the same reader. This is the routing table:
**[Start here](#start-here)** if you have just arrived, the
group that matches your question otherwise.

**The project record ships in full, on purpose.** [`analysis/`](analysis/),
[`plans/`](plans/), [`proposals/`](proposals/), [`dialogues/`](dialogues/),
[`DECISIONS.md`](DECISIONS.md), [`DEFERRED.md`](DEFERRED.md) and
[`ANECDOTES.md`](ANECDOTES.md) contain every recorded failure, mis-diagnosis,
retraction and dead end. That is a feature and not residue: a project that
publishes only its successes teaches nothing about how software is actually
built, and the honest half is the part you cannot get anywhere else. If a page
tells you something went wrong, it is there because it did.

Two conventions worth knowing before you read any of it. **Numbers are measured
or they say they are not** — "not measured" appears in these pages more often
than an estimate does. And **`M###` is a milestone**, with its reasoning in
[`ROADMAP.md`](ROADMAP.md) and its user-visible effect in
[`../CHANGELOG.md`](../CHANGELOG.md).

**And a provenance note, which belongs at the front rather than in a footnote.**
These pages — over a million words of them — were written by a language model,
and **no native English speaker has reviewed them**. That caveat was for a long
time attached only to the Japanese and German translations, which was exactly
backwards: the languages nobody here can audit got flagged, and the one the
author writes in did not. What checks the English today is seven smoke lints that
verify *mechanical* claims — that a command-line option exists, that an advertised number
equals a counted one, that a source anchor still resolves — plus one non-native
reader. **No lint can check whether a sentence describing a design decision is
true**, and this repository's own record contains a run of seven fluent, confident
and false statements caught by measurement, by a lint, or by a user, but never by
re-reading. See
[`analysis/2026-08-24-trusting-generated-documentation.md`](analysis/2026-08-24-trusting-generated-documentation.md)
and [`ANECDOTES.md`](ANECDOTES.md) #73. Read accordingly: the prose that sounds
most settled is the prose most worth checking against the code.


## Start here

The shortest path from an empty terminal to a working session. **Follow it in
order** — each step names what you should see before you move to the next.

1. [`PLAIN_LANGUAGE.md`](PLAIN_LANGUAGE.md) — **New, or unsure? Start here.** What jichi is, and a whole first session, in plain words.
2. [`INSTALL.md`](INSTALL.md) — What you need first: system requirements and prerequisites — with [`install/`](install/README.md), a step-by-step walkthrough per platform (the Linux families, the BSDs, illumos, Guix, GNU/Hurd, Windows/WSL2, macOS).
3. [`PREPARE_AND_BUILD.md`](PREPARE_AND_BUILD.md) — The complete build walkthrough, from a bare machine to a built binary. (Already at home with a compiler? [`BUILD.md`](BUILD.md) is the terser build reference.)
4. [`FIRST_SETUP.md`](FIRST_SETUP.md) — Your first setup on one screen: a local server, one command, one check, one answer. Then [`SETUP_WIZARD.md`](SETUP_WIZARD.md) — `jichi setup` in full: create your config and store your key.
5. [`DOCTOR.md`](DOCTOR.md) — `jichi doctor`: confirm every check passes before you start.
6. [`TUTORIAL_BEGINNER.md`](TUTORIAL_BEGINNER.md) — Your first real jichi project, step by step.
7. [`CONFIG_STEP_BY_STEP.md`](CONFIG_STEP_BY_STEP.md) — The global file and the project file, in nine steps you run yourself. Then [`CONFIG_TUTORIAL.md`](CONFIG_TUTORIAL.md) — once it works, tune the model and agent options.

**Keep these open alongside** — they are references, not steps:
[`VOCABULARY.md`](VOCABULARY.md) (the words this project uses, defined before use),
[`WORKFLOWS.md`](WORKFLOWS.md) (pick the journey that matches why you are here), and
[`STATE.md`](STATE.md) (where your config, secrets and caches live). **Note:
`make install` installs the binary, not this documentation — so keep your source
checkout** for the docs, the curriculum and the examples.

Two signposts before you begin. The three build pages answer **different**
questions: [`INSTALL.md`](INSTALL.md) the requirements and prerequisites,
[`PREPARE_AND_BUILD.md`](PREPARE_AND_BUILD.md) the guided walkthrough, and
[`BUILD.md`](BUILD.md) the build-system reference. And if you are still **deciding
whether jichi fits at all**, [`COMPARED.md`](COMPARED.md) sets it beside Continue,
opencode and Claude Code.


## Using jichi day to day

Modes, the things you can teach it, and what the terminal does.

- [`ACCESSIBILITY.md`](ACCESSIBILITY.md) — Accessibility
- [`AGENTS_GUIDE.md`](AGENTS_GUIDE.md) — Writing AGENTS.md — teaching jichi your project
- [`AGENT_MODES.md`](AGENT_MODES.md) — Agent Modes & Bounded Autonomy
- [`ASK.md`](ASK.md) — Asking the user (`ask_user`)
- [`BOARD.md`](BOARD.md) — Kanban phase board (`board`)
- [`COMMANDS.md`](COMMANDS.md) — Custom slash commands
- [`CONSTRAINTS.md`](CONSTRAINTS.md) — Constraints — captured and enforced (M110)
- [`DESIGN_INPUT.md`](DESIGN_INPUT.md) — Design input (`--design` / `--spec`)
- [`CJK.md`](CJK.md) — jichi in Japanese, Chinese and Korean
- [`ENCODING.md`](ENCODING.md) — Text encoding & internationalization
- [`GLOSSARY.md`](GLOSSARY.md) — Glossary
- [`LANGUAGE.md`](LANGUAGE.md) — Natural language (answers + UI)
- [`MEMORY.md`](MEMORY.md) — Persistent agent memory
- [`NOTIFY.md`](NOTIFY.md) — Completion notification
- [`OUTPUT_STYLES.md`](OUTPUT_STYLES.md) — Output styles (M28)
- [`REFERENCES.md`](REFERENCES.md) — References (@-context)
- [`RESUME.md`](RESUME.md) — Resuming work: what a fresh session inherits (files, not conversation), and the six pieces of the prompt that bridges them
- [`RELAY.md`](RELAY.md) — The context relay: one long task, more than one session — the loop the operator allowed for one shape, the two topologies, the use cases, and what a relay never does
- [`RULES.md`](RULES.md) — Project rules (AGENTS.md)
- [`SKILLS.md`](SKILLS.md) — Agent skills
- [`TUI_RENDER.md`](TUI_RENDER.md) — TUI rendering: markdown, syntax, and the reply header
- [`TUTORIAL_ADVANCED.md`](TUTORIAL_ADVANCED.md) — Advanced tutorial: power use
- [`TYPE_AHEAD.md`](TYPE_AHEAD.md) — Type-ahead: typing while jichi works (M254, opt-in since M257)
- [`VOICE.md`](VOICE.md) — Voice: speaking and listening
- [`WORKBENCH.md`](WORKBENCH.md) — The terminal workbench: jichi with an editor, a browser, a PDF reader and a file manager — layouts, use cases per pack, and checking the model's answers


## Models, providers and cost

Which model, pointed where, and what each turn actually spends.

- [`CHOOSING_A_MODEL.md`](CHOOSING_A_MODEL.md) — Choosing a model — tiny, small, or large, and the question you must ask it first
- [`COMPACTION.md`](COMPACTION.md) — Auto-compaction
- [`CONVERT.md`](CONVERT.md) — Converting Continue and opencode configs
- [`GATEWAY_ADMIN.md`](GATEWAY_ADMIN.md) — Configuring an LLM gateway for agentic coding tools
- [`HARNESS.md`](HARNESS.md) — jichi-harness: driving jichi or any agent on its own: what the harness protects, the commands as they land, and the modes
- [`LOCAL_MODELS.md`](LOCAL_MODELS.md) — Local models: the offline study machine
- [`MODELS.md`](MODELS.md) — Models, servers & fallback
- [`PROMPT_CACHING.md`](PROMPT_CACHING.md) — Prompt caching
- [`ROUTING.md`](ROUTING.md) — Tiered model routing
- [`TOOL_OUTPUT_COST.md`](TOOL_OUTPUT_COST.md) — What tool output costs, and how to spend less


## Tools the agent can call

Every capability jichi exposes to the model, and how to add your own.

- [`BACKGROUND.md`](BACKGROUND.md) — Background commands (M26)
- [`DOCS.md`](DOCS.md) — External documentation index (`search_docs` / `@docs`)
- [`EDITING.md`](EDITING.md) — Editing: `apply_patch` and diff preview
- [`FORMATTING.md`](FORMATTING.md) — Formatting: `format_file` and `formatCommand` (M263)
- [`GIT.md`](GIT.md) — Git tools & self-review
- [`HOOKS.md`](HOOKS.md) — Lifecycle hooks (M25)
- [`LSP.md`](LSP.md) — LSP diagnostics & code navigation
- [`MCP.md`](MCP.md) — MCP servers — giving the agent tools jichi does not have
- [`MEDIA_GEN.md`](MEDIA_GEN.md) — Media generation (`generate_image` / `generate_audio`)
- [`ML_SUPPORT.md`](ML_SUPPORT.md) — Machine learning with jichi: what ships, what doesn't, how to extend
- [`MUSIC.md`](MUSIC.md) — Music development with jichi
- [`RAG.md`](RAG.md) — Retrieval-augmented generation (RAG)
- [`REPOMAP.md`](REPOMAP.md) — Repository map
- [`ROBOTICS.md`](ROBOTICS.md) — Robotics: driving sensors, actuators, and fleets with jichi
- [`ROBOTICS_BRINGLIST.md`](ROBOTICS_BRINGLIST.md) — Robotics bring-list, and the order to do things in
- [`SCAFFOLDING.md`](SCAFFOLDING.md) — Project scaffolding (`init`)
- [`SOUND.md`](SOUND.md) — Sound I/O: play_audio and record_audio (M163b)
- [`SQLITE.md`](SQLITE.md) — SQLite with jichi — three ways to give an agent a database, and what "read-only" really takes
- [`TESTING.md`](TESTING.md) — Structured test integration
- [`TRANSCRIBE.md`](TRANSCRIBE.md) — Audio transcription (`transcribe_audio`)
- [`USER_TOOLS.md`](USER_TOOLS.md) — User-defined tools
- [`VISION.md`](VISION.md) — Vision input (M29)
- [`WEBSEARCH.md`](WEBSEARCH.md) — Web search (M27)


## Autonomy, safety and what it leaves behind

Running jichi unattended, and being able to say afterwards what it did.

- [`AGENT_COLLABORATION.md`](AGENT_COLLABORATION.md) — Humans and agents, agents and agents: the collaboration map
- [`AUTONOMOUS_LOOPS.md`](AUTONOMOUS_LOOPS.md) — Autonomous loops: running jichi unattended over a set of tasks
- [`DRIVING_A_TEAM.md`](DRIVING_A_TEAM.md) — Driving a team of jichi agents: tasks, agent definitions, skills and supervision — what a 248-run drive taught, for learners and for the agents that drive jichi
- [`QUEUE_PROTOCOL.md`](QUEUE_PROTOCOL.md) — A queue of tasks for several agents: the protocol, the POSIX rule each step relies on, and the experiment that will measure it
- [`AUTONOMY.md`](AUTONOMY.md) — Autonomy envelope
- [`CONTAINER_TUTORIAL.md`](CONTAINER_TUTORIAL.md) — Tutorial: a container around jichi's shell — rootless podman, a record the shell cannot delete, one network door, all measured, and five mistakes made along the way
- [`CONTROL.md`](CONTROL.md) — The mid-run control channel (`--control`, M159)
- [`DAEMON.md`](DAEMON.md) — Daemon (warm process)
- [`GATE_INTEGRITY.md`](GATE_INTEGRITY.md) — Gate integrity: protecting the instrument, not just the product
- [`HARDENING.md`](HARDENING.md) — Hardening & extension (M130–M134)
- [`AGENT_SECURITY.md`](AGENT_SECURITY.md) — Security when you run agents: one, several, and across machines — what a model's shell reached, measured, and what narrows it (a user of its own, a firewall rule for that user)
- [`DATA_PLACEMENT.md`](DATA_PLACEMENT.md) — What data to keep where when you work with agents: private, business, development and testing; what a run stores; a section for universities
- [`SECRETS.md`](SECRETS.md) — The life of a secret: making, keeping, using and replacing a key, what a model's shell sees of it (measured), and the first hour after a leak
- [`BACKUP_TUTORIAL.md`](BACKUP_TUTORIAL.md) — Tutorial: a backup you have restored — an encrypted backup the keeper fetches, a key that can do one thing, and a restore drill that found three faults
- [`WHEN_A_RUN_GOES_WRONG.md`](WHEN_A_RUN_GOES_WRONG.md) — When an agent run goes wrong: stop, look, undo, write it down — what undo brought back and what it could not, measured
- [`READING_A_RUN.md`](READING_A_RUN.md) — Reading a run's record: six runs with a real model and the four places jichi wrote down what happened, as opposed to what the model said
- [`LIMITS.md`](LIMITS.md) — Limits: every default limit in jichi, where its number came from, and what `0` means for each
- [`LIMITS_TABLE.md`](LIMITS_TABLE.md) — Limits: the complete census, one entry per limit (507, 2026-11-21)
- [`LEARNING.md`](LEARNING.md) — Learning loop (mentor)
- [`OBSERVABILITY.md`](OBSERVABILITY.md) — Observability: what an autonomous jichi leaves behind, and how to read it
- [`DISTRIBUTED.md`](DISTRIBUTED.md) — jichi distributed: what works today, what does not, and what it would cost (an analysis, not a feature)
- [`PARALLEL.md`](PARALLEL.md) — Parallel agent swarm
- [`REWIND.md`](REWIND.md) — Conversational rewind (`/rewind` / `rewind`)
- [`SNAPSHOTS.md`](SNAPSHOTS.md) — Git snapshots & undo
- [`STRESS_TESTING.md`](STRESS_TESTING.md) — Stress-testing an LLM server with jichi fleets
- [`SUBAGENTS.md`](SUBAGENTS.md) — Subagents (`spawn_subagent`)
- [`SUPERVISING_A_DRIVE.md`](SUPERVISING_A_DRIVE.md) — Supervising a drive: the rules a supervisor keeps (pushed history, trailers, handovers, watching), each with its incident
- [`SUPERVISOR_OF_MANY.md`](SUPERVISOR_OF_MANY.md) — One jichi supervising many
- [`TELEMETRY.md`](TELEMETRY.md) — Telemetry / event logging
- [`TEST_INTEGRITY.md`](TEST_INTEGRITY.md) — Testing the tests
- [`TEST_TIERS.md`](TEST_TIERS.md) — The project's own test tiers — what each holds, and the incidents that shaped them
- [`TOOL_DECISIONS.md`](TOOL_DECISIONS.md) — What can it do to my machine, and who decides — the six mechanisms in order
- [`TUTORIAL_ORCHESTRATION.md`](TUTORIAL_ORCHESTRATION.md) — Tutorial: delegating to sub-agents — one, many, and when not to


## Driving jichi from something else

Scripts, editors, other machines, other front ends.

- [`ACP.md`](ACP.md) — ACP server
- [`AUTOCOMPLETE.md`](AUTOCOMPLETE.md) — Autocomplete
- [`DEPLOYMENT.md`](DEPLOYMENT.md) — Deployment: embedded devices, SSH, TUI & headless — for users and agents
- [`EDITORS.md`](EDITORS.md) — Editor integrations
- [`EMACS.md`](EMACS.md) — Emacs integration (`jichi.el`)
- [`EMBEDDING.md`](EMBEDDING.md) — Embedding jichi as a component
- [`CHATBOT.md`](CHATBOT.md) — jichi as a chatbot component for websites and applications: read-only, a fixed configuration, free local models
- [`EXPORT.md`](EXPORT.md) — Session export (`export` / `/export`)
- [`JUPYTERHUB.md`](JUPYTERHUB.md) — jichi under JupyterHub — what was measured, what was not, and how to decide
- [`REMOTE_SSH.md`](REMOTE_SSH.md) — Driving jichi on a remote server over SSH (headless)
- [`NETWORK_TOPOLOGIES.md`](NETWORK_TOPOLOGIES.md) — Network topologies for development and testing with agents: eight arrangements, what travels on each connection, and what goes wrong
- [`TWO_SYSTEMS.md`](TWO_SYSTEMS.md) — Two systems, one repository: mailbox branches, pinned patches, acknowledgements and corrections, with a tutorial that was run and what three days of real use showed
- [`PRIVATE_NETWORK_TUTORIAL.md`](PRIVATE_NETWORK_TUTORIAL.md) — Tutorial: a private network for your machines — an SSH tunnel, WireGuard, OpenVPN, and a model behind them, every step run and the wire watched
- [`SCREEN.md`](SCREEN.md) — Working across machines with GNU screen: one program reached from two machines, copy mode that stops it, and a 4.9.1 crash to avoid
- [`SCRIPTING.md`](SCRIPTING.md) — Scripting & pipes
- [`TMUX.md`](TMUX.md) — Running jichi under tmux (on remote servers)
- [`VIM.md`](VIM.md) — Vim / Neovim integration
- [`WEB_FRONTEND.md`](WEB_FRONTEND.md) — Web front-end


## Platforms and building

What has actually been compiled and run, and what it costs to build.

- [`BUILD.md`](BUILD.md) — Building jichi from source — the build-system reference
- [`CPP_BUILD.md`](CPP_BUILD.md) — Compiling jichi with a C++ compiler — and what it buys you, honestly
- [`C_STANDARDS.md`](C_STANDARDS.md) — C89/90 vs modern C — and what portability really costs
- [`LOW_MEMORY.md`](LOW_MEMORY.md) — Running jichi on low-RAM / embedded systems
- [`MACHINES.md`](MACHINES.md) — Machines — which computer a figure was measured on, and the reference build times
- [`MIGRATION.md`](MIGRATION.md) — Migrating from `jlu_continue` to `jichi`
- [`PLATFORMS.md`](PLATFORMS.md) — Platforms — what has actually been compiled and run (the long per-platform porting histories are in [`platform-notes/`](platform-notes/README.md))
- [`PLATFORM_RETEST.md`](PLATFORM_RETEST.md) — When a verified platform needs re-running — triggers, coverage debt, and the ladder
- [`PORTING_WINDOWS.md`](PORTING_WINDOWS.md) — jichi on Windows: where POSIX ends
- [`VERIFY_A_PLATFORM.md`](VERIFY_A_PLATFORM.md) — *Helping verify a platform.* For a self-learner or junior developer with a machine this project does not have: the tested commands, what each proves, what to send and never send, and how a report becomes a row (M716)
- [`ZIG_BUILD.md`](ZIG_BUILD.md) — Compiling jichi with the Zig compiler — findings, honestly


## Learning and teaching

The curriculum, the reading guides, and the craft tutorials.

- [`ARCHITECTURE.md`](ARCHITECTURE.md) — jichi's own architecture, layer by layer: the
  reference half of what `CLAUDE.md` used to carry (moved at M516, because 77% of that
  file could not reach a model)
- [`ARCHITECTURE_TUTORIAL.md`](ARCHITECTURE_TUTORIAL.md) — System architecture, and how to show it — a tutorial
- [`ASSIGNMENTS.md`](ASSIGNMENTS.md) — Assignments — practising the whole software lifecycle
- [`BENCH_LOCAL_GPU.md`](BENCH_LOCAL_GPU.md) — The local-GPU bench: measuring jichi against a small model on your own hardware
- [`PLATFORM_TESTING.md`](PLATFORM_TESTING.md) — *Does this work on my machine?* A six-rung ladder from `make check-target` to driving a model on a board, for a self-learner with one laptop. Teaches the judgement rather than the commands: telling an infrastructure failure from a result, proving a check can go red, and saying what you did not test (M682)
- [`DRIVE_LOG.md`](DRIVE_LOG.md) — *Does this work when somebody uses it?* The counterpart to the page above, and the one that found the defects the gates could not: every gate in this tree is offline, so none of them can see what a caller is told. A recipe, the discipline of getting ground truth FIRST, and the log of drives — which is also the corpus two deferred questions are waiting on.
- [`HAIKU.md`](HAIKU.md) — 自治の八句 — eight haiku for jichi
- [`ILLUSTRATION.md`](ILLUSTRATION.md) — Pictures in this documentation: what may be captured and what may be generated. A generated screenshot is a fabricated record; the capture recipe, the LocalAI setup, and an honest measurement of what the image model actually produced (M680)
- [`BIBLIOGRAPHY.md`](BIBLIOGRAPHY.md) — The reading jichi's documentation points at — 233 checked entries on the craft, C, C++, Zig, Rust, Python, Racket, Guile, Elixir, Haskell, Clojure, Ada/SPARK, interfaces, human–computer interaction, and object-oriented and logic programming (M636, M650, M670, M671, M677, M754)
- [`INTERFACE_TUTORIAL.md`](INTERFACE_TUTORIAL.md) — Interfaces — designing them, including the ones made of text — a tutorial
- [`TUI_PRINCIPLES.md`](TUI_PRINCIPLES.md) — The TUI's principles, on one page — what five documents decided, each rule with its source, and where they disagree (M756)
- [`LEARNER_STUDY.md`](LEARNER_STUDY.md) — A learner study — the protocol: five tasks, think-aloud, no coaching, consent first; not yet run (M756)
- [`LANGUAGE_COURSE.md`](LANGUAGE_COURSE.md) — Learning a language with jichi, from its official tutorial
- [`GAME_DEVELOPMENT.md`](GAME_DEVELOPMENT.md) — Learning game development with jichi — Godot's own docs as the corpus, and a gate that runs the game headless
- [`CRAFT_AB_TUTORIAL.md`](CRAFT_AB_TUTORIAL.md) — Grading a craft A/B — a step-by-step tutorial
- [`CURRICULUM.md`](CURRICULUM.md) — The curriculum — learning software development with an agent at your side
- [`DATA_STRUCTURES.md`](DATA_STRUCTURES.md) — Choosing a data structure — jichi has one, and that is an argument (M636f)
- [`ALGORITHMS.md`](ALGORITHMS.md) — Algorithms, read in the program you are using — four of jichi's own (hashing, edit distance, the SSE state machine, BM25), each measured on this tree; an ungraded reading page (M755)
- [`DEBUGGING.md`](DEBUGGING.md) — Debugging — finding out what is so: the order of work, a worked example with a sanitizer, a debugger, valgrind, a trace and a bisection, what each instrument cannot see, and what to do when the fault is not in the program
- [`DEBUGGABLE_DESIGN.md`](DEBUGGABLE_DESIGN.md) — Built to be debugged — design that lets a failure be found: stop at the fault, say so, make the mistake impossible; ten things to build in, with what each costs
- [`FUZZING.md`](FUZZING.md) — Fuzzing — letting the program meet inputs you did not think of: the target, the seeds and the oracle; a worked example with a blind and a coverage-guided fuzzer; properties, corpora and dictionaries; what a green run does not say; and what jichi's own fuzzing taught
- [`FILE_HANDLING.md`](FILE_HANDLING.md) — Handling files — what jichi does, where it is wrong, and what else there is (M636f)
- [`DOMAIN_MODELLING_TUTORIAL.md`](DOMAIN_MODELLING_TUTORIAL.md) — Domain modelling — a tutorial
- [`ORG_MODE.md`](ORG_MODE.md) — Emacs org-mode for a software project
- [`PROJECT_RECORDS.md`](PROJECT_RECORDS.md) — Keeping a project's records in plain text
- [`ADA_AND_C.md`](ADA_AND_C.md) — Ada, SPARK and C — proving what this project tests
- [`OBJECT_ORIENTED_TUTORIAL.md`](OBJECT_ORIENTED_TUTORIAL.md) — Objects — object-oriented programming, and what it means in a C89 codebase — a tutorial
- [`LOGIC_PROGRAMMING_TUTORIAL.md`](LOGIC_PROGRAMMING_TUTORIAL.md) — Logic — logic programming, Prolog, and what they mean beside a C89 agent — a tutorial
- [`PSEUDOCODE_TUTORIAL.md`](PSEUDOCODE_TUTORIAL.md) — Pseudocode — writing it, and turning it into real code — a tutorial
- [`READING_OPEN_SOURCE.md`](READING_OPEN_SOURCE.md) — Reading open-source C — with the agent as your reading partner
- [`READING_THE_STANDARD.md`](READING_THE_STANDARD.md) — Reading the C standard — a method, with jichi as the instrument
- [`SDLC.md`](SDLC.md) — The software development lifecycle in jichi: five journeys
- [`STATE_MACHINE_TUTORIAL.md`](STATE_MACHINE_TUTORIAL.md) — State machines — designing them, writing them, and knowing when not to — a tutorial
- [`TEACHING.md`](TEACHING.md) — Teaching with jichi: walk it before you assign it — the teacher's progression
- [`TEACHING_ASSIGNMENTS.md`](TEACHING_ASSIGNMENTS.md) — Teaching with jichi assignments
- [`TESTING_RUNBOOK.md`](TESTING_RUNBOOK.md) — The ten-step procedure for adding a test, each step naming the failure it prevents
- [`TESTING_TUTORIAL.md`](TESTING_TUTORIAL.md) — Writing tests, running them, and reading the result — a tutorial
- [`SIGPIPE_TUTORIAL.md`](SIGPIPE_TUTORIAL.md) — Tutorial: a broken pipe, and a measurement that measured nothing — what an ignored SIGPIPE does to a pipeline, why a shell cannot undo it, and how to check a measurement "under a condition" from inside the thing measured
- [`UML_TUTORIAL.md`](UML_TUTORIAL.md) — UML as mermaid — which diagram answers which question — a tutorial
- [`USE_CASE_TUTORIAL.md`](USE_CASE_TUTORIAL.md) — Writing use cases — a tutorial


## Other languages, by contrast

Reading tracks that teach a paradigm by comparing it with jichi's own C.

- [`CLOJURE_PARADIGM.md`](CLOJURE_PARADIGM.md) — Clojure by contrast — a Lisp on a giant, and immutability without the copy
- [`CPP_INTEROP.md`](CPP_INTEROP.md) — C → C++, gradually — the migration track
- [`ELIXIR_PARADIGM.md`](ELIXIR_PARADIGM.md) — Elixir by contrast — the actor model, and jichi's fork pool by another name
- [`GUILE_PARADIGM.md`](GUILE_PARADIGM.md) — Guile by contrast — Scheme, and the extension-language seam jichi didn't take
- [`HASKELL_PARADIGM.md`](HASKELL_PARADIGM.md) — Haskell by contrast — when the type checker enforces jichi's discipline
- [`MODEL_TOOLCHAIN_DIALECT.md`](MODEL_TOOLCHAIN_DIALECT.md) — When the model speaks an older dialect of your language
- [`PYTHON_AND_C.md`](PYTHON_AND_C.md) — Python and C — where the dynamic language meets the systems language (and why jichi left it)
- [`RACKET_PARADIGM.md`](RACKET_PARADIGM.md) — Racket by contrast — functional programming for someone who reads jichi
- [`RUST_INTEROP.md`](RUST_INTEROP.md) — C and Rust — the clean-boundary track (why this one is different)
- [`ZIG_INTEROP.md`](ZIG_INTEROP.md) — C → Zig, gradually — the migration track
- [`ZIG_REWRITE_ANALYSIS.md`](ZIG_REWRITE_ANALYSIS.md) — Would rewriting jichi in Zig pay off?


## The project record

Why jichi is the way it is, including everything that went wrong. This ships on purpose.

- [`ANECDOTES.md`](ANECDOTES.md) — Anecdotes & debugging war stories
- [`MISTAKES_OF_A_REVIEW.md`](MISTAKES_OF_A_REVIEW.md) — Mistakes of a review: what an agent got wrong in three days, by kind, and what stops each kind
- [`APPROACH.md`](APPROACH.md) — How jichi approaches building software
- [`COMPARED.md`](COMPARED.md) — jichi compared: Continue, opencode, Claude Code — for deciding whether it fits
- [`DECISIONS.md`](DECISIONS.md) — Decision register
- [`DEFERRED.md`](DEFERRED.md) — Deferred register
- [`DEFERRED_LOCAL_GPU.md`](DEFERRED_LOCAL_GPU.md) — Deferred until a local-model + GPU bench
- [`DOC_REVIEW.md`](DOC_REVIEW.md) — Reviewing the documentation — the rubric, and how to run a pass
- [`CODE_REVIEW.md`](CODE_REVIEW.md) — Reading code for review — five readings of one piece of code, and how to run one (M627)
- [`GROUNDED_DISCOURSE.md`](GROUNDED_DISCOURSE.md) — Discussing with a model — five moves, and the record that makes them checkable
- [`ARGUMENT.md`](ARGUMENT.md) — The argument you were already making — the house vernacular mapped to its names (rationale, warrant, defeater, qualifier), and `/predict` (M635)
- [`DRIVING.md`](DRIVING.md) — Driving jichi at a real project: what 28 runs measured
- [`LICENSING.md`](LICENSING.md) — Copyright and licensing — who owns jichi, and under what terms
- [`JOURNEY.md`](JOURNEY.md) — The journey — from first step to master's rest
- [`NOTICES.md`](NOTICES.md) — The bracketed tags — the registry
- [`PATTERN_LANGUAGE.md`](PATTERN_LANGUAGE.md) — A pattern language — what a pattern is, why the second word matters, and twelve of this tree's recurring forms read as one, with a map of how they lean on each other and how to find your own
- [`PHILOSOPHY.md`](PHILOSOPHY.md) — The philosophy of jichi
- [`PROJECT_TIMELINE.md`](PROJECT_TIMELINE.md) — jichi — project timeline, development & testing retrospective
- [`MILESTONE_HIGHLIGHTS.md`](MILESTONE_HIGHLIGHTS.md) — Milestone highlights: the bands from M0, the history to M296, and the public cuts (moved from the README on 2026-11-23)
- [`ROADMAP.md`](ROADMAP.md) — Roadmap
- [`SELF_GUIDANCE.md`](SELF_GUIDANCE.md) — Guiding yourself — the learner without a teacher: the two seats, honesty with yourself, patience as a method, and the questions a teacher would have asked
- [`SELF_IMPROVEMENT.md`](SELF_IMPROVEMENT.md) — Self-improvement & runtime band (M100+) — design & reference
- [`SESSION_RUNBOOK.md`](SESSION_RUNBOOK.md) — Session runbook — the order of execution, and why each step is in it


## Beyond this directory

| Where | What is in it |
|---|---|
| [`analysis/`](analysis/) | Dated post-mortems and measurements. Read one when a page cites it; each says what was measured and what was not. |
| [`plans/`](plans/) | Designs written before the work, kept afterwards so the prediction can be compared with the outcome. |
| [`proposals/`](proposals/) | Designs not yet built, each stating its own discard criteria. |
| [`dialogues/`](dialogues/) | Conversations that decided something. |
| [`curriculum/`](curriculum/) · [`assignments/`](assignments/) | The self-paced course and its graded tasks. Start at [`CURRICULUM.md`](CURRICULUM.md). |
| [`rules/`](rules/) | Per-task rules files, loaded by a config's `instructions` list rather than by the directory walk — the small, task-shaped half of the rules split (M516). |
| [`reading/`](reading/) | Four reading guides. Three are about the **source**: **ANNAI** (案内, beginner), **FUKABORI** (深掘り, expert), **TSUISEKI** (追跡, recorded runs traced back to the code — artifacts in [`reading/traces/`](reading/traces/)). The fourth is about the **record**: **KIROKU** (記録) — how to read 6.8 MB of project history without drowning, and the nine recurring shapes that make it a taxonomy rather than an archive. |
| [`case-studies/`](case-studies/) | Worked examples of jichi driven at a real codebase. |
| [`presentations/`](presentations/) | Marp slide decks. |
| [`licenses/`](licenses/) | **Candidate** licence texts, and the checksums that keep them verbatim. Nothing there grants anything — see [`LICENSING.md`](LICENSING.md). |
| [`i18n/`](i18n/) | Translations. English is the canonical text; see [`i18n/README.md`](i18n/README.md) for what that means. |

Outside `docs/`: [`../README.md`](../README.md) (the front page),
[`../CHANGELOG.md`](../CHANGELOG.md), [`../CONTRIBUTING.md`](../CONTRIBUTING.md),
[`../SECURITY.md`](../SECURITY.md), and [`../CLAUDE.md`](../CLAUDE.md) — the
agent-facing project instructions, which double as the densest architecture
summary that exists.
