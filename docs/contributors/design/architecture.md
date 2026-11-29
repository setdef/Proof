# Architecture

How Proof's code is laid out, which way its dependencies point, and where to read the design of each part. What Proof must do is in the user documentation, such as [How Proof works](../../how-proof-works.md), and the decisions the structure rests on are in [the decision records](../decisions/README.md). The words are [the glossary's](../../glossary.md).

## The layers

```text
gems/proof-domain/   the domain: values, domain services, ports, the store of runs in memory, contract modules
gems/usage-rb/       a gem apart: reading a command line by a usage spec
lib/proof/           everything that touches the outside: the adapters, the file readers, the command line, the server
sig/                 the signatures and doc comments of lib/proof, as each gem's sig/ holds its own
tasks/               the gate's code
```

Dependencies point inward. `lib/proof` depends on the domain gem and on usage-rb, and neither gem depends on `lib/proof` or on the other.

## One model for the command, the server, and the runner

Proof has one bounded context. The domain gem holds the ideas every role uses, such as runs, tasks, resources, labels, and the run states. The command, the server, and the runner always run one version and share one glossary, so the domain's words mean the same in each.

Options weighed:

- Three separate models, translated at the protocol: nothing would differ between them to translate. Every translation would be code that can drift, with nothing gained.

## The domain gem and the code around it

The domain lives in a gem in this repository, `gems/proof-domain`. It has no runtime dependencies, only Ruby's standard library, and a test fails if the gem loads anything outside itself. Ruby's default gems are part of its standard library, so the test counts one at the version Ruby ships as standard wherever a bundle installed it: Falcon requires the `openssl` gem, and `Gemfile.lock` locks 4.0.2, the version Ruby 4.1.0-preview1 ships, which Bundler installs in the bundle.

A domain service receives its ports by keyword. A port is an RBS interface and nothing more, so an adapter is any object that answers its methods. A port that stores something has a store in memory and a Minitest contract module that every store passes, as [Runs](runs.md#the-contract-every-store-passes) describes for the store of runs.

Everything that touches the outside lives in `lib/proof`, and depends on the domain gem, never the reverse: the store of runs on SQLite, the project as Git, the readers of the pool file and the project file, the runner's key, the command line, and the server.

Options weighed:

- Folders in one gem: no boundary a test can hold, so a dependency in the wrong direction goes unnoticed until someone reads the diff.
- A gem per role: the domain is used by all three, and the roles never ship apart.

## Loading only what a role uses

`require "proof"` loads nothing beyond Ruby's standard library and the two gems under `gems/`, so the command starts without loading a gem it doesn't use. The code that needs a heavy gem loads it the first time something names it, or the first time it parses: the readers' KDL code loads `kdl`, `Proof::Sqlite` loads ROM, Sequel, and SQLite, and `Proof::Server` loads Falcon and etcetera. `test/proof_load_test.rb` and `test/server_load_test.rb` check each in a new Ruby process.

## Composition roots

A composition root is plain Ruby that builds the objects of one role and hands each the ports it needs. The server's is `Proof::Server::Root`, in [The server](server.md#the-process-and-its-composition-root). No composition root of the command or of the runner is built.

## The design documents

- [Domain values](domain-values.md): names, sizes, durations, labels, the settings of a run and of a host, the domain's pool file and project file, run IDs, and the lists in messages.
- [Runs](runs.md): the run as a consistency boundary, its facts, the port for the store of runs, its contract, and the store in memory.
- [Placement](placement.md): how the server chooses a run's runner, and the port for the hosts it reads.
- [The store of runs on SQLite](sqlite-runs.md): the store of runs in one SQLite file, its schema, and its locks.
- [Trust](trust.md): one-time codes, slow tags, the runner's key and the token encrypted to it, and the server's key and certificate.
- [Pool and project files](pool-and-project-files.md): the readers of the two KDL files, and the kdl gem's traps.
- [Git](git.md): running Git, the project as Git, and the working-tree commit.
- [The command line](command-line.md): how `proof` reads its command line into a command, help, its version, or a mistake.
- [usage-rb](usage-rb.md): the gem that reads a command line by a usage spec.
- [The server](server.md): the server's process and composition root, its HTTPS, its requests, the pool file it watches, and where it keeps its state.
- [Tooling](tooling.md): the gate's code in `tasks/`, and how the gate uses its tools.
