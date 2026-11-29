# Pool and project files

The readers of the pool file and the project file, in `lib/proof`: `Proof::PoolFileReader` and `Proof::ProjectFileReader`, and the code they share to read KDL. What each file holds is in [the pool file's page](../../reference/pool-file.md) and [the project file's page](../../reference/project-file.md), and the values a reader builds are the domain's, in [Domain values](domain-values.md).

## What a reader does

A reader turns the text of one file into the domain's value, `Proof::PoolFile` or `Proof::ProjectFile`, and builds every value inside it with the domain's classes, so a size, a label, or a path has one rule, whichever file it is in. It raises `Proof::PoolFileError` or `Proof::ProjectFileError` for every mistake, with the file, the line, and the reason. The reader lives in `lib/proof`, outside the domain gem, which has no dependencies and never loads `kdl`.

A reader reads text and nothing else. The server reads the pool file from its disk, and checking the whole file before any of it is used, and keeping the last good version, is the server's ([The server](server.md#the-pool-file-it-watches)). `Proof::ProjectFileReader.read_from` reads the project file of a commit through the project's port, whose `file_at` is general: a path that is a symbolic link raises `Proof::SymbolicLinkError`, which the reader turns into a `Proof::ProjectFileError` that says Proof reads only a regular file there.

## One description of each file's nodes

Each file's nodes are data, not code. `Proof::PoolFileForms` and `Proof::ProjectFileForms` each list what every node of their file takes, one `Proof::KdlForm` apiece, so a node a page gains is a line of data. `Proof::KdlFormCheck` checks the nodes of any KDL file against its forms, in the order the file has them: a node that may not be at the top, a second node that may be given once, and each node's arguments, properties, and children.

A `Proof::KdlFile` describes one KDL file by its path, its error, its forms, and its refusal class, which has the file's messages. Each reader gives them once, as its `file`, and nothing else writes them down: a test or a doc example takes the file from the reader, as the reader does. A reader asks the `Proof::KdlFile` for the file's nodes by name, and it parses and checks the text into them.

`Proof::KdlRefusal` gathers what each refusal says, such as the properties a form lists and how to write it, and words it with the file's messages, so `Proof::PoolFileRefusal` and `Proof::ProjectFileRefusal` hold each file's messages and the refusals only that file has. The project file's refusal words three mistakes as the project file's page writes its nodes: the arguments of each node, a child with a property or a block, and a child with the name of a property.

`Proof::KdlMembers` holds a table from the name of a property or child to the member of the domain's value that it fills and the code that builds the value. It builds each member inside the refusal's `checking`, so a value the domain refuses is refused at the line of the node that gave it. Each kind of node has a separate table, and the tables share one lookup and one refusal.

Options weighed:

- A reader written as code for each node: the pool file has six nodes and ten children, and each would carry checks of arguments, properties, and children, so a rule would be written in a dozen places, and the project file's reader would write the same checks again.
- One set of messages for both files: each page writes its nodes in a different way, as in `task NAME [COMMAND]`, so each file's messages keep its page's words.
- One class for the top of the file and another for a node's form: the top of a file is checked as a block's children are, for a name the form doesn't list and a second node that may be given once, so the two would hold the same check twice.
- The check choosing the words of a refusal, such as a property written as a child: it would be the same for every file, where each file has its words, and a file that words a mistake differently would need the check to know it.
- Each `Proof::KdlForm` listing its member and its builder: it would mix a node's grammar with the value the node builds. A form answers what a node lacks or has too much of and builds nothing, and `Proof::KdlFormCheck` would carry builders it never calls.

## Names shared between entries

Two rules keep the names of a pool file's entries apart, each with its reason and its message. `Proof::PoolFileRepeatedEntries` refuses a second host or repository with an earlier one's name, because each has one entry. `Proof::PoolFileSharedRunners` refuses a runner that two hosts list, because a runner is one operating system on one host. Each refuses at its line, where the domain's `Proof::PoolFile` would refuse with no line, and each compares names without regard to case through `Proof::PoolFileNames.same?`, which asks the domain's `Proof::Name.same?` for text, so the rule has one home for the domain and the readers alike. They are two classes because they are two rules of the pool file: they read different nodes, an entry's name or a host's `runner` children, and their messages say different things. The reader checks them in the domain's order: a second host, then a runner on two hosts, then a second repository.

The names in a node's children, such as a runner, a branch, or a task, are each read with `Proof::Name`, so one that is empty or only white space is refused at the line of its child, with the domain's message. A blank name of a host or a repository is refused at the line of its node.

A `runner` and a `task` may be given in several nodes, because the pool file's page gives them so in its example, and every other child may be given once ([#89](https://github.com/setdef/Proof/issues/89)). A host with no budget in its entry or in `defaults` is refused at the host's line, because the page requires one.

Options weighed:

- The domain's `Proof::PoolFile` alone, which refuses a repeated name and a shared runner: its errors have no line to name.
- One class for every name two entries share: it held two rules with different reasons and messages, and someone reading one had to read past the other.
- The domain's error naming the entries that share a name, so the reader could find their lines: the rule would be in one place, and the domain's message and its error would change for a reader's sake.
- Checking the names of children before the entries are built, and reading them again to build them: two passes over the same children, where reading each name with its rule gives the value and the refusal at once.

## The kdl gem

`proof.gemspec` lists `kdl` at `~> 2.2.0`, and `Gemfile.lock` locks 2.2.0 with its SHA-256. The pin allows patch releases of 2.2 and nothing newer, because the reader finds each node's line through a private method of the gem's parser, which the gem doesn't document and a release can change. Check a new minor release before Proof takes it. The gem's faults that Proof works around, and when to remove each workaround, are listed in [#57](https://github.com/setdef/Proof/issues/57).

- **The extra gems.** `kdl` 2.2.0 requires `racc ~> 1.5`, `simpleidn ~> 0.2.1`, `bigdecimal ~> 3.1.6`, and `base64 ~> 0.2.0`, and loads all four when it loads. The constraints on `bigdecimal` and `base64` exclude the versions that Ruby 4.1.0-preview1 bundles, 4.1.3 and 0.3.0, so the lockfile holds older versions than that Ruby does. The gem uses `racc` for its parser, `bigdecimal` for a decimal beyond a `Float`'s range, and `base64` and `simpleidn` for type annotations such as `(base64)` and `(hostname)`. The readers read no type annotation: they pass `parse_types: false`, so `(date)"2026-11-26"` is the text `2026-11-26`.
- **Loading.** `Proof::KdlParser`, `Proof::KdlLines`, and `Proof::KdlSyntaxReason` hold the code that touches the gem. Each reader's `Proof::KdlFile` holds the error class that `Proof::KdlParser` raises, so the code that touches the gem has nothing in it about one kind of file. The files that load the gem load the first time something parses, so `require "proof"` loads none of the gems that `kdl` brings. `test/proof_load_test.rb` runs that in a new Ruby process and fails when the load adds any of them.
- **KDL 2 only.** `KDL.parse` without `version: 2` reads a text as KDL 1 when the KDL 2 parser fails on it, and drops the file's name from its errors. The reader calls `KDL::Parser`, the KDL 2 parser that `KDL.parse` calls for `version: 2`, and gives the path itself, so a KDL 1 text is refused. A test reads a text that is valid KDL 1 and not KDL 2, and a text that starts with `/- kdl-version 1`, and both are refused.
- **Lines.** The gem keeps a line on its errors and its tokens, and none on a node, so a mistake in what a file says, such as a label with a space in it, has no line to name. The grammar builds a node right after it reads the node's name, so a subclass of the parser records the line of each token in its private `next_token`, and a subclass of the gem's node class takes the last line recorded when the grammar builds it. `test/kdl_parser_test.rb` fails when a release changes how a node gets its line: it checks each node's line across nodes separated by `;`, nested nodes, the node after a `/-` node and the children of one, entries continued with `\`, and a text with CRLF line breaks.
- **Two faults of 2.2.0.** The gem fails on some valid KDL 2, and loops on some text that isn't. Its grammar refuses a space, a tab, or a comment between a block's closing `}` and the end of the node, as in `task a { os linux } // the test`, because it reads that space as the start of a block to skip. Proof's parser drops the space when the token after it is a line break, the end of the text, or a `;`. And its tokenizer never stops at the end of a block comment that has no `*/`, because at the end of the text it reads nothing and moves on. Proof prepends a guard to `KDL::Tokenizer`, so every tokenizer of a parse, including the one the gem makes for a line continued with `\`, raises the gem's error when it reads more than a few characters past the end of the text. The guard patches the gem for the whole process. `test/kdl_parser_test.rb` has a test for each, and the second runs under a timeout, so a loop fails the test and doesn't stop the suite.
- **Errors that aren't the gem's.** The gem raises an `ArgumentError`, with no line, for a byte that isn't UTF-8, and a `TypeError` for a string that a backslash ends the text in. `Proof::KdlParser` reads the text as UTF-8, whatever encoding its string has, and refuses a byte that isn't UTF-8 at the line it is in. It refuses the string with the backslash at the last line.
- **A limit of 2.2.0.** A carriage return alone ends a node, but the gem doesn't count it as a line break, so the lines after one are numbered as if it weren't there. A line feed and a carriage return with a line feed count.

Options weighed:

- A second pass over the tokens of `KDL::Tokenizer`: the gem's README documents no tokenizer, and finding the node names among the tokens means writing again the grammar's rules for type annotations, `/-`, and blocks.
- A reader written for Proof: the reasons to write it can be fixed in `kdl` for everyone ([#54](https://github.com/setdef/Proof/issues/54)).
- `vexyl`'s reader: it reads every number as a float, and it failed 5 of the 338 cases of the official KDL test suite.
