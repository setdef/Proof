# Tooling

The gate's code, in `tasks/`, and how the gate uses its tools: its time limit, documentation, Steep, RubyCritic, RuboCop, and the stamping of a release's version. What the gate runs, and what a change has to pass, is in [CONTRIBUTING.md](../../../CONTRIBUTING.md#quality-gates). Where documentation goes, and how the examples are written, is in [the documentation style guide](../documentation_style.md).

## The gate checks a commit

`bin/ci` checks a commit: `HEAD`, or the revision given as its one argument. It makes a detached `git worktree` of the commit in a new temporary folder outside the repository, runs `bundle exec rake` there, and removes the worktree and the folder when the gate ends, whether it passes, fails, or is stopped. A push sends commits, so a pass that rests on files on disk can be a pass for files the pushed commit doesn't have: an unstaged change, an untracked file, or an edit made after the commit. [The Tao of Proof](../../../CONTRIBUTING.md#the-tao-of-proof) says never to report a pass that didn't happen. A separate checkout also lets a contributor keep editing, or start the next commit, while the gate runs, because nothing the gate reads changes.

The checkout is a real Git checkout, so `rake docs:examples`, which lists the files it runs with `git ls-files`, runs as it does in CI. It is outside the repository because RuboCop and `reuse lint` read every file under the repository, and the gate would read the checkout as well as the files it checks. When the gate ends, and when `bin/ci` is stopped, `bin/ci` stops whatever is left of the gate's process group before it removes the worktree, so no process left in that group is still reading the checkout when it goes. Steep forks each of its workers into a process group of its own, which that signal doesn't reach.

Two traps follow from the checkout's place. Bundler reads a relative `BUNDLE_PATH` from the folder of the `Gemfile`, which is the checkout, so `bin/ci` checks the path against the repository and gives the gate the absolute path it checked. And a `bin/ci` ended by SIGKILL can't clean up: it leaves the temporary folder and the worktree's record in `.git/worktrees`, which `git worktree prune` removes once the folder is gone.

Options weighed:

- `git archive` of the commit: it has no `.git`, and `rake docs:examples` fails without one. `reuse lint` passes on an archive.
- Refusing a dirty working tree: it keeps a contributor from editing while the gate runs, and the gate then can't check a commit while the next one is written.
- A local `git clone` of the repository: it copies more than a worktree does, for the same result.

## A check that stops answering

A check can crash in a way that leaves it waiting forever: Steep's type checker waited with no CPU use after one of the workers it forks died ([#169](https://github.com/setdef/Proof/issues/169)), and the gate waited on it until someone killed it by hand. Rake's default task therefore runs the gate's checks under one time limit of 15 minutes, through `GateTimeLimit`, so the limit bounds `bin/ci` on a contributor's computer and `bundle exec rake` in CI alike. The task invokes each check in a thread of its own and waits for all of them. When the limit runs out first, the task stops every process the checks started and exits with status 1. Its last lines list each check that hadn't finished, and the command that runs one alone:

```text
The gate's time limit of 15 minutes ran out before these checks finished: steep
A check that runs this long has crashed or hung, or the computer is too busy to run it.
Run each one alone, as in `bundle exec rake steep`, to see which.
```

The checks run at once, so the slowest one sets the gate's time. In one series of ten runs on a heavily loaded Mac, `steep check` alone took from 23 to 261 seconds, and in CI the whole gate takes under two minutes. Fifteen minutes is far past either, and it runs out before CI's job limit of 20 minutes, which also covers up to three minutes of setup, so a run in CI prints the check's name too.

A check that runs in Rake's process, such as `steep:loads` or `docs:placement`, has a thread and no process of its own, and Ruby can't stop one thread safely. The task lists it with the others, and its thread ends when Rake's process exits. A check that starts a process, such as `steep` or `test:ruby`, leaves that process behind when Rake exits, and the process holds the gate's output open, so whatever reads that output would go on waiting. `ProcessTree` lists every process below Rake's with `pgrep`, sends each one SIGTERM, and waits up to five seconds for them to end. Steep's workers print hundreds of lines of trace as they end, so the task prints its lines after they have ended, and the lines come last, where a contributor reads them.

A check that fails doesn't stop the others. The task waits for every check, then raises the first failure, so one run shows each check that fails.

Traps:

- The task counts one-second ticks of waiting against the limit, not the time on a clock. On macOS, `CLOCK_MONOTONIC`, which Ruby's monotonic time and the `timeout` library read, goes on counting while the computer sleeps, so a gate that slept for longer than the limit would fail as soon as the computer woke.
- `ProcessTree` misses a process whose parent exited before the limit ran out, because by then the process has another parent. `bin/ci` stops the gate's whole process group when the gate ends, which reaches such a process unless it is in a group of its own, as Steep's workers are.
- `pgrep` lists another process's children on macOS and Linux. `ps` lists them too, but on a heavily loaded Mac one `ps -A` waited for half a minute, and another for over three minutes, where `pgrep -P` answered in a tenth of a second. On a system without `pgrep`, the gate still prints the line and exits with status 1, and stops nothing.

Options weighed:

- A time limit for each check, where Rake starts it: each of the twelve checks would need a limit of its own, each sized to the same worst load, and each new check another. The checks run at once, so when Steep, the slowest, hangs, the gate ends no sooner than with one limit. A check that runs in Rake's process can't be stopped alone, so its limit would end the whole gate anyway.
- A time limit for the whole gate, in `bin/ci`: CI runs `bundle exec rake`, not `bin/ci`, so CI would keep only its job limit, which ends the job without saying which check was running. `bin/ci` sees processes, not checks, so it couldn't say which check in Rake's process was still running.
- Noticing that a check's processes have stopped using CPU: it would find a crash such as Steep's sooner, at any load. It misses a check that loops, so it still needs a time limit. A check in Rake's process shares Rake's CPU time with every other such check, so no reading of CPU time can single it out, and neither `ps` nor `pgrep` can say which check started a process.
- Rake's `multitask`, with a thread that watches it: Rake records when a task starts and nothing when it ends, so the watcher can't tell a check that is still running from one that has failed.
- Ruby's `Timeout.timeout` around the checks: it reads the monotonic clock, so it counts sleep.

## Documentation and its examples

The API documentation is RDoc in the `.rbs` files, written in Markdown. A `.rb` file has comments only inside method bodies, because RDoc takes a comment above a definition as its documentation, even with blank lines between. The gate checks both: `rake rdoc:coverage` for the `.rbs` files, and `rake docs:placement`, with `tasks/ruby_doc_comments.rb`, for the `.rb` files.

The examples in Markdown pages and in `.rbs` comments run as tests, through a runner written for Proof, in `tasks/doc_examples/`. `rake docs:examples` runs them, one Ruby process for each file.

Options weighed:

- A tool that already runs examples from `.rbs` comments: no maintained tool reads `.rbs` files.
- minitest-markdown: it silently passes a wrong `# =>` on the same line.
- The YARD tools: they read only YARD's `@example` tags.

## Steep

Steep checks four targets: `lib`, the domain gem, the usage gem, and the Rake tasks. Steep loads each target's signatures into every other target, so a signature that names a type from a library, such as `OptionParser` from `optparse`, needs that library in every target. A target that lacks it fails to build its types. Steep then checks none of that target's files, reports no error, and ends with "No type error detected". `steep check --validate=project` and `--validate=library` don't find it, because Steep validates a signature only in the target that lists it.

The Steepfile therefore holds one list of libraries, which Steep loads in every target, and `rake steep:loads`, with `tasks/steep_loads.rb`, fails the gate when any target doesn't load. It loads each target's signatures as Steep does, and names each target that fails with its first diagnostic, so the fix is one line in the list.

A class made by `Data.define`, and a class that reads its attributes through `attr_reader`, define methods that Steep can't see in the Ruby, so Steep reports each method its signature declares as missing. A `# @dynamic` annotation at the end of the class body names those methods. It says what the code does, and Steep still checks everything else about the class. The annotation goes last in the body because `docs:placement` forbids a comment directly above a definition.

A `# steep:ignore` comment hides every diagnostic on the lines it wraps, so Proof uses it only where Steep can't follow the code and no annotation, signature, or rewrite helps. A table such as a rule table takes a `# @type var` annotation on a local variable, which gives Steep the type of its literal before `.freeze` loses it. A `#:` assertion gives Steep a type that the method's signature, a check earlier in the method, or the structure of the call already establishes, and never a type that the code after it exists to refuse. Which of the domain's constructors take any value, and which declare their types, is in [Domain values](domain-values.md#a-value-that-breaks-a-rule-cant-exist).

`rake steep:check` gives Steep as many type-checking workers as `bin/ci` gives the tests: the number in `PARALLEL_TEST_PROCESSORS`, as `--jobs`. Steep otherwise forks one worker for each physical core, beside the tests and every other check, and the gate would use more of the computer than the half that `bin/ci` gives the tests. Where the variable isn't set, as in CI, Steep uses its default: one worker for each physical core, or at most 2 when the `CI` variable is set, as GitHub sets it on its runners.

Options weighed:

- `unreferenced!` on each target, so none loads another's signatures: the domain gem's and usage gem's signatures are also in `lib`'s list, and Steep gives a signature file to the first target that lists it, so `lib` would stop seeing them.
- A check of Steep's output for a target that reports nothing: Steep prints nothing for a target that fails to load and for one with no errors alike.

## RubyCritic

`rake rubycritic` runs RubyCritic once for each gem, over that gem's files, and each gem has to hold three rules: a score of at least 95, every file rated A, and no smell from reek or flay. The gems are `proof`, which is `lib` and `sig` at the root, the command line included, and each folder of `gems` that has a `lib`: `proof-domain` and `usage-rb` over their `lib` and `sig`. The gem is the unit that ships and changes alone. A folder added under `gems` is scored without a change to the task, because `CriticGem` finds gems by their folders.

RubyCritic's score is 100 minus 6.25 times the average cost of a file, so it is an average over the files it is given. Over the whole repository, a file of one gem moves the score of every other gem, and the average rises with how finely the files are split, even where each file is rated A. Scored alone, the files of one gem can't lift or sink the score of another. The floor of 95 may rise and never falls. A gem under it gets a better design, and no file is split or merged only for the score, because the score is a clue about the design and the per-file rules still hold.

The task runs RubyCritic on every gem before it fails, so one run names each gem that falls short, with each of its faults. RubyCritic has no option to fail on one file's rating or on a smell, so the task reads each gem's JSON report for those. It takes the score from the report as well, rather than working it out from the files' costs: RubyCritic rounds the report's score to two decimals, as it rounds the score it checks against `--minimum-score`, so the task and RubyCritic agree at the floor.

Options weighed:

- One run over every gem: the average rewards how finely files are split across gems that never ship together.
- One Rake task for each gem: each task would stop at its failure, so a run would name one gem at a time, and a gem added under `gems` would need a separate task.
- RubyCritic's `--minimum-score` for each gem: it fails the run without the gem's score, and the task still has to read the report for the ratings and smells.

## RuboCop's project root

RuboCop's project root is the topmost `Gemfile` or `gems.rb` above the working directory, not the nearest. In a checkout below a folder that has a `Gemfile`, the root is that folder, and a cop that compares a path with the root never matches. `Packaging/RequireRelativeHardcodingLib` looks for `<root>/lib`, so the gate passed a `require_relative("../lib/proof/git")` that CI refused. RuboCop has no option, environment variable, or setting for the root (rubocop/rubocop#11011, open), and it doesn't report the root it used, so the gate reported a pass that hadn't happened.

`.rubocop.yml` lists `tasks/rubocop_project_root.rb` under `require:`, so RuboCop loads it, and that code assigns the repository to `RuboCop::ConfigFinder.project_root`. The report in rubocop/rubocop#15108, a duplicate of #11011, gives this as a workaround. Every way RuboCop runs here reads `.rubocop.yml`, so each one gets the repository as its root: `bundle exec rubocop`, `rake rubocop`, the pre-commit hook, which runs `bundle exec rake`, and an editor's RuboCop server, which loads the configuration in a separate process. `test/rubocop_project_root_test.rb` runs RuboCop's root search in a checkout below a `Gemfile`, to show that the helper changes the root from that folder to the checkout, and checks that `.rubocop.yml` requires the helper.

Options weighed:

- Assigning the repository to `FileFinder.root_level`, where RuboCop's search for a `Gemfile` stops: RuboCop marks `FileFinder` as `@api private`, and `project_root=` is the writer that issue #15108 gives.
- A check in `bin/ci` or the Rake task that stops the gate when RuboCop's root isn't the repository: it covers only those two entry points, so `bundle exec rubocop` and an editor still check against the other folder, and it makes each contributor fix by hand what one line can fix.
- A wrapper script, such as `bin/rubocop`, that sets the root: the editor's server and a plain `bundle exec rubocop` don't run it.
- A `.rubocop.yml` or `Gemfile` in each folder above a checkout: it asks every contributor to change folders that aren't in the repository.

## A release's version

The committed version of Proof is `0.0.0`, in `lib/proof/version.rb` and in `Gemfile.lock`: the version of a build that isn't a release, and Fledge's default. A release gets its version in the checkout that builds it, and no commit is made for it, so a release never waits for a commit to reach a busy trunk and pass CI. The version has to be committed in some form, because Bundler in frozen mode, which the gate and CI use, refuses a gemspec or path gem whose version differs from `Gemfile.lock`, and Fledge refuses a path gem whose version differs from the lockfile too. Fledge also evaluates the gemspec at build time and ships the result, so `Proof::VERSION`, which `proof.gemspec` reads from `lib/proof/version.rb` as text, and the lockfile have to agree in the checkout that Fledge builds.

`rake release:stamp[TAG]` makes them agree: it writes the tag's version into `lib/proof/version.rb` and runs `bundle lock`, with `BUNDLE_FROZEN` set to false, so a frozen environment doesn't refuse the lockfile's change. It is for the checkout that builds a release ([#61](https://github.com/setdef/Proof/issues/61)), and nobody runs it on trunk's committed tree. `test/proof_test.rb` checks that the version is `0.X.Y` and that `Gemfile.lock` locks it, which holds in trunk's tree and in a stamped checkout alike, so a release's build may run the gate before or after it stamps.

The task checks that the tag is a version as Semantic Versioning 2.0.0 writes a release's, and not that its major number is 0, because that releases are `0.X.Y` is a rule of the release process, not of stamping.

The path gems, `gems/proof-domain` and `gems/usage-rb`, keep separate versions. Neither is published, and the lockfile already agrees with them.

Options weighed:

- A release commit that sets the version, as Fledge makes: Fledge's users install it through Bundler from the tagged commit's files, so its version has to be in them. Nobody installs Proof that way, and the commit would have to reach a busy trunk and pass CI before the tag could go on it.
- Stamping `Proof::VERSION` alone, with no `bundle lock`: the gemspec reads the same file, so the gemspec and the lockfile would disagree within one build, and frozen Bundler and Fledge would both refuse it.
