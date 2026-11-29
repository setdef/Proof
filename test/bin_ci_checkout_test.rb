# frozen_string_literal: true

require_relative("git_fixtures")

# Checks that bin/ci runs the gate in a separate checkout of the commit it checks, which it removes afterward.
class BinCiCheckoutTest < Minitest::Test
  include GitFixtures

  BIN_CI = File.expand_path("../bin/ci", __dir__)
  # A mise that prints what it was asked to run, where, and what the checkout holds. It then fails the way a failing
  # gate does, or, when BIN_CI_TEST_STARTED names a file, touches it and waits to be stopped.
  FAKE_MISE = <<~SH
    #!/bin/sh
    echo "mise $*"
    echo "dir=$(pwd -P)"
    echo "head=$(git rev-parse HEAD)"
    echo "marker=$(cat marker.txt)"
    echo "untracked=$(cat untracked.txt 2>/dev/null)"
    if [ -n "$BIN_CI_TEST_STARTED" ]; then
      touch "$BIN_CI_TEST_STARTED"
      exec sleep 30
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

  # The environment of a shell that has a fake mise in front of its path, a BUNDLE_PATH outside the repository, and
  # the +named+ variables.
  def shell_with_fake_mise(**named)
    mise = temporary_folder
    File.write(File.join(mise, "mise"), FAKE_MISE, perm: 0o755)
    path = [mise, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
    variables(PATH: path, BUNDLE_PATH: File.join(temporary_folder, "bundle"), **named)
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
  def run_ci(project, *)
    pid, log = start_ci(project, *)
    _, status = Process.wait2(pid)
    [File.read(log), status]
  end

  # The output of bin/ci in +project+ after it was sent SIGTERM while its gate was running, which is the fake mise
  # that touches the file +started+.
  def stopped_run(project, started)
    pid, log = start_ci(project, BIN_CI_TEST_STARTED: started)
    sleep(0.05) until File.exist?(started)
    Process.kill("TERM", pid)
    Process.wait(pid)
    File.read(log)
  end

  def printed(output, name)
    output[/^#{name}=(.*)$/, 1]
  end

  # Asserts that the checkout that +output+ names is gone, and that the repository at +project+ has no worktree but
  # its own.
  def assert_checkout_removed(project, output)
    refute_path_exists(printed(output, "dir"))
    assert_equal(1, git(project, "worktree", "list").lines.size)
  end

  def test_the_gate_runs_in_a_checkout_outside_the_repository
    project = make_project
    checkout = printed(run_ci(project).first, "dir")

    refute_match(%r{\A#{Regexp.escape(project)}(/|\z)}, checkout)
  end

  def test_the_gate_checks_head_when_no_revision_is_given
    project = make_project
    commit_file(project, "marker.txt", "second")
    output, = run_ci(project)

    assert_equal(git(project, "rev-parse", "HEAD").chomp, printed(output, "head"))
  end

  def test_the_gate_checks_the_revision_it_is_given
    project = make_project
    first = git(project, "rev-parse", "HEAD").chomp
    commit_file(project, "marker.txt", "second")
    output, = run_ci(project, first)

    assert_equal([first, "committed"], [printed(output, "head"), printed(output, "marker")])
  end

  def test_changes_to_the_working_tree_do_not_reach_the_gate
    project = make_project
    write_file(project, "marker.txt", "edited")
    write_file(project, "untracked.txt", "untracked")
    output, = run_ci(project)

    assert_equal(["committed", ""], [printed(output, "marker"), printed(output, "untracked")])
  end

  def test_bin_ci_says_which_commit_it_checks_before_it_starts_the_gate
    project = make_project
    output, = run_ci(project)

    announcement = "bin/ci: checking commit #{git(project, 'rev-parse', 'HEAD').chomp}"

    assert_operator(output.index(announcement), :<, output.index("mise exec"))
  end

  def test_a_revision_that_is_not_a_commit_is_refused
    output, status = run_ci(make_project, "no-such-revision")

    refute_predicate(status, :success?)
    assert_includes(output, "bin/ci: no-such-revision is not a commit in this repository.")
    refute_includes(output, "mise exec")
  end

  def test_the_checkout_is_removed_after_the_gate_ends
    project = make_project

    assert_checkout_removed(project, run_ci(project).first)
  end

  def test_the_checkout_is_removed_when_bin_ci_is_stopped
    project = make_project

    assert_checkout_removed(project, stopped_run(project, File.join(temporary_folder, "started")))
  end
end
