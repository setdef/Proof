# Git

The project as Git, in `lib/proof`: how Proof runs Git, how it finds a project and reads it, and how it makes the working-tree commit. Why code travels as Git commits is [ADR 0003](../decisions/0003-code-travels-as-git-commits-through-the-server.md), and what a run of the working tree sends is in [How Proof works](../../how-proof-works.md#which-project-and-which-files).

## Git as a subprocess

Proof runs the `git` program as a subprocess, with every inherited `GIT_*` variable removed so that a hook or a parent Git process can't redirect it. `Proof::Git` runs the program in a folder, with an array of arguments, and raises `Proof::GitFailedError` when it fails. A computer with no `git` gets a message that says to install it.

`Proof::Git.cleared_environment` holds the rule of which variables go, so a test fixture that starts `git` itself takes the rule from it instead of writing it a second time. The rule matters to the tests too: `git rebase --exec` runs its command with `GIT_DIR` set, and a test that inherited it would act on the clone it runs in.

Options weighed:

- Rugged: it builds libgit2 from source, its certificate check can't see the certificate, and it has no check that a commit is complete, which [ADR 0003](../decisions/0003-code-travels-as-git-commits-through-the-server.md) needs.
- The `git` gem: it wraps the same program, and pulls in ActiveSupport.

## The project

`Proof::GitProject` is the adapter of the domain's port `Proof::_Project`. It finds the project from a folder, refuses a partial clone, turns a revision into a commit ID, and gives the text of a file at a commit, which `Proof::CommittedFile` reads from the commit's tree, never from the disk. The reader of the project file asks the port for the file, so it runs no Git itself.

Options weighed:

- Reading a file at a commit in a module that `Proof::GitProject` includes: the module would call the project's methods without a type to say so, to keep one class short.

## The working-tree commit

`Proof::WorkingTreeCommit` makes the working-tree commit, with the commit at `HEAD` as its parent, and leaves the clone's index, branch, and `HEAD` as they were.

### The index it starts from

The commit starts its temporary index as a copy of the clone's index file, then adds every file and writes the tree. In a linked worktree the copy is of that worktree's index file. A project with no index file starts from an empty index. A clone whose `index.lock` another Git process holds still gets its commit, because the copy reads only the index file, and Proof never takes that lock.

A probe on `rails/rails` at v8.0.2, with 4,762 tracked files, took the median of five runs:

| State | `read-tree HEAD` | Copy of the clone's index | `read-tree HEAD`, `diff-index`, and `ls-files -o` |
| --- | --- | --- | --- |
| Nothing changed | 0.39 s | 0.11 to 0.13 s | 0.15 s |
| One tracked file changed | 0.39 s | 0.11 to 0.12 s | 0.17 s |

Every existing file under `.git` stayed byte for byte the same in every case. With `core.splitIndex=true`, `read-tree HEAD` alone and with `diff-index` and `ls-files -o` each added a `sharedindex` file to the clone's `.git` for each tree state, and the copy added none in those two states. `read-tree HEAD` dropped a file the developer staged with `git add -f` that `.gitignore` matches. The copy and the three-command way kept it.

The copy is the fastest, and it sends a staged file the way `git commit` would, which is what "your working tree as it is" means to someone who staged it.

Options weighed:

- `read-tree HEAD`: it hashes every tracked file on every run, and it drops a file the developer staged that `.gitignore` matches.
- `read-tree HEAD` plus `diff-index` and `ls-files -o`: it is slower than the copy, and it is three commands where the copy is one.

### Two settings that keep the clone as it was

Every Git command that writes the temporary index runs with two settings, which Proof passes as `GIT_CONFIG_COUNT` and its `GIT_CONFIG_KEY_n` and `GIT_CONFIG_VALUE_n` variables, so they win over every configuration file:

- `core.splitIndex=false`, so the temporary index never refers to a shared index file in the clone's `.git`, and never adds one, whatever the clone's settings are. A copy of a split index adds a shared index file when enough of the index's entries changed, and the setting is what stops it.
- `core.fsmonitor=false`, so `git add` never starts a file-system monitor. With `core.fsmonitor=true`, Git's built-in monitor adds a socket to the clone's `.git` and keeps a process running after Proof ends, and with a path in `core.fsmonitor`, Git runs that program.

### A submodule

A working-tree commit records each submodule at the commit its checkout is at, as `git add -A` records it. A submodule the developer has moved to another commit goes at that commit, even when the project hasn't committed the move. Changes to files inside a submodule are not sent. A run of `--commit REV` uses the tree of that commit, so it sends the submodule commits that tree records.

Options weighed:

- Pinning each submodule to the commit `HEAD` records: it drops a submodule bump the developer hasn't committed, and a working-tree run sends the working tree as it is.

### A project with no commit

A project with no commit yet gets a working-tree commit made from an empty index, with no parent. `--commit` of any revision in such a project is refused as an unknown revision, because the project has no commit for a revision to point to.

Options weighed:

- Refusing a working-tree run: it stops a run in a new repository for no reason the run needs, because the run needs only the files.
