# frozen_string_literal: true

require_relative("git_fixtures")

# Runs bin/ci in a new repository with a fake mise, for the tests of how bin/ci checks a commit and hands the gate to
# mise.
module BinCiFixtures
  include GitFixtures

  BIN_CI = File.expand_path("../bin/ci", __dir__)
  # A mise that prints what it was asked to run, where, with what environment, and what the checkout holds. It then
  # fails the way a failing gate does. When BIN_CI_TEST_SIGNALLED is set, it kills itself with SIGKILL instead. When
  # BIN_CI_TEST_STARTED names a file, it starts a child process, writes the child's process ID to that file, and waits
  # to be stopped. When BIN_CI_TEST_LEFTOVER names a file, it first starts a child process that outlives it, as a check
  # that failed or was stopped can leave, and writes the child's process ID to that file.
  FAKE_MISE = <<~SH
    #!/bin/sh
    echo "mise $*"
    echo "trusted=$MISE_TRUSTED_CONFIG_PATHS"
    echo "dir=$(pwd -P)"
    echo "head=$(git rev-parse HEAD)"
    echo "marker=$(cat marker.txt)"
    echo "untracked=$(cat untracked.txt 2>/dev/null)"
    echo "workers=$PARALLEL_TEST_PROCESSORS"
    echo "bundle=$BUNDLE_PATH"
    echo "nice=$(ps -o ni= -p $$ | tr -d " ")"
    if [ -n "$BIN_CI_TEST_LEFTOVER" ]; then
      sleep 30 > /dev/null 2>&1 &
      echo $! > "$BIN_CI_TEST_LEFTOVER"
    fi
    if [ -n "$BIN_CI_TEST_SIGNALLED" ]; then
      kill -KILL $$
    fi
    if [ -n "$BIN_CI_TEST_STARTED" ]; then
      sleep 30 &
      echo $! > "$BIN_CI_TEST_STARTED.tmp"
      mv "$BIN_CI_TEST_STARTED.tmp" "$BIN_CI_TEST_STARTED"
      wait
    fi
    exit 7
  SH
  private_constant(:BIN_CI, :FAKE_MISE)

  # A repository that has its own copy of bin/ci and one commit, which holds marker.txt.
  def make_project
    folder = make_repository
    write_file(folder, "bin/ci", File.read(BIN_CI))
    File.chmod(0o755, File.join(folder, "bin", "ci"))
    commit_file(folder, "marker.txt", "committed")
    folder
  end

  # The environment of a shell that has a fake mise in front of its path, or has the +path+ instead, and the +named+
  # variables. BUNDLE_PATH is a folder outside the repository unless +named+ gives another, or nil, which leaves it
  # unset.
  def shell_with_fake_mise(path: nil, **named)
    mise = temporary_folder
    File.write(File.join(mise, "mise"), FAKE_MISE, perm: 0o755)
    path ||= [mise, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
    bundle = named.fetch(:BUNDLE_PATH) { File.join(temporary_folder, "bundle") }
    variables(PATH: path, **named.except(:BUNDLE_PATH)).merge([["BUNDLE_PATH", bundle&.to_s]].to_h)
  end

  # Starts bin/ci of +project+ from another folder, with the +arguments+ and the +named+ variables. Returns its process
  # ID and the file that gets its output.
  def start_ci(project, *arguments, **named)
    log = File.join(temporary_folder, "log")
    options = { chdir: temporary_folder, out: log, err: %i[child out] }
    command = [RbConfig.ruby, File.join(project, "bin", "ci"), *arguments]
    [Bundler.with_unbundled_env { Process.spawn(shell_with_fake_mise(**named), *command, **options) }, log]
  end

  # The output and status of bin/ci in +project+ when it ends by itself.
  def run_ci(project, *, **)
    pid, log = start_ci(project, *, **)
    _, status = Process.wait2(pid)
    [File.read(log), status]
  end

  # Asserts that the checkout that +output+ names and the folder around it are gone, and that the repository at
  # +project+ has no worktree but its own.
  def assert_checkout_removed(project, output)
    checkout = printed(output, "dir")

    refute_path_exists(checkout)
    refute_path_exists(File.dirname(checkout))
    assert_equal(1, git(project, "worktree", "list").lines.size)
  end

  # Whether the block returns true within +seconds+, which it is asked again every 50 milliseconds.
  def eventually?(seconds: 10)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until (done = yield) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep(0.05)
    end
    done
  end

  # The value that the fake mise printed for +name+.
  def printed(output, name)
    output[/^#{name}=(.*)$/, 1]
  end
end
