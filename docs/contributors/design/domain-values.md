# Domain values

The values of Proof's domain, and the services that hold no state, in `gems/proof-domain`: names, sizes, durations, labels, the settings of a run and of a host, the domain's pool file and project file, run IDs, and the lists in messages. The command, the server, and the readers of Proof's files all build these values, so each rule about one of them is written once, in the value's class. Where these values sit among Proof's other parts is in [the architecture](architecture.md). The words are [the glossary's](../../glossary.md).

## A value that breaks a rule can't exist

Each value is a class made with `Data.define`, and its constructor checks every rule of the value. A value that breaks one raises a subclass of `Proof::Error` named for the value, such as `Proof::InvalidSizeError`, so code that holds a `Proof::Size` or a `Proof::Label` never checks it again, and a test of a rule is a test of one constructor.

A value that people write as text, such as a size, a duration, a run ID, or a path, has a private module for its written form beside it, such as `SizeText` beside `Proof::Size`. The form is then read in one place, and the value holds only what it is. The method that reads the form, such as `Proof::Size.read`, takes the name of the setting it reads, such as `budget`, so the message says which setting has the mistake: a budget written wrong isn't "memory", which is what a task's request would call it.

Two kinds of constructor take two kinds of input. A constructor or reader that the file readers call with whatever a KDL node holds, such as `Proof::Port.new`, `Proof::OS.new`, and `Proof::TimeLimit.read`, declares `Object?` in its signature and checks the type itself, so a caller with a value of the wrong type is caught by the constructor's check and its tests. Every other constructor, such as `Proof::Size.new` and `Proof::Limits.new`, declares the types its callers pass, so Steep checks those callers.

A value checks its members against a table of messages and rules, with the private module `MemberCheck`, which also holds the checks that a member is a whole number or a flag. It is a module because many values share it, and values made with `Data.define` can't share a superclass.

Options weighed:

- dry-validation: it loads dry-types into the domain through dry-schema, and the domain gem depends on nothing but Ruby's standard library.

## Names

`Proof::Name` holds the rule for the name of a host, a runner, a repository, a branch, or a task: text with at least one character that isn't white space. It holds the rule for comparing names too: names of hosts, runners, and repositories that differ only in case are one name. Every value that holds a name, and both file readers, ask it, so no second place writes either rule. A label is not a name: `Proof::Label` has a separate rule, because a label has to match what a runner offers.

Two private modules hold the rules that span a pool file's entries. `RepeatedEntries` refuses a second host or repository with an earlier one's name, because each has one entry. `SharedRunners` refuses a runner that two hosts list, because a runner is one operating system on one host. No entry can check either, because either rule compares one entry with the others, so they are apart from the checks of each entry's members. Both find the repeat with `Proof::Name.repeated`, which gives the earlier name of the first two that `Proof::Name.same?` finds the same, as its entry wrote it, so the comparison is written once. The domain's `Proof::PoolFile` asks both, in this order: a second host, a runner on two hosts, then a second repository. It refuses each with no line, because a value holds nothing about the file it came from. The reader of the pool file refuses them first, at the line of the entry, as [Pool and project files](pool-and-project-files.md#names-shared-between-entries) describes.

Options weighed:

- One module for the rules of names between entries: it held two rules with different reasons and messages, and someone reading one had to read past the other. The reader of the pool file keeps them apart for the same reasons.
- Each rule searching its names for a repeat: two copies of the search, and two tests of the comparison.
- The rules as private methods of `Proof::PoolFile`: the value of a file would hold the rules of its entries' names beside its own members' checks, and each rule could not be read or tested apart from the file.

## Settings and where each comes from

A run's settings come from four sources, and a host's from three, in the order [the glossary](../../glossary.md#setting) gives. `Proof::TaskSettings` and `Proof::HostSettings` each hold what one source gives, with `nil` for a setting the source says nothing about, so the first source that has a setting can be found. A `0` there would look like a value.

`Proof::SettingsResolver` holds the order of the sources for a run, and how the settings of several tasks combine into one run's. It gives a `Proof::RunSettings`, in which every setting is filled in, so no code that reads one asks which source a value came from. `Proof::HostEntry#resolved` does the same for a host, and gives a `Proof::ResolvedHost`. `Proof::BuiltInDefaults` and `Proof::BuiltInHostDefaults` are the last source of each.

`Proof::PoolFile` and `Proof::ProjectFile` are what the two files hold, as values, with the rules that span their entries: one entry for each task's name, and the pool file's rules of names. They hold no KDL and no line: the readers in `lib/proof` read the KDL and name the line.

## Run IDs and Crockford's Base32

`Proof::RunId` reads both forms of a run's ID: the full one, and its five characters alone. `Proof::Crockford` holds the alphabet, the reading of what a person types, and the drawing of characters, so the code that makes an ID and the code that reads one agree. [The glossary](../../glossary.md#run) says Proof reads a typed `o` as `0` and an `i` or `l` as `1`, so that reading is a rule of the domain, and `Proof::OneTimeCode` uses the same module.

Options weighed:

- A Base32 gem: it adds a dependency to a gem that has none, for an alphabet and a mapping that fit in one module.

## Time and randomness come from outside

The domain never reads the clock and never draws a random number. `Proof::RunId.generate` takes a clock and a random source, the ports `Proof::_Clock` and `Proof::_RandomSource`, and a new `Proof::OneTimeCode` takes a random source. An instance of Ruby's `Random` fits the random source, and a test passes a fixed time and fixed characters, so an ID or a code in a test is one the test can write down.

## Lists in messages

Proof builds each list in a message with `Proof::ListFormat`: the units and examples a `Proof::Duration` takes, and the properties and children a `Proof::KdlRefusal` says a node has. It joins items with "and" or with "or", and a serial comma before the last of three or more, as JavaScript's `Intl.ListFormat` does in English. The rule is one of the English of Proof's messages, not of any value, so it is a module apart from every value. It is in the domain because the domain's values and the readers in `lib/proof` both use it, and `lib/proof` depends on the domain, never the reverse.

Options weighed:

- A copy of the list rule in each message: three copies of one rule, and three tests of the comma.
- ActiveSupport's `Array#to_sentence`: a dependency, which the domain gem can't have.
