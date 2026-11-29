# Placement

Placing a run on a runner, in `gems/proof-domain`: the domain service `Proof::Placement`, the port for the hosts it reads, and why it chooses as it does. What placement must do for the people who use Proof is in [How Proof works](../../how-proof-works.md#how-the-server-places-a-run), and the run it writes to is in [Runs](runs.md). The words, such as **place**, **capacity**, **share**, and **shortfall**, are [the glossary's](../../glossary.md).

## Placing a run

Choosing a run's runner is a domain service. It checks the rules that span runs and hosts: a host's resources counted once across its runners, arrival order, labels, and the share. It then writes one fact to one run. Two things keep the decision safe:

- The store itself refuses a second placement fact for a run, whatever version the writer read ([Runs](runs.md#the-store-of-runs)).
- A host's resources in use are computed from its runs, and never stored on the host, so there is no second copy to disagree with the runs.

Options weighed:

- A consistency boundary per host that holds its resources: one placement would write to the host and to the run, so no single boundary would cover it.
- One consistency boundary for the whole queue: every write to any run would wait on its lock.

## Its ports

`Proof::Placement` takes the store of runs, the hosts, and the server's clock by keyword, as every domain service takes its ports. The port `Proof::_Hosts` gives every host of the pool as a `Proof::Host` value, with its runners, its share, and whether a person is active there, so placement decides from what the hosts are now and reads no file and no runner itself. Its tests build hosts as values.

## What is free on a host

A host's capacity is the most any of its runners reports, of each resource, because a runner in a virtual machine, such as WSL, never has more than its host. A run can have what is free on the host, after every run the host holds on any of its runners and after the share, and no more than what is free on the runner it goes to. The host keeps the memory of its share always, and its CPUs while a person is active, as [How Proof gives way to a person](../../how-proof-works.md#how-proof-gives-way-to-a-person) says.

A run counts against a host only while the runner it was placed on is one of the host's, so revoking a runner releases what its runs held.

`Proof::Host` is what the pool says a host is: its runners, its share, and whether a person is active. It answers what depends on those alone: its capacity, what a runner could ever have on it, and what it keeps for a person. What the runs leave free depends on the runs too, so it is the private module `Room`'s, which takes a host and the runs that hold resources and counts them each time it is asked. `Room` holds the rule above that nothing stored on a host counts its runs, and `Proof::Host` holds no run.

Options weighed:

- A runner's capacity without the runs already on it: two runs that each fit WSL could go to it together and need more memory than it has.
- A capacity for each host from a separate source: nothing reports one, and the most any runner reports is the host's.
- What is free as methods of `Proof::Host`: the value of a host would take runs as arguments, so a value of the pool would know the shape of a run, and the one rule that keeps the runs as the only count would sit in the class that must not hold them.

## Choosing the next run and its runner

`place_next` places one run per call, so one decision is one write. It takes the queued runs earliest first, and places the first that fits now. A run that fits nowhere doesn't hold up the runs behind it, and a queued run whose cancel was asked for is never placed, because it ends `canceled` with no runner. Of the runners that fit, the emptiest takes the run: the most memory free, then the most CPUs free. A tie goes to the first runner by name, then the first host by name, so the choice is the same whatever order the hosts come in.

The choice is the private module `RunnerChoice`, a domain service apart from `Placement`, which takes the queued runs, the hosts, and the runs that hold resources, and holds no state. `Placement` takes the ports and writes the placement, which with the choice is what the glossary calls to place.

Options weighed:

- Placing every run that fits in one call: a failure part way through would leave some runs placed and others not.
- The first runner that fits, by name: it fills one host before the next has any run, so a host someone uses fills while others have room.

## Why a run waits

`wait_reasons` gives each queued run that fits nowhere its nearest reason, from what stops it on each runner of its operating systems: runs holding the host, a person active there, no connected runner that could ever take it, or no runner with its labels. A run whose operating systems have no runner waits for one to connect, because hosts come back.

No reason says that a host needs someone to sign in, because nothing a runner reports says so ([#55](https://github.com/setdef/Proof/issues/55)).

The private module `WaitCheck` gives a verdict for each runner of a run's operating systems: `:fits`, or the reason the run doesn't fit there. `wait_reasons` takes the nearest reason from the verdicts of every runner, and choosing a runner takes the runners whose verdict is `:fits`. The rule for whether a run fits a runner now is written once, so a run that waits for a reason is never one that a runner could take.

Options weighed:

- A test of fit in `RunnerChoice` beside the verdicts: the two would be copies of one rule, and a change to one, such as to how the share counts, would make `proof status` and `place_next` disagree.

## A run no host could ever take

`check` takes the fact that would queue a run, before it is stored, and raises `Proof::RunFitsNoHostError` when runners take the run's operating system and labels but none could ever have its CPUs and memory free: its host's capacity less the memory of the share, within the runner's capacity. The message has the name of the host whose worst shortfall is the smallest, and lists every resource that host lacks. A run with no runner of its operating system, or no runner with its labels, waits instead, because a runner can still connect.

The comparison has a trap. A shortfall is the part of a requested resource that a host could never have free, and the glossary picks the host whose worst shortfall is the smallest. The code compares the part a host could have, `Proof::Shortfall#fraction`, so the host whose smallest part is the largest wins. The two say the same thing, and a change to one side without the other picks the host that fits the least.

The choice of that host is the private module `ClosestHost`, a domain service apart from `Placement`, as `RunnerChoice` is: `Placement` takes the ports and raises the error.
