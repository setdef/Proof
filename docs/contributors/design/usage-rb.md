# usage-rb

The usage-rb gem, in `gems/usage-rb`: how it reads a command line by [usage](https://usage.jdx.dev)'s rules, and why it is shaped this way. What the gem reads of a spec, and how a program calls it, is in [its README](../../../gems/usage-rb/README.md). Proof's command line, which is the gem's one caller, is in [The command line](command-line.md).

## A parser written for the gem

`Usage::Parser` is written for usage's rules as usage 7.4.1 has them in `lib/src/parse.rs`. A survey of maintained Ruby argument parsers ([#120](https://github.com/setdef/Proof/issues/120)) found that each differs from usage on at least two of five cases: the front of a flag's name, a word such as `-Cdir`, a word that looks like a flag given as a value, `-q-`, and a value attached to a flag that takes none. A parser built on one has to override each difference, and needs code for every rule of usage's that it lacks, where a parser written for the gem needs one branch per rule. [CONTRIBUTING.md](../../../CONTRIBUTING.md#writing-code) asks for that written reason before code that a library could have been.

The parser's corpus test holds the gem to usage's vectors, as [the corpus's README](../../../gems/usage-rb/test/corpus/README.md) says.

Options weighed:

- OptionParser under the gem, as the parsing commit held for [#85](https://github.com/setdef/Proof/issues/85) had it: it differs from usage on four of the five cases, and the commit overrode each. A throwaway trial of a parser written for the gem gave the same results as that commit on 1,136 command lines and 709 lines of help, at about the same cost, and refused 116 random command lines that usage refuses and OptionParser accepted.
- Optimist, the closest of the rest: it refuses `-Cdir`, and can't count `-vvv`.

## A command's lineage

Some of usage's rules apply to a command because of the commands above it: the global flags in effect at it, and the exit statuses that apply to it, which are the program's with the nearest command's meaning for each and a command's new ones after them, as usage 7.4.1's `effective_exit_codes` folds them. A command holds its subcommands and not the commands above it, so `Usage::CommandTree#at` gives, for a path, a `Usage::Lineage`: the program and each command down to the command at that path. Each such rule has its one home there, and the parser, the help, and Proof's `Proof::CommandLine::Builder` all ask it, so no other code walks a path to answer one. A lineage answers each rule when asked, by folding its commands, which are as many as the path has words, plus the program.

A lineage has no member for `unknown_flags`, whose nearest enclosing command's setting wins in usage. The gem acts only on `"error"`, so the member would answer the same for every spec it reads. It is a method to add when the gem learns `"value"` ([#158](https://github.com/setdef/Proof/issues/158)).

Options weighed:

- A method on `Usage::CommandTree` for each rule, as `global_flags(path)` was: each walks the path again, and each new rule grows the tree by a method where it grows a lineage by one.
- A value that keeps each answer, folded from its parent's as the words descend: its constructor would take answers that a caller could make disagree with its commands, to save a fold over a few commands.
- Remembering each path's lineage in the tree: `Usage::CommandTree` is a frozen `Data`, so it would need a mutable member, and the parser goes down a lineage without asking the tree again.
- `at` giving `nil` for a path that names no command, as `find` does: every caller with a path from the parser would check for a `nil` that can't come, and the help, the one caller with a path that may leave the tree, goes down the program's lineage with `Usage::Lineage#descendant`, which gives `nil` there.
- `Usage::EffectiveCommand`, after usage's `effective_exit_codes`: the name says what the value answers, where `Lineage` says what it holds, from which every answer follows.
- Folding a list of exit statuses in the program's `cmd` too: usage writes none there and never applies one, so the gem would answer by a rule usage doesn't have. It refuses the list.

## One pass over the words

The parser reads the words once, left to right, and keeps a position: the lineage of the command the words have reached, and the messages that word a mistake there. A subcommand's name takes the position one command down its lineage, so the parser never walks the path from the program again.

Because the parser reads in one pass, it finds a mistake in a flag at the command the words had reached at that word, and before any mistake in what the command needs, such as a missing argument, which only the whole line can show. Help has a trap: a request for help ends the reading where it is, with the help of the command reached so far, as usage reads `-h`. `todo -h add` asks for the program's help, not for that of `add`.

Options weighed:

- Two passes, as usage reads: one that finds the command, skipping the flags it knows, and one that reads every flag against the command found. A mistake in a known flag before a subcommand's name, such as `--quiet=1` in `proof runner --quiet=1 list`, would then be a mistake of `runner list`, though the word came before `list`. One pass makes it a mistake of `runner`, where the word was.
- A separate result for help, beside `Usage::Parsed`: a program would ask which of two types came back, where `Usage::Parsed#help?` answers the same with one.
- The position as the lineage itself: it holds the messages that word the parser's mistakes, which a program asking for a command's rules has no use for, and it would become public with them. It holds a lineage instead.

## Short flags written together

A word of one dash is letters, each a flag. The gem reads them as usage 7.4.1 does, by a rule for each half of the word: the letters up to the first one that takes a value, or all of them when none does, are checked before any is read, and the letters after it are read one by one. A word with a letter the command lacks in its first half is refused whole, as typed, as in `-qx` and `-q-`. The second half has three traps:

- **A letter after one that takes a value is a flag, not the start of its value.** `-fd notes.txt` is `-f notes.txt -d`.
- **A value attached to a short flag is a mistake.** usage refuses the word at the first letter that names no flag when a spec says `unknown_flags "error"`, the one setting the gem reads, so `-Cdir` and `-C/tmp/x` are mistakes, where a reader who knows getopt expects a value ([#164](https://github.com/setdef/Proof/issues/164)). With `unknown_flags` unset, usage's default is `value`, and it binds the rest of the word, from the first letter that names no flag, to a flag that takes a value, as `-j8` binds `8`. The gem doesn't read that setting ([#158](https://github.com/setdef/Proof/issues/158)).
- **Help among the letters ends the reading there,** so a letter after it is never reached, and `-hfx` asks for help where `-fx` is a mistake.

## Mistakes and their messages

The parser raises `Usage::CommandLineError` for the first mistake, with the command the words had reached when it was made. It doesn't word the mistake: it asks the messages it was given, a subclass of `Usage::Messages`, one method for each kind of mistake. `Usage::Messages` words them for a program that has no messages, and is the superclass of one that words some in another way, so that a kind of mistake the gem learns later has the gem's words until the program words it ([#161](https://github.com/setdef/Proof/issues/161)). The parser refuses any other class when it is built.

Options weighed:

- A class of error for each kind of mistake, which a program tells apart to word it: eleven classes that hold what the parser already passes to the messages, and a program would test the class of each error where the parser can call the method that words it.

## Two readings of a value

The parser reads by usage's rules by default, and a program can ask for stricter ones. `Usage::Parser.new` takes `value_rules:`, `Usage::UsageValueRules` unless given, so a program that doesn't ask reads what usage 7.4.1 reads, three readings among them: usage drops a value given with `=` to a flag that takes none, as in `--json=1`; it takes a value that looks like a flag after `=`, as in `--file=-x`; and it takes a negative number as the value that a flag requires, as in `--offset -1`. Given `Usage::StrictValueRules`, the parser makes each a mistake, so that nothing typed is dropped and every value meets one rule. Proof's command line passes the strict rules, and `test/command_line/contract_test.rb` checks that usage accepts four lines made from them and the parser refuses each, beside its check that the two agree on every line made from the spec.

Each reading is a public module that a program gives the parser, so no class tests for a flag that picks one. A module answers whether a value is refused for looking like a flag after the flag or after `=`, and what becomes of a value given with `=` to a flag that takes none. A value a flag is given is a `Usage::NextWord`, a `Usage::AfterEquals`, or a `Usage::EmptyValue`, which a letter written before the last of several that take a value gets, and each asks the rules the question that fits where it came from, so a rule that differs by where the value came from has no branch for it. usage has no flag `--help=1`, so the usage module refuses it as one the command doesn't take, where the strict module says it takes no value. None of usage's corpus vectors is a known difference of the stricter rules.

Options weighed:

- The stricter rules by default, with a keyword that turns them off: the gem fails three vectors of usage's corpus, and its default can't change once the gem is published, so every program that reads by usage's rules would pass the keyword.
- A test of a keyword in each place that reads a value: the line, the switch, and the flag word would all read it, and a rule added later is a branch in each. Two modules put each rule in one place.
- A boolean keyword, `strict_values:`: it picks between two behaviors inside the parser, where passing the rules lets a program name the rules it reads by.
