# Architecture

How Proof is built: the libraries, the layout of the code, and how the parts fit. It is the design document of each part that is built: how the part works and why. What Proof must do is in the user documentation, such as [How Proof works](../../how-proof-works.md), which is written ahead of the code, and [the decision records](../decisions/README.md) hold the architectural decisions, such as Ruby, placement without an external scheduler, Git as the transport, connections out to the server, and no root. Choices of tool and library never reach the bar for a record, so they are here. These parts have design documents of their own: [Domain values](domain-values.md), [Runs](runs.md), [Placement](placement.md), [The store of runs on SQLite](sqlite-runs.md), [Trust](trust.md), [Pool and project files](pool-and-project-files.md), [Git](git.md), [usage-rb](usage-rb.md), [The command line](command-line.md), and [The server](server.md).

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

### Documentation

The API documentation is RDoc in the `.rbs` files, written in Markdown. A `.rb` file has comments only inside method bodies, because RDoc takes a comment above a definition as its documentation, even with blank lines between. The gate checks both: `rake rdoc:coverage` for the `.rbs` files and `rake docs:placement` for the `.rb` files.

Documentation examples in Markdown pages and in `.rbs` comments run as tests, through a runner written for Proof. `rake docs:examples` runs them, one Ruby process for each file.

Options weighed:

- A tool that already runs examples from `.rbs` comments: no maintained tool reads `.rbs` files.
- minitest-markdown: silently passes a wrong `# =>` on the same line.
- The YARD tools: read only YARD's `@example` tags.

### Type checking

Steep checks four targets: `lib`, the domain gem, the usage gem, and the Rake tasks. Steep loads each target's signatures into every other target, so a signature that names a type from a library, such as `OptionParser` from `optparse`, needs that library in every target. A target that lacks it fails to build its types. Steep then checks none of that target's files, reports no error, and ends with "No type error detected". `steep check --validate=project` and `--validate=library` don't find it, because Steep validates a signature only in the target it belongs to.

The Steepfile therefore holds one list of libraries and loads it in every target, and `rake steep:loads` fails the gate when any target doesn't load. It loads each target's signatures as Steep does, and names each target that fails with its first diagnostic, so the fix is one line in the list.

A class made by `Data.define`, and a class that reads its attributes through `attr_reader`, define methods that Steep can't see in the Ruby, so Steep reports each method its signature declares as missing. A `# @dynamic` annotation at the end of the class body names those methods. It says what the code does, and Steep still checks everything else about the class. A `# steep:ignore` comment hides every diagnostic on the lines it wraps, so Proof uses it only where Steep can't follow the code and no annotation, signature, or rewrite helps. The annotation goes last in the body because the comment-placement check forbids a comment directly above a definition. A table such as a rule table takes a `# @type var` annotation on a local variable, which gives Steep the type of its literal before `.freeze` loses it. A `#:` assertion gives Steep a type that the method's signature, a check earlier in the method, or the structure of the call already establishes, and never a type that the code after it exists to refuse.

Options weighed:

- `unreferenced!` on each target, so none loads another's signatures: the domain gem's and usage gem's signatures are also in `lib`'s list, and Steep gives a signature file to the first target that lists it, so `lib` would stop seeing them.
- A check of Steep's output for a target that reports nothing: Steep prints nothing for a target that fails to load and for one with no errors alike.

### RubyCritic

`rake rubycritic` runs RubyCritic once for each gem, over that gem's own files, and each gem has to hold three rules: a score of at least 95, every file rated A, and no smell from reek or flay. The gems are `proof`, which is `lib` and `sig` at the root, the command line included, and each folder of `gems` that has a `lib`: `proof-domain` and `usage-rb` over their own `lib` and `sig`. The gem is the unit that ships and changes on its own. A folder added under `gems` is scored without a change to the task, because the task finds gems by their folders.

RubyCritic's score is 100 minus 6.25 times the average cost of a file, so it is an average over the files it is given. Over the whole repository, a file of one gem moves the score of every other gem, and the average rises with how finely the files are split, even where each file is rated A. Scored alone, the files of one gem can't lift or sink the score of another. The floor of 95 may rise and never falls. A gem under it gets a better design, and no file is split or merged only for the score, because the score is a clue about the design and the per-file rules still hold.

The task runs every gem before it fails, so one run names each gem that falls short, with its score and the floor, and each file or smell under it. RubyCritic writes each gem's report to `tmp/rubycritic/<gem>/report.json`, and `CriticGem` reads the score from it. The score in the report is rounded to two decimals, as RubyCritic rounds it for its own `--minimum-score`, so the task and RubyCritic agree at the floor. RubyCritic itself has no option to fail on one file's rating or on a smell, which is why the task reads the report: `CriticFaults` lists each file rated below A and each smell.

Options weighed:

- One run over every gem: the average rewards how finely files are split across gems that never ship together.
- One Rake task for each gem: each task would stop at its own failure, so a run would name one gem at a time, and a gem added under `gems` would need a task of its own.
- RubyCritic's `--minimum-score` for each gem: it fails the run without the gem's score, and the task still has to read the report for the ratings and smells.

### RuboCop

RuboCop's project root is the topmost `Gemfile` or `gems.rb` above the working directory, not the nearest. In a checkout below a folder that has a `Gemfile`, the root is that folder, and a cop that compares a path with the root never matches. `Packaging/RequireRelativeHardcodingLib` looks for `<root>/lib`, so the gate passed a `require_relative("../lib/proof/git")` that CI refused. RuboCop has no option, environment variable, or setting for the root (rubocop/rubocop#11011, open), and it doesn't report the root it used, so the gate reported a pass that hadn't happened.

`.rubocop.yml` loads `tasks/rubocop_project_root.rb` with `require:`, and that file assigns the repository to `RuboCop::ConfigFinder.project_root`. The report in rubocop/rubocop#15108, a duplicate of #11011, gives this as a workaround. Every way RuboCop runs here reads `.rubocop.yml`, so each one gets the repository as its root: `bundle exec rubocop`, `rake rubocop`, the pre-commit hook, which runs `bundle exec rake`, and an editor's RuboCop server, which loads the configuration in its own process. `test/rubocop_project_root_test.rb` runs RuboCop's root search in a checkout below a `Gemfile`, to show that the helper changes the root from that folder to the checkout, and checks that `.rubocop.yml` requires the helper.

Options weighed:

- Assigning the repository to `FileFinder.root_level`, where RuboCop's search for a `Gemfile` stops: RuboCop marks `FileFinder` as `@api private`, and `project_root=` is the writer that issue #15108 gives.
- A check in `bin/ci` or the Rake task that stops the gate when RuboCop's root isn't the repository: it covers only those two entry points, so `bundle exec rubocop` and an editor still check against the other folder, and it makes each contributor fix by hand what one line can fix.
- A wrapper script, such as `bin/rubocop`, that sets the root: the editor's server and a plain `bundle exec rubocop` don't run it.
- A `.rubocop.yml` or `Gemfile` in each folder above a checkout: it asks every contributor to change folders that aren't in the repository.

### A release's version

The committed version of Proof is `0.0.0`, in `lib/proof/version.rb` and in `Gemfile.lock`: the version of a build that isn't a release, and Fledge's default. A release gets its version in the checkout that builds it, and no commit is made for it, so a release never waits for a commit to reach a busy trunk and pass CI. The version has to be committed in some form, because Bundler in frozen mode, which the gate and CI use, refuses a gemspec or path gem whose version differs from `Gemfile.lock`, and Fledge refuses a path gem whose version differs from the lockfile too. Fledge also evaluates the gemspec at build time and ships the result, so `Proof::VERSION`, which `proof.gemspec` reads from `lib/proof/version.rb` as text, and the lockfile have to agree in the checkout that Fledge builds.

`rake release:stamp[TAG]` makes them agree. Given a tag such as `v0.2.0`, or `0.2.0`, it writes the version without its `v` into `lib/proof/version.rb` and runs `bundle lock` with `BUNDLE_FROZEN` set to false, so a frozen environment doesn't refuse the lockfile's change. The release workflow calls it in its own checkout. Nobody runs it on trunk's committed tree. `test/proof_test.rb` checks that the version is `0.X.Y` and that `Gemfile.lock` locks it, which holds in trunk's tree and in a stamped checkout alike, so the release workflow may run the gate before or after it stamps.

The task takes three whole numbers with no leading zeros, as Semantic Versioning 2.0.0 requires, and an optional leading `v`. A prerelease, a build suffix, or any other form is refused with exit status 2 and a message that says what the task takes, and nothing changes. The task checks the form and not the major number, because that releases are `0.X.Y` is a rule of the release process, not of stamping. A version file with no `VERSION`, or a `bundle lock` that fails, exits with status 1, and a failed lock puts the version file back. `ReleaseVersion`, in `tasks/release_version.rb`, holds the code, and `test/release_version_test.rb` runs it on a throwaway copy of a small project, never on this checkout.

The path gems, `gems/proof-domain` and `gems/usage-rb`, keep their own versions. Neither is published, and the lockfile already agrees with them.

Options weighed:

- A release commit that sets the version, as Fledge makes: Fledge's users install it through Bundler from the tagged commit's files, so its version has to be in them. Nobody installs Proof that way, and the commit would have to reach a busy trunk and pass CI before the tag could go on it.
- Stamping `Proof::VERSION` alone, with no `bundle lock`: the gemspec reads the same file, so the gemspec and the lockfile would disagree within one build, and frozen Bundler and Fledge would both refuse it.
