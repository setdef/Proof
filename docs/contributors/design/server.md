# The server

The server's process, as far as it is built, in `lib/proof/server/`: its entry point and composition root, its HTTPS, its table of requests, the pool file it watches, and the folders where it keeps its state. What the server does for the people who use Proof is in [How Proof works](../../how-proof-works.md#one-program-in-three-roles), and its key and certificate are in [Trust](trust.md#the-servers-key-and-certificate).

Requiring `proof` loads none of the server's gems. `Proof::Server` loads each of its classes the first time something names it, so the command, which never serves, starts on Ruby's standard library alone. Naming `Proof::Server::Https` loads Falcon, Async, async-http, async-http-cache, async-utilization, console, the fiber-annotation, fiber-local, and fiber-storage gems, io-endpoint, io-event, io-stream, protocol-hpack, protocol-http, protocol-http1, protocol-http2, protocol-rack, and rack. That took 133 to 256 ms on an M1 Max, after 81 to 136 ms for `require "proof"`, once per start of the server. `test/server_load_test.rb` runs both in a new Ruby process, and fails when requiring Proof loads any of them, or when naming `Https` loads none.

## The process and its composition root

`Proof::Server.serve` is the entry point of the server's process. It builds `Proof::Server::Service` and returns its exit status: 0 once the server has stopped, and 1, after the reason on standard error, when the server can't start. The service traps `INT` and `TERM`, and either stops the server, so a service manager stops it with `TERM` and a person at a terminal with Ctrl-C. It puts back the handlers the two signals had before when it returns.

A signal handler can't take a lock, so `Proof::Server::Stop` is a pipe: the handler writes a byte to it without waiting, and the server waits for the byte in a fiber, which yields.

While it serves, the service turns off Ruby's warnings of experimental features, because the fiber scheduler reads and writes through `IO::Buffer`, and Ruby warns once that `IO::Buffer` is experimental, which nobody who reads the server's log can act on. The switch is Ruby's for the whole process, so the service puts it back when it returns, and code that called it keeps the warnings it had.

`Proof::Server::Root` is the server's composition root: plain Ruby that builds the server's objects and hands each what it needs. It reads the pool file once, before it listens, so it knows the port. It then finds or makes the server's identity, listens on that port on every address of the computer, IPv4 and IPv6, with Ruby's `Socket.tcp_server_sockets`, and builds `Proof::Server::Https` with the table of requests. A change to the port takes effect when the server starts again, as the pool file's page says. `Proof::Server::Fibers` starts the fiber scheduler, serves the HTTPS in it, checks the pool file every second in a second fiber, with a `sleep` that yields, and stops both when the stop is asked for.

The server writes each line it has for a person to standard error, after `proof:`, where a service manager records them: that it listens, with the fingerprint, that it stopped, why it can't start, and what it read of the pool file.

Options weighed:

- Listening on `::` alone, which takes IPv4 too on Linux and macOS: on a computer with IPv6 turned off, the server couldn't listen at all. `Socket.tcp_server_sockets` makes one socket for each address family the computer has.
- Falcon's service, through async-service: it reads a Ruby file of configuration and forks worker processes, where the pool file is the server's configuration and one process holds the queue.
- Checking the pool file from a thread: every other wait in the server is a fiber's, and a thread would need a lock on the pool file in use.
- dry-system for the composition root: it takes 61 ms to boot an empty container.

## Falcon and fibers

The server is Falcon, which serves each connection on a fiber. Measured on Ruby 4.1.0-preview1, with 4 and with 40 long-lived streams open, Falcon answered a new request in 3 ms and 2 ms.

A handler that blocks without yielding to the fiber scheduler stalls every request. Every wait in the server, on a socket, a subprocess, or a lock, has to yield.

Options weighed:

- Puma 8.1.3 with 4 threads, Iodine, and Agoo: each answered nothing with 4 streams open.
- WEBrick: it passed the same measurement, but gives each connection a thread with no limit, and has a history of request-smuggling fixes.
- Async's `Async::HTTP::Server` with protocol-rack, without Falcon: the measurements were of Falcon, and Falcon adds only the middleware around the Rack application.

## HTTPS

`Proof::Server::Https` serves a Rack application with `Falcon::Server`, over sockets that are already listening, wrapped in io-endpoint's `BoundEndpoint` and `SSLEndpoint`. Falcon's TLS setup isn't used: it loads only RSA keys, and the server's key is EC P-256. `Https.context` makes the `OpenSSL::SSL::SSLContext`, with TLS 1.3 as both its least and its most version, and the server's identity as its certificate and key, so a client that offers only TLS 1.2 is refused in the handshake, before any request. Each connection speaks HTTP/1.1, with no ALPN: Ruby's Net::HTTP speaks nothing else, and `git` falls back to it. Falcon's HTTP cache is off, because no answer of the server's may come from a cache.

Async, Falcon, and protocol-rack log through the `console` gem, which writes JSON to standard error. A refused handshake is logged as a warning with its backtrace, so a client of an older TLS, or a scanner of ports, would fill the server's log. `Https#start` sets the logger of the fiber it runs in, which every fiber it starts inherits, to one that writes only errors to the server's standard error, so an exception in a request's handler still reaches the log, and nothing outside the server's fibers changes.

Options weighed:

- Falcon's TLS setup, from an `https://` URL: it loads only RSA keys.
- HTTP/2 by ALPN, as Falcon offers by default: Ruby's Net::HTTP and `git` speak HTTP/1.1.
- The `localhost` gem's certificates, which Falcon offers for development: [Trust](trust.md#the-servers-key-and-certificate) says why the server makes its own.

## Falcon's version and its gems

`proof.gemspec` lists `falcon` at `~> 0.57.0`, and `Gemfile.lock` locks 0.57.0. Falcon is below 1.0, and its API changes between minor releases: 0.57.0 marks `Falcon::Server.middleware` deprecated in favor of `rack_middleware`. The pin allows patch releases of 0.57 only, and a new minor release is checked before Proof takes it.

Falcon's gemspec also brings async-container, async-service, bake, localhost, samovar, and string-format, which the server doesn't load. Every gem it brings is Ruby, except two with C extensions: `io-event` 1.22.3, the fiber scheduler's event loop, which ships only as source, and `openssl` 4.0.2, the version Ruby 4.1.0-preview1 bundles, which Falcon requires.

Two traps:

- `bundle install` dropped `aarch64-linux`, `arm64-darwin`, and `x86_64-linux` from the `PLATFORMS` of `Gemfile.lock` when it added Falcon, and `bundle lock --add-platform` put them back. Check the three are there after a change to the bundle.
- protocol-http 0.72.1 assigns a rescued error to a variable it never reads, and Ruby's `-w`, which the tests run under, warns of it, so `test/test_helper.rb` drops that one warning by its file and its text.

## The table of requests

`Proof::Server::Requests` is the Rack application the server serves. It holds a table of paths, each with the answer to each method it takes, and the composition root builds it. A path the table doesn't have gets 404, and a method its path doesn't take gets 405 with the `allow` header, each with an `error` in JSON, so a client can tell a request the server lacks, as on a server of another version, from one that failed. Each answer in the table is an object with `call(env)`, so a test calls one with no server.

`GET /version` is answered by `Proof::Server::VersionRequest` with the server's `Proof::VERSION`, which is `0.0.0` in a build that isn't a release. It needs no token, because the command checks the version before it signs in.

Options weighed:

- Roda, Sinatra, or Hanami's router: each runs its routes in blocks that change `self`, which Steep can't check without hand-written types for the whole DSL, for a table that is a `Hash` lookup. When a path takes a parameter, such as a run's ID, the first of them to weigh is Roda, which has no dependency but Rack and comes from Sequel's maintainer.
- Protocol::HTTP's middleware in place of Rack: `git http-backend` is a CGI program, and a Rack environment is the CGI environment it reads.

## The pool file it watches

`Proof::Server::CurrentPoolFile` holds the pool file the server uses and the mistake that `proof status` shows. It reads each text whole with `Proof::PoolFileReader`, which builds every value before it returns any, so a text with a mistake on any line leaves the last version that had none in use, and becomes the mistake, with its path and line. A text with no mistake becomes the pool file and clears the mistake. Before the first text with no mistake there is no pool file, so a server that starts with a mistake runs no runs. A file the server can't read, such as one that isn't there, is a mistake with no line, and the last good version stays in use. The port is the pool file's, or 7443, the page's default, when no version has been read without a mistake ([#130](https://github.com/setdef/Proof/issues/130)). How the reader reads the file is in [Pool and project files](pool-and-project-files.md).

`Proof::Server::PoolFileWatch` reads the file on each check, which the server makes when it starts and every second after, and gives the text to `CurrentPoolFile` when it differs from the last text it read, so an edit takes effect for the next run without a restart. It compares the text, not the file's time or size, so an edit within one tick of the file system's clock, a copy that keeps the old time, and an edit that keeps the size are all read. For each text it reads, it writes what it made of it to standard error.

Options weighed:

- Notices of a change from the operating system, through the `listen` gem: it loads `rb-inotify` on Linux or `rb-fsevent` on macOS, with `ffi`, a gem with a native extension, and runs extra threads, for one file of a few kilobytes.
- Comparing the file's modification time: two saves within one tick of the clock, or a copy that keeps the old time, would go unread.
- Reading the file again on `SIGHUP`, as nginx and sshd do: the pool file's page says the server reads the file whenever it changes, with nothing for a person to send.
- Reading the file only before each placement: a mistake would show only when a run arrives, and a lower share would place nothing until something else asked for a placement.

## Where the server keeps its state

On Linux and on macOS, the server keeps what it makes in one folder, `proof/server` in the data folder, and reads the pool file from `proof/pool.kdl` in the config folder, where a person edits it. The data folder is `$XDG_DATA_HOME` and the config folder is `$XDG_CONFIG_HOME`. When a variable is unset, empty, or not an absolute path, they are `~/.local/share` and `~/.config`, in the home of the account the server runs as. `Proof::Server::Paths` gives both paths for a home. The folder, and every folder above it that the server makes, can be opened by the account alone, with mode 0700, as the XDG Base Directory Specification says to create a missing folder.

The server's key and certificate are data a person would lose by losing the folder, because every computer and runner that trusts the server knows it by its key. The [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/), which [clig.dev](https://clig.dev/#configuration) says to follow, puts "user-specific data files" in `$XDG_DATA_HOME`, by default `~/.local/share`. It keeps `$XDG_STATE_HOME`, by default `~/.local/state`, for state "that is not important or portable enough to the user that it should be stored in `$XDG_DATA_HOME`", such as logs, history, and recently used files, and `$XDG_CONFIG_HOME`, by default `~/.config`, for configuration, which the pool file is. [Caddy](https://caddyserver.com/docs/conventions), which makes its certificates and keys itself, as Proof's server does, keeps them in `~/.local/share/caddy` on Linux, in a folder its documentation says "must not be treated as a cache". The pool file's page gives `~/.config` on every system, and mise, which installs Proof's tools, keeps its data in `~/.local/share/mise` on macOS as on Linux, so Proof uses the XDG folders on macOS too. Proof's pages give the default paths, and say that the two variables move them.

`Proof::Server::Paths` finds the folders with `Etcetera::BaseStrategy::Xdg` from the [etcetera](https://rubygems.org/gems/etcetera) gem, which implements the specification's rules: it uses a variable that is an absolute path, and ignores one that is empty or relative. The maintainer chose the gem on the issue that asked for the variables, and [CONTRIBUTING.md](../../../CONTRIBUTING.md#writing-code) says to reuse a maintained gem before writing code of the same kind. The gem's `choose_base_strategy` and `choose_native_strategy` pick a strategy by system, and the native one gives `~/Library/Preferences` on macOS, so `Paths` names the XDG strategy, which gives the same folders on Linux and on macOS.

The gem is below 1.0, so the pin allows patch releases of 0.12 only, and a new minor release is checked before Proof takes it. The gem depends on `fiddle`, which it loads only for its Windows strategy, so the server, which doesn't run on Windows, never loads it. Requiring `proof` loads none of this: naming `Paths` loads etcetera.

Options weighed:

- `~/.local/state/proof`, where Syncthing keeps its keys and database from version 1.27: the specification keeps that folder for what isn't important enough for `~/.local/share`, and the key is what every computer and runner knows the server by.
- `~/.config/proof`, beside the pool file: the specification keeps that folder for configuration, and a tool that copies a person's configuration from computer to computer would copy the private key with it.
- `~/Library/Application Support/Proof` on macOS, as Caddy and Syncthing use: a second layout, where the pool file's page already gives `~/.config` on every system.
- `/var/lib/proof`: making it needs root, and the server runs as an ordinary account.
- `~/.proof`: a folder in the home beside the specification's folders, the habit the specification exists to replace.
- Writing the lookup in Proof: it is the specification's rules for two variables, and a few lines hold them. Those lines would be code written in place of a maintained library, which CONTRIBUTING.md allows only for a written reason, and the rules that an empty or a relative variable counts as unset are easy to leave out, so Proof would carry tests for rules that etcetera already tests. The cost of etcetera is one more gem, and `fiddle` beside it in `Gemfile.lock`, which Ruby 4.0 and later ship as a bundled gem.
- The gem's native strategy, with `~/Library/Preferences` on macOS: a second layout, where the pool file's page already gives `~/.config` on every system.
