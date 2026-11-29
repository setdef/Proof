# The command line

Proof's command line, in `lib/proof/command_line/`: how `proof` reads the words it is given into a command, a request for help, a request for its version, or a mistake. What each command and flag does is in [the CLI reference](../../reference/cli.md), generated from [`proof.usage.kdl`](../../../proof.usage.kdl). The parser underneath is usage-rb's, in [usage-rb](usage-rb.md).

## One spec for the parser and the help

The command reads its command line with usage-rb's parser, against `lib/proof/command_line/spec.json`, which `usage generate json` writes from `proof.usage.kdl`, so a flag added to the spec reaches the parser and the help together. The help is written from the same file, with no KDL read at run time and no `kdl` gem, so the command starts on Ruby's standard library alone. `Proof::CommandLine::Parser` gives the parser Proof's messages, a subclass of `Usage::Messages`, and usage-rb's stricter rules for values, as [usage-rb](usage-rb.md#two-readings-of-a-value) says why.

A mistake on the command line raises `Proof::CommandLine::Mistake`, with the parser's message after `proof:` and the status 2, which `proof.usage.kdl` gives to a mistake on the command line. `Proof::CommandLine::Builder` builds the value of a command from what the parser gave, with the class that a table gives for the command's words, and the global flags from `Usage::CommandTree#at`, as the parser and the help take them.

## The flag a mistyped flag meant

For a flag the command doesn't take, Ruby's did_you_mean gives the suggestion: `DidYouMean::SpellChecker`, given every switch the command takes there, `-h` and `--help` among them, answers `--os` for `--oss`. A flag written with one dash, or several short flags written together, gets no suggestion, because the letters of short flags are near each other.

In a mistake's message, Proof names the flag by the part of the word before any `=`: a long flag by that part, and short flags written together by the first letter Proof lacks ([#51](https://github.com/setdef/Proof/issues/51)). When Proof lacks none of them, as in `-q=1`, or the first it lacks is a dash, as in `-q-`, it names the whole word as typed, since no letter there is a flag Proof lacks. `Proof::CommandLine::FlagName` holds that rule.

## Help

usage-rb's parser stops at `-h` or `--help` with the help of the command the words had reached, so `proof -h run` prints the help of `proof`. [clig.dev](https://clig.dev/#help) says that `-h` and `--help` ignore any other flags and arguments, so `Proof::CommandLine::HelpAsked.over` turns a mistake in the flags or words of a command that runs into that command's help when a word before the first `--` is `-h` or `--help`: `proof run test --oss -h` prints the help of `proof run`. A mistake made before the words name such a command stands, as in `proof frob -h`. A command with subcommands, given none, prints its help, as `proof` alone does.

Options weighed:

- usage's reading of help alone: `proof run test --oss -h` would print a mistake, where clig.dev says that `-h` ignores the other flags.
- clig.dev's rule for help inside usage-rb's parser: the gem would read `-h` otherwise than usage, which it reads by, for a rule that is Proof's.

## The version

`proof --version` has no command to hold the flag, because `proof` itself runs none. `Proof::CommandLine::VersionAsked` is a separate result beside `HelpAsked` and `Parsed`, for `--version` given to `proof` with no command. Help wins over it, so `proof --version -h` prints help. After a command that runs, as in `proof status --version`, `--version` is a global flag, and `Parsed` holds it. After a command with subcommands, as in `proof server --version`, the missing subcommand is a mistake, as `proof.usage.kdl` has it.

Options weighed:

- A `Parsed` with no command for `proof --version`: whatever runs a command could then be handed one that isn't there, and each would have to check for one.
- A `version` member on `HelpAsked`: asking for the version isn't asking for help, and `HelpAsked` holds the path of the command whose help prints.

## The words of `proof run`

`proof run` takes Proof's flags anywhere before `--`. The words for the task follow `--`, as for `cargo run` and `npm run` ([#18](https://github.com/setdef/Proof/issues/18)). A plain word before `--`, as in `proof run test foo`, goes to the task, as `proof.usage.kdl` reads it: `usage` can mark a word after the task as a mistake only by requiring `--`, which would also refuse `proof run lint ::: test`. The parser is tested against the spec, so it does the same. Only a flag before `--` is refused, which is where typos of Proof's flags happen.

`:::` starts the next task, before or after `--`. After `--`, words go to the current task until a `:::`, the word after `:::` is the next task's name, and that task's words again follow `--`. usage-rb's parser reads every word after the first `--` as an argument's, and `Usage::Parsed#separated` gives those words apart, so `Proof::CommandLine::Tasks` reads the words before the first `--` and those after it: the first `--` after a task's name separates its words from Proof's flags, and a later `--` is one of the task's words. The words after `--` aren't flags, so `-h` there goes to the task.

Options weighed:

- Splitting the words of `proof run` at the first `--` of the words typed: it would repeat the parser's rule of where the separator is, and holds only because the parser never takes `--` as a flag's value.

## Tests against usage

The tests compare the parser with `usage explain --format json` for command lines made from the spec, and a difference in whether a line is accepted or in what a word binds to fails the test. They include the front of each flag, command, and choice, which usage refuses. What usage can't say, such as the nearest flag in a mistake and where `:::` has no task before it or no name after it, has separate tests.

## Libraries weighed

These libraries were weighed for reading the command line, and each lost:

- Samovar: it reads options only before positional arguments, so it refused `proof run test --os linux`.
- dry-cli, at 1.4.1: a repeated `--os linux --os windows` kept only `windows`, silently. Every yes-or-no flag also gained a `--no-` form that the spec doesn't have, and it accepted the abbreviation `--dry` for `--dry-run`. `--os beos` and a missing task or script got no specific error, or none. It has no global flags, and it exits 1 for a command-line mistake where the spec gives 2.
- Thor: its list options took the task's flags.
- tty-option: it has no subcommands, and has had no release since 2023.
