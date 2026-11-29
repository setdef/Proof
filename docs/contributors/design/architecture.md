# Architecture

How Proof is built: the libraries, the layout of the code, and how the parts fit. It is the design document of each part that is built: how the part works and why. What Proof must do is in the user documentation, such as [How Proof works](../../how-proof-works.md), which is written ahead of the code, and [the decision records](../decisions/README.md) hold the architectural decisions, such as Ruby, placement without an external scheduler, Git as the transport, connections out to the server, and no root. Choices of tool and library never reach the bar for a record, so they are here. These parts have design documents of their own: [Domain values](domain-values.md), [Runs](runs.md), [Placement](placement.md), [The store of runs on SQLite](sqlite-runs.md), [Trust](trust.md), [Pool and project files](pool-and-project-files.md), [Git](git.md), [usage-rb](usage-rb.md), [The command line](command-line.md), [The server](server.md), and [Tooling](tooling.md).

Each section states how Proof is built, then lists the options weighed and why each lost. A measurement is stated with its numbers. The words are [the glossary's](../../glossary.md).

## Layout and model

### One model for the command, the server, and the runner

Proof has one bounded context. It has a shared kernel, which holds the ideas all three roles use (runs, tasks, resources, labels, the run states), and one module each for the command, the server, and the runner. The three always run one version and share one glossary, so the kernel's words mean the same in every module. The modules show which rule needs which guarantee. The server's modules need a store that can refuse a second decision. The runner's need a workspace lease that a prune can't race ([How Proof works](../../how-proof-works.md#what-a-runner-gives-each-run)) and one prune at a time across a host's runners ([#77](https://github.com/setdef/Proof/issues/77)).

Options weighed:

- Three separate models, translated at the protocol: nothing would differ between them to translate. Every translation would be code that can drift, with nothing gained.
- One model with no modules: it works, and it hides which rule needs which guarantee from a reader who has to change one.

### The domain gem and the code around it

The domain lives in a gem in this repository, `gems/proof-domain`. It has no runtime dependencies, only Ruby's standard library, and a test fails if the gem loads anything outside itself. Ruby's default gems are part of its standard library, so the test counts one at the version Ruby ships as standard wherever a bundle installed it: Falcon requires the `openssl` gem, and `Gemfile.lock` locks 4.0.2, the version Ruby 4.1.0-preview1 ships, which Bundler installs in the bundle.

- Domain services receive their ports by keyword.
- A port is an RBS interface and nothing more. Every port that stores something has an in-memory adapter and a Minitest contract module. The contract tests also cover two threads at once and reopening the store after a restart.

Everything that touches the outside lives in `lib/proof`, and depends on the domain gem, never the reverse: the use cases, the unit of work that owns transactions, the adapters, and three composition roots, one each for the command, the server, and the runner.

```text
gems/proof-domain/   value objects, domain services, port interfaces,
                     in-memory adapters, contract modules
lib/proof/           use cases, unit of work, adapters, composition roots
```

[Fledge](https://github.com/setdef/Fledge) ships an in-project path gem as part of the app. Three traps:

- The folder on disk ships, not the list of files in the gemspec, so a file left in the folder ships.
- Fledge evaluates the gemspec at build time and writes the result into the app. A `files` list the gemspec computes, for example from `git ls-files`, comes from the build machine's checkout, and the app needs no Git where it runs.
- Fledge refuses a path gem whose version differs from the one in `Gemfile.lock`.

Options weighed:

- Folders in one gem: no boundary a test can hold, so a dependency in the wrong direction goes unnoticed until someone reads the diff.
- A separate gem for use cases: each use case has one front end, so nothing shares them, and a gem boundary would only add a version to keep in step.
- A gem per role: the shared kernel is used by all three, and the roles never ship apart.

### Output and artifacts

A run's output and its artifacts are separate consistency boundaries, kept consistent with the run by ordering, not by a shared lock:

- A piece of output is durable before the server acknowledges it.
- A run becomes `succeeded` only after its whole output and its artifacts' manifest are stored.

A run therefore never reports a pass over output that is missing.

Options weighed:

- Output as facts in the run's list: each piece would rebuild and recheck the whole run, and would contend with every placement decision on it.

### Events

The server publishes an event only after the unit of work that produced it commits. A listener therefore never acts on a fact that a rollback later removes.

Options weighed:

- Publishing inside the unit of work: a listener could start work, such as sending output to a follower, on a fact the rollback then erases.

## Libraries

### Requests to the server

The command and the runners call the server with Ruby's Net::HTTP, pinned through its certificate-verification callback. It didn't block other fibers in a measurement: three one-second requests at once took 1.03 seconds.

Options weighed:

- httpx and async-http: dependencies for nothing Proof needs.

### Native calls

Native calls go through Fiddle on every system. Fledge's runtimes ship Fiddle as a bundled gem, and Fledge's tests call native code through it in built apps on macOS and Linux. No Proof code has yet called Win32 through it. `Kernel#syscall` can't do the job everywhere: it raises `NotImplementedError` on macOS (measured on Ruby 4.1.0-preview1), it doesn't exist on Windows, and its call numbers differ between x86-64 and ARM64 Linux.

Options weighed:

- `Kernel#syscall` on Linux with Fiddle elsewhere: two ways to do one thing.
- A helper program in another language for each native call: a second language, which [the decision for Ruby](../decisions/0001-proof-is-ruby-shipped-as-a-fledge-app.md) rules out without a reason only it can meet.

### Ending a Linux run's processes and holding its memory

The Linux runner ends what a run started with a subreaper and a process group, and holds the run to its memory with a systemd scope:

- The runner makes itself the child subreaper by calling `prctl(PR_SET_CHILD_SUBREAPER, 1)` through Fiddle, with a plain, non-variadic signature, as [Native calls](#native-calls) says native calls go. An orphaned descendant is then reparented to the runner and stays a zombie, which `kill -0` still answers, until the runner reaps it with `Process.wait`.
- The runner starts the command with `Process.spawn(..., pgroup: true)` and ends the group with `Process.kill` on the negative group ID: `TERM`, then `CONT` for a stopped process, then `KILL`, as [How Proof works](../../how-proof-works.md#how-a-run-ends) says a run ends.
- A process that leaves the group with `setsid` survives those signals. When its parent exits, it is an orphan and comes back to the runner, which holds it as a child to signal and reap.
- The runner starts the command in `systemd-run --user --scope -p MemoryMax=… -p MemorySwapMax=0`, with `MemoryMax` set to the run's memory request and `MemorySwapMax` set to zero.
- The runner reads a run's memory from `/proc/PID/smaps_rollup`, which has `Pss` and `SwapPss`, and which an account can read for its own processes, including those inside such a scope. The scope's `memory.current` and `memory.peak` are readable by the account too. Another account's processes aren't readable.

These were measured in disposable virtual machines running Debian 13 (kernel 6.12, systemd 257) and Ubuntu 24.04.5 (kernel 6.8, systemd 255), on x86-64, with Ruby 4.1.0-preview1 and Fiddle 1.1.8, as an ordinary account with no sudo, over SSH, with no desktop. The results were the same on both systems. ARM64 is unmeasured.

- With the subreaper call, an orphaned grandchild was reparented to the Ruby process and stayed a zombie until `Process.wait` reaped it. Without the call, the orphan went to PID 1 and `Process.wait` raised `ECHILD`.
- `Process.kill("-TERM", pgid)`, `"-CONT"`, and `"-KILL"` ended every process in the group, including a stopped one. A process that called `setsid` was in its own session and group, and survived all three.
- A Ruby process that allocated 400 MB in a scope with `MemoryMax=200M` was ended with `SIGKILL` within a second. The Ruby parent saw `termsig=9`, and the user journal said the scope failed with result `oom-kill`. On a host with 2 GB of swap, `MemoryMax=200M` alone didn't end it: the excess went to swap, and the process exited 0 after 1.5 to 20 seconds. With `MemorySwapMax=0` added, it was killed within 0.2 seconds.
- The limit worked over SSH with no desktop. With lingering off, it worked while a login session existed. With lingering off and no session, it failed to start ("Failed to connect to bus"). With lingering on and no session, it worked.

Options weighed:

- `Kernel#syscall` for the subreaper call: ruled out under [Native calls](#native-calls), because it doesn't exist on macOS or Windows and its call numbers differ between x86-64 and ARM64 Linux.
- A process group alone: a process that calls `setsid` escapes it, as measured.
- `MemoryMax` alone: swap defeats it on a host that has swap, as measured.

### Use cases, validation, and composition

Use cases are plain Ruby objects. A refused rule raises a dedicated error class. The domain's constructors check inputs. The composition roots are plain Ruby that builds the objects and hands each its ports.

Options weighed:

- dry-operation: adds dry-monads and Zeitwerk, 63 ms to every start of the command, and its transaction support ties use cases to Sequel.
