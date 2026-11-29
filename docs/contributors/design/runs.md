# Runs

A run in Proof's domain, in `gems/proof-domain`: the run as a consistency boundary, the facts it is made of, the port for the store of runs, the contract every store passes, and the store in memory. The store on SQLite is in [The store of runs on SQLite](sqlite-runs.md), and choosing a run's runner is in [Placement](placement.md). The states a run passes through, and what each ending needs, are in [the glossary](../../glossary.md#run-states) and [How Proof works](../../how-proof-works.md#how-a-run-ends).

## A run as a consistency boundary

A run is stored as an append-only list of facts, each with the time on the server's clock. `Proof::Run` is built from its ID and its facts, and compared by its ID. The run's constructor checks every rule about a run, including when the run is rebuilt from storage, so a rule broken anywhere in the list is found, not only at its end. A record changed behind Proof's back therefore fails to load, instead of reporting a pass. The list also shows afterwards how a run reached `succeeded`.

Each fact is a separate value under `Proof::Run`. Each final state is a fact of a separate class, such as `Succeeded` or `Lost`, and a final state is allowed only after the facts it needs. The rules of their order are the run's, in `gems/proof-domain/lib/proof/run/rules.rb`, and the tests of `Proof::Run` hold each.

Two of those rules are easy to get wrong:

- **`canceled` needs no placement,** because the glossary's `canceled` covers a run that is still `queued` and ends with no runner. Such a run holds nothing, and placement never places it.
- **`lost` can be followed by one fact,** that the run's processes ended. Until then the run still holds its host's CPUs and memory, so a host never runs more than it has. A run holds its host's CPUs and memory while it is `running`, and while it is `lost` until its processes end.

Options weighed:

- A record of plain fields with a version number: it meets every requirement in [What the server keeps of a run](../../how-proof-works.md#what-the-server-keeps-of-a-run), but it can't show afterwards how a run reached `succeeded`, and nothing in it fails when a field is edited by hand.
- One fact for every final state, with the state as a field: every rule about an ending would test the field, where with a class per state each rule checks for its class.
- The run's settings from the project file, `Proof::RunSettings`, in the fact that queues the run: they give every setting as optional, so placement would test for an OS that can't be missing, and they hold each task's command, which placement never reads. The fact holds the operating systems, labels, and resources alone.
- An exit status alone, with a signal written as 128 plus its number: a command that exits with 137 and one killed by signal 9 would be one fact.
- A second cancel fact for a second `TERM`: it records nothing new, and records are bounded per run.

## The store of runs

The store of runs is the port `Proof::_Runs`, an RBS interface. Its doc comments are its contract. Three rules of that contract make a run a consistency boundary:

- **It adds a fact only at the version the caller read,** the run's number of facts. Two writers that read one version can't both add a fact after it, so neither decides from a run the other has changed.
- **It refuses a second placement whatever the version,** so a run is never placed twice, even by writers that read different versions.
- **It rebuilds each run from its facts on every read,** so the run's constructor checks every stored fact each time.

Options weighed:

- A store that took Ruby objects instead of facts: nothing would rebuild a run on reading, so a record changed behind Proof's back would load.

## The contract every store passes

`Proof::Testing::RunsContract` is the Minitest module every store's tests include. Beside the rules of the port, it has two tests that run two threads at once, and one that reopens the store over the same storage, as a server that restarts would.

The two tests of threads have a trap. One thread's call usually ends before the other's starts, so a store passes them even with no lock. A store's test can define `build_runs_pausing_after_reads`, which the two tests call in place of `build_runs`: it builds a store that sleeps after each read, so the other thread's call comes between a call's read and its write, and a store with no lock fails them. Define it for every store.

## The store in memory

`Proof::InMemory::Runs` keeps the facts in a `Hash` behind a mutex, and passes the contract. It is the store the domain's tests use, and its pausing store is a `Hash` that sleeps after each lookup.
