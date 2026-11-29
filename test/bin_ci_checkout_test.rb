# frozen_string_literal: true

require_relative("bin_ci_fixtures")

# Checks that bin/ci runs the gate in a separate checkout of the commit it checks, which it removes afterward.
class BinCiCheckoutTest < Minitest::Test
  include BinCiFixtures

  def test_the_gate_runs_in_a_checkout_outside_the_repository
    project = make_project
    checkout = printed(run_ci(project).first, "dir")

    refute_match(%r{\A#{Regexp.escape(project)}(/|\z)}, checkout)
  end

  def test_the_gate_checks_head_when_no_revision_is_given
    project = make_project
    commit_file(project, "marker.txt", "second")
    git(project, "switch", "--quiet", "--create", "elsewhere")
    head = commit_file(project, "marker.txt", "third")
    write_file(project, "marker.txt", "edited")
    output, = run_ci(project)

    assert_equal([head, "third"], [printed(output, "head"), printed(output, "marker")])
  end

  def test_the_gate_checks_the_revision_it_is_given
    project = make_project
    first = git(project, "rev-parse", "HEAD").chomp
    commit_file(project, "marker.txt", "second")
    output, = run_ci(project, first)

    assert_equal([first, "committed"], [printed(output, "head"), printed(output, "marker")])
  end

  def test_a_tag_is_checked_as_the_commit_it_names
    project = make_project
    commit = git(project, "rev-parse", "HEAD").chomp
    git(project, "tag", "--annotate", "--message", "A release", "v1")
    output, = run_ci(project, "v1")

    assert_includes(output, "bin/ci: checking commit #{commit}\n")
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

  def test_a_revision_that_names_a_tree_is_refused
    output, status = run_ci(make_project, "HEAD^{tree}")

    refute_predicate(status, :success?)
    assert_includes(output, "bin/ci: HEAD^{tree} is not a commit in this repository.")
  end

  def test_a_repository_that_cannot_make_a_worktree_is_named
    project = make_project
    write_file(project, ".git/worktrees", "a file where Git keeps a folder")
    output, status = run_ci(project)

    refute_predicate(status, :success?)
    assert_includes(output, "bin/ci: git could not make a worktree of #{git(project, 'rev-parse', 'HEAD').chomp}.")
    refute_includes(output, "mise exec")
  end

  def test_the_checkout_is_removed_after_the_gate_ends
    project = make_project

    assert_checkout_removed(project, run_ci(project).first)
  end
end
