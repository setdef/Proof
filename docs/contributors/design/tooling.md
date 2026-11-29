# Tooling

The gate's code, in `tasks/`, and how the gate uses its tools: documentation, Steep, RubyCritic, RuboCop, and the stamping of a release's version. What the gate runs, and what a change has to pass, is in [CONTRIBUTING.md](../../../CONTRIBUTING.md#quality-gates). Where documentation goes, and how the examples are written, is in [the documentation style guide](../documentation_style.md).

## The gate checks a commit

`bin/ci` checks a commit: `HEAD`, or the revision given as its one argument. It makes a detached `git worktree` of the commit in a new temporary folder outside the repository, runs `bundle exec rake` there, and removes the worktree and the folder when the gate ends, whether it passes, fails, or is stopped. A push sends commits, so a pass that rests on files on disk can be a pass for files the pushed commit doesn't have: an unstaged change, an untracked file, or an edit made after the commit. [The Tao of Proof](../../../CONTRIBUTING.md#the-tao-of-proof) says never to report a pass that didn't happen. A separate checkout also lets a contributor keep editing, or start the next commit, while the gate runs, because nothing the gate reads changes.

The checkout is a real Git checkout, so `rake docs:examples`, which lists the files it runs with `git ls-files`, runs as it does in CI. It is outside the repository because RuboCop and `reuse lint` read every file under the repository, and the gate would read the checkout as well as the files it checks. When the gate ends, and when `bin/ci` is stopped, `bin/ci` stops whatever is left of the gate's process group before it removes the worktree. No check is then still reading the checkout when it goes, and no process of a check that failed or was stopped outlives the gate.

Two traps follow from the checkout's place. Bundler reads a relative `BUNDLE_PATH` from the folder of the `Gemfile`, which is the checkout, so `bin/ci` checks the path against the repository and gives the gate the absolute path it checked. And a `bin/ci` ended by SIGKILL can't clean up: it leaves the temporary folder and the worktree's record in `.git/worktrees`, which `git worktree prune` removes once the folder is gone.

Options weighed:

- `git archive` of the commit: it has no `.git`, and `rake docs:examples` fails without one. `reuse lint` passes on an archive.
- Refusing a dirty working tree: it keeps a contributor from editing while the gate runs, and the gate then can't check a commit while the next one is written.
- A local `git clone` of the repository: it copies more than a worktree does, for the same result.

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

Options weighed:

- `unreferenced!` on each target, so none loads another's signatures: the domain gem's and usage gem's signatures are also in `lib`'s list, and Steep gives a signature file to the first target that lists it, so `lib` would stop seeing them.
- A check of Steep's output for a target that reports nothing: Steep prints nothing for a target that fails to load and for one with no errors alike.

## RubyCritic

`rake rubycritic` runs RubyCritic once for each gem, over that gem's files, and each gem has to hold three rules: a score of at least 95, every file rated A, and no smell from reek or flay. The gems are `proof`, which is `lib` and `sig` at the root, the command line included, and each folder of `gems` that has a `lib`: `proof-domain` and `usage-rb` over their `lib` and `sig`. The gem is the unit that ships and changes alone. A folder added under `gems` is scored without a change to the task, because `CriticGem` finds gems by their folders.

RubyCritic's score is 100 minus 6.25 times the average cost of a file, so it is an average over the files it is given. Over the whole repository, a file of one gem moves the score of every other gem, and the average rises with how finely the files are split, even where each file is rated A. Scored alone, the files of one gem can't lift or sink the score of another. The floor of 95 may rise and never falls. A gem under it gets a better design, and no file is split or merged only for the score, because the score is a clue about the design and the per-file rules still hold.

The task runs every gem before it fails, so one run names each gem that falls short, with its score and the floor, and each file or smell under it. RubyCritic writes each gem's report to `tmp/rubycritic/<gem>/report.json`, and `CriticGem` reads the score from it. The score in the report is rounded to two decimals, as RubyCritic rounds it for its `--minimum-score`, so the task and RubyCritic agree at the floor. RubyCritic has no option to fail on one file's rating or on a smell, which is why the task reads the report: `CriticFaults` lists each file rated below A and each smell.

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
