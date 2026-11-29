# frozen_string_literal: true

require_relative("bin_ci_fixtures")

# Checks that bin/ci runs the gate in a separate checkout of the commit it checks, which it removes afterward.
class BinCiCheckoutTest < Minitest::Test
  include BinCiFixtures

  # The output of bin/ci in +project+ after it was sent SIGTERM while its gate was running, which is the fake mise
  # that touches the file +started+.
  def stopped_run(project, started)
    pid, log = start_ci(project, BIN_CI_TEST_STARTED: started)
    sleep(0.05) until File.exist?(started)
    Process.kill("TERM", pid)
    Process.wait(pid)
    File.read(log)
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
    head = commit_file(project, "marker.txt", "second")
    write_file(project, "marker.txt", "edited")
    output, = run_ci(project)

    assert_equal([head, "second"], [printed(output, "head"), printed(output, "marker")])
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
