# The store of runs on SQLite

`Proof::Sqlite::Runs`, in `lib/proof/sqlite/`, is the store of runs in one SQLite file. It is an adapter of the port `Proof::_Runs`, and passes the contract every store passes, both in [Runs](runs.md). Its path is the caller's, and a file that isn't there is made.

## Why ROM over SQLite

The store is ROM, with `rom` and `rom-sql` over Sequel and the `sqlite3` gem. Sequel's `fiber_concurrency` extension and a busy handler that sleeps in Ruby make a write waiting on a lock let other fibers run. SQLite refuses a second placement row for a run, by a unique index, which ROM raises as `ROM::SQL::UniqueConstraintError`.

Measured with 4 processes of 20 fibers each choosing runners under contention, 5 runs each:

| Driver | Result |
| --- | --- |
| ROM over `sqlite3`, with `fiber_concurrency` | Every run placed once and no host's resources offered twice, in every run, with a fiber yielding inside each transaction and without |
| ROM over `sqlite3`, without `fiber_concurrency` | Runs placed twice, in every run |
| Sequel over `sqlite3`, used directly | Every run placed once, no host's resources twice |
| Sequel over `extralite` | Every run placed once, no host's resources twice, no errors |
| `sqlite3` used directly | Runs assigned twice, hosts oversubscribed |
| `extralite` used directly | Lock errors raised |

The risk is `rom-sql`'s release cadence: its last release was in January 2025, though its repository has had commits since. The adapter sits behind the domain's port, so replacing ROM touches one folder.

ROM, Sequel, and SQLite load the first time something names `Proof::Sqlite`'s classes, so `require "proof"` loads none of them, and a command that opens no store starts on Ruby's standard library alone. `test/proof_load_test.rb` checks both in a new Ruby process.

Options weighed:

- Sequel used directly: it met every requirement measured, as ROM did. ROM was chosen by preference.
- `extralite` as the driver: it fails at once on a lock unless given a progress handler, and the progress handler then holds the GVL for every query.

## One row for each fact

The file has one table, `facts`, made by a ROM migration in `lib/proof/sqlite/migrations/`, with one row for each fact of each run. A run is its rows in order, and a read rebuilds `Proof::Run` from them, as the in-memory store does, so a row that is not a fact, or a list that breaks a rule, fails to load.

Most members of a fact have a column apiece, empty in the row of a fact that lacks them. The operating systems and the labels of the fact that queues a run are JSON text, each a sorted list of names, and a row rebuilds the domain's values from them. A fact's time is two integers, whole seconds since 1970 and the nanoseconds past them, so it comes back equal, in UTC, to the nanosecond, whatever the zone or the year: a `Time` has no exact form in a column that ROM reads back, and SQLite has no type for a time.

Each member's stored form is one module in `lib/proof/sqlite/columns/`, and `Proof::Sqlite::Columns` holds the table from each member to its form, as Fowler's Metadata Mapping describes. A form has two methods, one that gives the member's value as columns and one that reads it back from a row, so how a member is stored is written once, and a change to one direction can't miss the other. The fact's time goes through the table like every other member, and a member the table lacks is a column named for it. `Proof::Sqlite::FactRows` finds the class of fact by its `kind`, and asks the table about each member of it, in both directions.

Every class of fact in `Proof::Run` is found by reflection, and a test fails when the domain has a fact with no sample in the tests, so a new fact can't go unstored without a failing test.

A read rebuilds every run it needs, so the cost of listing the queue, and of the runs that hold resources, grows with the number of facts stored.

Options weighed:

- A JSON column for every fact's members: the queue position needs a column for its unique index, so a fact would have two ways of being stored, and a query couldn't use the other members as columns.
- A table of runs next to the facts: the run's ID and queue position are already on its first fact, and a second table would have to agree with it.
- Time as ISO 8601 text: it reads in a SQLite shell, and it needs `Time.iso8601` and a format that keeps nine digits of the second, where two integers need neither.
- Two modules, one that writes a fact by the type of each value and one that reads it by the name of each member: a member's two directions would sit in two files that are organized two ways, so a change to how a member is stored could miss one of them, and the reader would exist only to keep the writer short enough for the quality gate.

## A write adds a fact at the version read

A write reads the run outside any transaction, and refuses each write the contract has an error for before it inserts anything: an unknown run, a second placement, a version the run doesn't have, a fact that breaks a rule. Then it inserts the row for the next version, in one transaction, so a write that fails part way leaves nothing.

Three unique indexes are the store's last guard against a writer that read before another wrote. By one on the run's ID and the fact's version, SQLite refuses a second fact at one version of a run, and so a second run with one ID. By one on the run's ID among placements, it refuses a second placement at any version. By one on the queue position among the facts that queue a run, it refuses a second run at one position. When SQLite refuses a row, the store reads what the winner stored and raises the contract's error for it. It reads the rows, not SQLite's message, because the message's text is SQLite's to change. The errors a write raises are chosen in one place, before an insert and after one that lost a race alike.

The indexes have a trap. The contract's two-thread tests run on a store that pauses after each read, so both threads read before either writes, and SQLite's indexes refuse the second write. But the two-thread placement test passes with the version index alone and with the placement index alone, because each refuses the second placement there, so it can't show that either index holds without the other. The schema's tests, in `test/sqlite_runs_file_test.rb`, and the tests of a writer that gets in between a read and a write through a second connection, in `test/sqlite_runs_races_test.rb`, show that each index holds alone, so they can't be dropped as covered by the two-thread tests.

Options weighed:

- Reading the run inside the write's transaction, with `BEGIN IMMEDIATE`: it is correct too, and it needs no mapping of a lost race to an error, because no writer can get in between the read and the insert. It makes every append take the file's write lock before it reads, where now only the insert takes it, and it leaves the indexes with no race to refuse, so the tests of a writer that got in between couldn't show that they hold.
- Choosing the error for a lost race where the rows are inserted, beside the checks before an insert: the errors of a write would be in two places.

## Fibers and locks

Opening a store loads Sequel's `fiber_concurrency` extension, which makes a fiber, not a thread, the holder of a connection. It is a switch for the whole process. Without it, two fibers of one thread share a connection and a transaction, and a fiber sees another's write before it commits; a test shows that without a fiber scheduler.

A connection waits for the file's lock with the `sqlite3` gem's `busy_handler_timeout=`, which sleeps in Ruby between tries, so a thread or fiber that waits for the lock lets the others run. The gem's `busy_timeout=` sleeps in C and holds every other thread. A test holds the write lock in one thread and counts the ticks of another while a third writes.

The file is in write-ahead mode, which each connection sets when it opens, so a read doesn't wait for a write. A file on a network share can't have it.

The errors of a write that waits too long, and of a fiber that waits too long for a connection, are the storage gems' and not the port's. The size of the pool of connections is Sequel's default, and the time a write waits for the lock is Proof's choice. Both wait on how the server uses the store ([#60](https://github.com/setdef/Proof/issues/60)).

In a separate bundle, with Async 2.46.0 and the same gems, two fibers placing one run and two fibers adding runs at one queue position, 20 trials each, and 20 fibers for 10 trials, stored one placement and one run in every trial, with Sequel's `fiber_concurrency` and without it. The gate's bundle has no fiber scheduler. The store is correct without the extension because a write is one insert and SQLite refuses the second by the indexes; the extension is what keeps a fiber from reading another's uncommitted rows.

## Opening a new file from several processes

The migrations run inside a transaction that takes the file's write lock first. Without the lock, processes that opened a new file at the same moment each found it unmigrated: over 6 processes, some failed with `table facts already exists`, some with `index facts_one_fact_per_version already exists`, and one left two rows in Sequel's migrator table, which every later open then refused with `More than 1 row in migrator table`. With the lock, the second process waits, then finds nothing to run.

SQLite also refuses a connection that asks for write-ahead mode while another connection is changing the mode, without calling the busy handler, so a connection asks again a bounded number of times.

`test/sqlite_runs_processes_test.rb` opens one new file from 6 new processes at once, 3 times over, and fails when any of them fails. Threads can't show it, because Ruby's lock keeps them from overlapping in the setup.

## SQLite on each platform

`sqlite3` 2.10.2 ships a precompiled gem for `arm64-darwin`, `aarch64-linux`, and `x86_64-linux`, in gnu and musl forms for the two Linux ones. Each requires Ruby below 4.1.dev and holds a build for Ruby 3.2 to 4.0, so none loads on Ruby 4.1.0-preview1, and Bundler installs the source gem, which compiles SQLite 3.54.1 from the tarball inside the gem with `mini_portile2` and needs a C compiler. `Gemfile.lock` keeps `aarch64-linux`, `arm64-darwin`, and `x86_64-linux` in its `PLATFORMS`, and locks the source gem.
