# Architecture

How Proof is built: the libraries, the layout of the code, and how the parts fit. It is the design document of each part that is built: how the part works and why. What Proof must do is in the user documentation, such as [How Proof works](../../how-proof-works.md), which is written ahead of the code, and [the decision records](../decisions/README.md) hold the architectural decisions, such as Ruby, placement without an external scheduler, Git as the transport, connections out to the server, and no root. Choices of tool and library never reach the bar for a record, so they are here. These parts have design documents of their own: [Domain values](domain-values.md), [Runs](runs.md), [Placement](placement.md), [The store of runs on SQLite](sqlite-runs.md), [Trust](trust.md), [Pool and project files](pool-and-project-files.md), [Git](git.md), and [usage-rb](usage-rb.md).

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

### Command line

The command reads its command line with [usage-rb's parser](usage-rb.md), against `lib/proof/command_line/spec.json`, which `usage generate json` writes from [`proof.usage.kdl`](../../../proof.usage.kdl), so a flag added to the spec reaches the parser and the help together. The help is written from the same file, with no KDL read at run time and no `kdl` gem, so the command starts on Ruby's standard library alone. `Proof::CommandLine::Messages` words each mistake the parser finds, which the parser asks it for as a subclass of `Usage::Messages`, and the command prints the line and exits 2, the status [`proof.usage.kdl`](../../../proof.usage.kdl) gives to a mistake on the command line. For a flag the command doesn't take, Ruby's did_you_mean gives the suggestion: `DidYouMean::SpellChecker`, given every switch the command takes there, `-h` and `--help` among them, answers `--os` for `--oss`. A flag written with one dash, or several short flags written together, gets no suggestion, because the letters of short flags are near each other. `Proof::CommandLine::FlagName` names short flags written together by the first letter Proof lacks ([issue #51](https://github.com/setdef/Proof/issues/51)), and names the word as typed when Proof has every letter before an `=`, as in `-q=1`, or when that letter is a dash, as in `-q-`, since neither `=` nor `-` is a letter a flag can have. `Proof::CommandLine::Builder` builds the value of the command from what the parser gave, with the class that a table gives for the command's words, and the global flags from `Usage::CommandTree#at`, as the parser and the help take them.

usage-rb's parser stops at `-h` or `--help` with the help of the command the words had reached, so `proof -h run` prints the help of `proof`. [clig.dev](https://clig.dev/#help) says that `-h` and `--help` ignore any other flags and arguments, so `Proof::CommandLine::HelpAsked.over` turns a mistake in the flags or words of a command that runs into that command's help when a word before the first `--` is `-h` or `--help`: `proof run test --oss -h` prints the help of `proof run`. A mistake made before the words name such a command stands, as in `proof frob -h`. A command with subcommands, given none, prints its help, as `proof` alone does.

`proof --version` has no command to hold the flag, because `proof` itself runs none. `Proof::CommandLine::VersionAsked`, a result of its own beside `HelpAsked` and `Parsed`, is what the parser gives for `--version` given to `proof` with no command, when `-h` and `--help` aren't given. The parser checks for it before help, so `proof --version -h` prints help. After a command that runs, as in `proof status --version`, `--version` is a global flag, and `Parsed` holds it. After a command with subcommands, as in `proof server --version`, the missing subcommand is a mistake, as `proof.usage.kdl` has it.

`proof run` takes Proof's flags anywhere before `--`. The words for the task follow `--`, as for `cargo run` and `npm run` ([issue #18](https://github.com/setdef/Proof/issues/18)). A plain word before `--`, as in `proof run test foo`, goes to the task, as `proof.usage.kdl` reads it: `usage` can mark a word after the task as a mistake only by requiring `--`, which would also refuse `proof run lint ::: test`. The parser is tested against the spec, so it does the same. Only a flag before `--` is refused, which is where typos of Proof's own flags happen. `:::` starts the next task, before or after `--`. After `--`, words go to the current task until a `:::`, the word after `:::` is the next task's name, and that task's words again follow `--`. usage-rb's parser reads every word after the first `--` as an argument's, and `Usage::Parsed#separated` gives those words apart, so `Proof::CommandLine::Tasks` reads the words before the first `--` and those after it: the first `--` after a task's name separates its words from Proof's flags, and a later `--` is one of the task's words. The tests compare the parser with `usage explain --format json` for command lines made from the spec, and a difference in whether a line is accepted or in what a word binds to fails the test. They include the front of each flag, command, and choice, which usage refuses. What usage can't say, such as the nearest flag in a mistake and where `:::` has no task before it or no name after it, has its own tests.

Options weighed:

- Samovar: reads options only before positional arguments, so it refused `proof run test --os linux`.
- dry-cli, at 1.4.1: a repeated `--os linux --os windows` kept only `windows`, silently. Every yes-or-no flag also gained a `--no-` form that the spec doesn't have, and it accepted the abbreviation `--dry` for `--dry-run`. `--os beos` and a missing task or script got no specific error, or none. It has no global flags, and it exits 1 for a command-line mistake where the spec gives 2.
- Thor: its list options took the task's flags.
- tty-option: has no subcommands, and has had no release since 2023.
- usage's reading of help alone: `proof run test --oss -h` would print a mistake, where clig.dev says that `-h` ignores the other flags.
- clig.dev's rule for help inside usage-rb's parser: the gem would read `-h` otherwise than usage, which it reads by, for a rule that is Proof's.
- Splitting the words of `proof run` at the first `--` of the words typed: it would repeat the parser's rule of where the separator is, and holds only because the parser never takes `--` as a flag's value.
- A `Parsed` with no command for `proof --version`: a use case could then be handed a command that isn't there, and each would have to check for one.
- A `version` member on `HelpAsked`: asking for the version isn't asking for help, and `HelpAsked` holds the path of the command whose help prints.

### The pool file on the server

`Proof::Server::CurrentPoolFile` holds the pool file the server uses and the mistake that `proof status` shows. It reads each text whole with `Proof::PoolFileReader`, which builds every value before it returns any, so a text with a mistake on any line leaves the last version that had none in use, and becomes the mistake, with its path and line. A text with no mistake becomes the pool file and clears the mistake. Before the first text with no mistake there is no pool file, so a server that starts with a mistake runs no runs. A file the server can't read, such as one that isn't there, is a mistake with no line, and the last good version stays in use. `port` is the pool file's port, or 7443, the page's default, when there is none.

`Proof::Server::PoolFileWatch` reads the file on each `check`, which the server makes when it starts and every second after, and gives the text to `CurrentPoolFile` when it differs from the last text it read, so an edit takes effect for the next run without a restart. It compares the text, not the file's time or size, so an edit within one tick of the file system's clock, a copy that keeps the old time, and an edit that keeps the size are all read. For each text it reads, it writes lines to standard error, after `proof:`, where the service manager records them:

| What it read | Lines |
| --- | --- |
| A text with no mistake | `proof: read PATH, and the next run uses it.` |
| A mistake, with a good version from before | `proof: PATH:LINE: REASON`, then `proof: the server keeps the last version of PATH that had no mistake until you fix it.` |
| A mistake, with no good version | `proof: PATH:LINE: REASON`, then `proof: the server runs no runs until you fix PATH.` |
| A file it can't read | `proof: PATH: the server can't read it: REASON`, then one of the two lines that follow a mistake |

The reason for a file it can't read is the system's text for the error, such as `No such file or directory`, without the call and the path that Ruby's message adds.

Options weighed:

- Notices of a change from the operating system, through the `listen` gem: it loads `rb-inotify` on Linux or `rb-fsevent` on macOS, with `ffi`, a gem with a native extension, and runs threads of its own, for one file of a few kilobytes.
- Comparing the file's modification time: two saves within one tick of the clock, or a copy that keeps the old time, would go unread.
- Reading the file again on `SIGHUP`, as nginx and sshd do: the pool file page says the server reads the file whenever it changes, with nothing for a person to send.
- Reading the file only before each placement: a mistake would show only when a run arrives, and a lower share would place nothing until something else asked for a placement.

### Requests to the server

The command and the runners call the server with Ruby's Net::HTTP, pinned through its certificate-verification callback. It didn't block other fibers in a measurement: three one-second requests at once took 1.03 seconds.

Options weighed:

- httpx and async-http: dependencies for nothing Proof needs.

### The HTTP server

The server is Falcon, which serves each connection on a fiber. Measured on Ruby 4.1.0-preview1, with 4 and with 40 long-lived streams open, Falcon answered a new request in 3 ms and 2 ms. `git push` and `git clone` through `git http-backend` worked with 40 streams open. Git's smart HTTP is served by `git http-backend`, because no maintained Rack library serves it.

A handler that blocks without yielding to the fiber scheduler stalls every request. Every wait in the server, on a socket, a subprocess, or a lock, has to yield.

Options weighed:

- Puma 8.1.3 with 4 threads, Iodine, and Agoo: each answered nothing with 4 streams open.
- WEBrick: passed the same measurement, but gives each connection a thread with no limit, and has a history of request-smuggling fixes.

#### Falcon in the server

`proof.gemspec` lists `falcon` at `~> 0.57.0`, and `Gemfile.lock` locks 0.57.0. Falcon is below 1.0, and its API changes between minor releases: 0.57.0 marks `Falcon::Server.middleware` deprecated in favor of `rack_middleware`. The pin takes patch releases of 0.57 only, and a new minor release is checked before Proof takes it.

`Proof::Server::Https` serves a Rack application with `Falcon::Server`, over sockets that are already listening, wrapped in io-endpoint's `BoundEndpoint` and `SSLEndpoint`. Falcon's TLS setup isn't used: it loads only RSA keys, and the server's key is EC P-256. `Https.context` makes the `OpenSSL::SSL::SSLContext`, with TLS 1.3 as both its least and its most version, and the server's identity as its certificate and key, so a client that offers only TLS 1.2 is refused in the handshake, before any request. Each connection speaks HTTP/1.1, with no ALPN: Net::HTTP, which the command and the runners use, speaks nothing else, and `git` falls back to it. Falcon's HTTP cache is off, because no answer of the server's may come from a cache.

Async, Falcon, and protocol-rack log through the `console` gem, which writes JSON to standard error. A refused handshake is logged as a warning with its backtrace, so a client of an older TLS, or a scanner of ports, would fill the server's log. `Https#start` sets the logger of the fiber it runs in, which every fiber it starts inherits, to one that writes only errors to the server's standard error, so an exception in a request's handler still reaches the log, and nothing outside the server's fibers changes.

Requiring `proof` loads none of this. `Proof::Server` loads each of its classes the first time something names it, and naming `Https` loads Falcon, Async, async-http, async-http-cache, async-utilization, console, the fiber-annotation, fiber-local, and fiber-storage gems, io-endpoint, io-event, io-stream, protocol-hpack, protocol-http, protocol-http1, protocol-http2, protocol-rack, and rack. That took 133 to 256 ms on an M1 Max, after 81 to 136 ms for `require "proof"`, once per start of the server. `test/server_load_test.rb` runs both in a new Ruby process, and fails when requiring Proof loads any of them, or when naming `Https` loads none. protocol-http 0.72.1 assigns a rescued error to a variable it never reads, and Ruby's `-w`, which the tests run under, warns of it, so `test/test_helper.rb` drops that one warning by its file and its text.

Falcon's gemspec also brings async-container, async-service, bake, localhost, samovar, and string-format, which the server doesn't load, and Fledge ships them all the same. Every gem it brings is Ruby, except two with C extensions, which Fledge compiles from source, as it does `sqlite3`:

- `io-event` 1.22.3, the fiber scheduler's event loop, ships only as source. On Linux its `extconf.rb` links liburing when liburing's headers are on the computer that builds it, and Fledge's documentation says it refuses a gem that links a library not every distribution has. So a Linux release is built where liburing's headers aren't installed, and io-event uses epoll, or with liburing listed in `fledge.yml` as a library of the distribution. On macOS it uses kqueue.
- `openssl` 4.0.2 is the version Ruby 4.1.0-preview1 bundles, and Falcon requires the gem. Fledge compiles a gem that links OpenSSL against the OpenSSL its runtime carries, the copy Ruby's `openssl` was built with.

`Gemfile.lock` keeps `aarch64-linux`, `arm64-darwin`, and `x86_64-linux` in its `PLATFORMS`. `bundle install` dropped all three when it added Falcon, and `bundle lock --add-platform` put them back.

Options weighed:

- Falcon's TLS setup, from an `https://` URL: it loads only RSA keys.
- HTTP/2 by ALPN, as Falcon offers by default: nothing that calls the server speaks it, and each follow is its own connection either way.
- The `localhost` gem's certificates, which Falcon offers for development: [Trust](trust.md#the-servers-key-and-certificate) says why the server makes its own.
- Async's `Async::HTTP::Server` with protocol-rack, without Falcon: the measurements in [The HTTP server](#the-http-server) were of Falcon, and Falcon adds only the middleware around the Rack application.

#### Requests

`Proof::Server::Requests` is the Rack application the server serves. It holds a table of paths, each with the answer to each method it takes, and the composition root builds it. A path the table doesn't have gets 404, and a method its path doesn't take gets 405 with the `allow` header, each with an `error` in JSON, so the command can tell a request the server lacks, as on a server of another version, from one that failed. Each answer in the table is an object with `call(env)`: it takes the request apart, calls its use case with the parts, and turns the result into JSON, so a use case sees no HTTP and a test calls it with no server. The composition root hands each use case its ports when it builds the answer.

`GET /version` is answered by `Proof::Server::VersionRequest` with `{"version":"0.0.0"}` in a build that isn't a release, the server's `Proof::VERSION`. It needs no token, because the command checks the version before it signs in, and it calls no use case, because it has no rule to check and no port to call.

Options weighed:

- Roda, Sinatra, or Hanami's router: each runs its routes in blocks that change `self`, which Steep can't check without hand-written types for the whole DSL, for a table that is a `Hash` lookup. When a path takes a parameter, such as a run's ID, the first of them to weigh is Roda, which has no dependency but Rack and comes from Sequel's maintainer.
- Protocol::HTTP's own middleware in place of Rack: `git http-backend`, which the server will serve, is a CGI program, and a Rack environment is the CGI environment it reads.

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

### Where the server keeps its state

On Linux and on macOS, the server keeps what it makes in one folder, `proof/server` in the data folder, and reads the pool file from `proof/pool.kdl` in the config folder, where a person edits it. The data folder is `$XDG_DATA_HOME` and the config folder is `$XDG_CONFIG_HOME`. When a variable is unset, empty, or not an absolute path, they are `~/.local/share` and `~/.config`, in the home of the account the server runs as. `Proof::Server::Paths` gives both paths for a home. The folder, and every folder above it that the server makes, can be opened by the account alone.

| Path in the folder | Holds |
| --- | --- |
| `key.pem` | The server's private key, which only the account can read |
| `certificate.pem` | The server's certificate for that key |
| `runs.db` | The store of runs, `Proof::Sqlite::Runs` |
| `repositories/` | One bare Git repository for each project |

The server's key, certificate, runs, and repositories are data a person would lose by losing the folder: every computer and runner that trusts the server knows it by its key, and the runs and repositories exist nowhere else. The [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/), which [clig.dev](https://clig.dev/#configuration) says to follow, puts "user-specific data files" in `$XDG_DATA_HOME`, by default `~/.local/share`. It keeps `$XDG_STATE_HOME`, by default `~/.local/state`, for state "that is not important or portable enough to the user that it should be stored in `$XDG_DATA_HOME`", such as logs, history, and recently used files, and `$XDG_CONFIG_HOME`, by default `~/.config`, for configuration, which the pool file is. [Caddy](https://caddyserver.com/docs/conventions), which makes its certificates and keys itself, as Proof's server does, keeps them in `~/.local/share/caddy` on Linux, in a folder its documentation says "must not be treated as a cache". The pool file's page gives `~/.config` on every system, and mise, which installs Proof's tools, keeps its data in `~/.local/share/mise` on macOS as on Linux, so Proof uses the XDG folders on macOS too. Proof's pages give the default paths, and say that the two variables move them.

`Proof::Server::Paths` finds the folders with `Etcetera::BaseStrategy::Xdg` from the [etcetera](https://rubygems.org/gems/etcetera) gem, which implements the specification's rules: it uses a variable that is an absolute path, and ignores one that is empty or relative. The maintainer chose the gem on the issue that asked for the variables, and [CONTRIBUTING.md](../../../CONTRIBUTING.md#writing-code) says to reuse a maintained gem before writing code of the same kind. The gem's `choose_base_strategy` and `choose_native_strategy` pick a strategy by system, and the native one gives `~/Library/Preferences` on macOS, so `Paths` names the XDG strategy, which gives the same folders on Linux and on macOS.

The gem is below 1.0, so the pin takes patch releases of 0.12 only, and a new minor release is checked before Proof takes it. The gem depends on `fiddle`, which it loads only for its Windows strategy, so the server, which doesn't run on Windows, never loads it. Requiring `proof` loads none of this: naming `Paths` loads etcetera.

Options weighed:

- `~/.local/state/proof`, where Syncthing keeps its keys and database from version 1.27: the specification keeps that folder for what isn't important enough for `~/.local/share`, and the key is what every computer and runner knows the server by.
- `~/.config/proof`, beside the pool file: the specification keeps that folder for configuration, and a tool that copies a person's configuration from computer to computer would copy the private key with it.
- `~/Library/Application Support/Proof` on macOS, as Caddy and Syncthing use: a second layout, where the pool file's page already gives `~/.config` on every system.
- `/var/lib/proof`: making it needs root, and the server runs as an ordinary account.
- `~/.proof`: a folder in the home beside the specification's folders, the habit the specification exists to replace.
- Writing the lookup in Proof: it is the specification's rules for two variables, and a few lines hold them. Those lines would be code written in place of a maintained library, which CONTRIBUTING.md allows only for a written reason, and the rules that an empty or a relative variable counts as unset are easy to leave out, so Proof would carry tests for rules that etcetera already tests. The cost of etcetera is one more gem, and `fiddle` beside it in `Gemfile.lock`, which Ruby 4.0 and later ship as a bundled gem and Fledge's runtimes include.
- The gem's native strategy, with `~/Library/Preferences` on macOS: a second layout, where the pool file's page already gives `~/.config` on every system.

### Use cases, validation, and composition

Use cases are plain Ruby objects. A refused rule raises a dedicated error class. The domain's constructors check inputs. The composition roots are plain Ruby that builds the objects and hands each its ports.

Options weighed:

- dry-operation: adds dry-monads and Zeitwerk, 63 ms to every start of the command, and its transaction support ties use cases to Sequel.
- dry-system: takes 61 ms to boot an empty container, for three composition roots.

#### The server process

`Proof::Server.serve` is the entry point of the server's process, which the service that `proof server setup` makes will start. It builds `Proof::Server::Service` and returns its exit status. The service traps `INT` and `TERM`, and either stops the server, so a service manager stops it with `TERM` and a person at a terminal with Ctrl-C. It returns 0 once the server has stopped, and 1, after the reason on standard error, when the server can't start. It puts back the handlers the two signals had before when it returns. While it serves, it turns off Ruby's warnings of experimental features, because the fiber scheduler reads and writes through `IO::Buffer` and Ruby warns once that `IO::Buffer` is experimental, and it puts the switch back when it returns, so code that called it keeps the warnings it had. A signal handler can't take a lock, so `Proof::Server::Stop` is a pipe: the handler writes a byte to it without waiting, and the server waits for the byte in a fiber, which yields.

`Proof::Server::Root` is the server's composition root. It reads the pool file once, before it listens, so it knows the port: the pool file's `port`, or 7443, the page's default, when there is no version without a mistake. It then finds or makes the server's identity, listens on that port on every address of the computer, IPv4 and IPv6, with Ruby's `Socket.tcp_server_sockets`, and builds `Proof::Server::Https` with the table of requests. A change to the port takes effect when the server starts again, after `proof server setup` runs again, as the pool file's page says. `Proof::Server::Fibers` starts the fiber scheduler, serves the HTTPS in it, checks the pool file every second in a second fiber, with a `sleep` that yields, and stops both when the stop is asked for.

What the server writes to standard error, after `proof:`, beyond what it writes about the pool file:

| When | Line |
| --- | --- |
| It listens | `proof: listening on port PORT, with the fingerprint sha256//...` |
| It has stopped | `proof: stopped.` |
| Its key or certificate can't be used | `proof: PATH ...`, with what to do, as [Trust](trust.md#the-servers-key-and-certificate) says |
| Its port is taken | `proof: the server can't listen on port PORT: REASON`, with the system's text for the error, such as `Address already in use` |
| A file it can't make or read | `proof: the server can't start: PATH: REASON`, with the system's text for the error, such as `Permission denied` |

Options weighed:

- Listening on `::` alone, which takes IPv4 too on Linux and macOS: on a computer with IPv6 turned off, the server couldn't listen at all. `Socket.tcp_server_sockets` makes one socket for each address family the computer has.
- Falcon's service, through async-service: it reads a Ruby file of configuration and forks worker processes, where the pool file is the server's configuration and one process holds the queue.
- Checking the pool file from a thread: every other wait in the server is a fiber's, and a thread would need a lock on the pool file in use.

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
