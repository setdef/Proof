# frozen_string_literal: true

require_relative("bin_ci_fixtures")
require "etc"

# Checks how bin/ci hands the gate to mise: where it runs, at what priority, and with how many test processes.
class BinCiGateTest < Minitest::Test
  include BinCiFixtures

  def test_the_gate_runs_through_mise_and_ends_with_its_status
    output, status = run_ci(make_project)

    assert_equal(7, status.exitstatus)
    assert_includes(output, "mise exec -- bundle exec rake\n")
  end

  def test_a_gate_that_a_signal_ends_gives_bin_ci_the_status_a_shell_gives_it
    _, status = run_ci(make_project, BIN_CI_TEST_SIGNALLED: 1)

    assert_equal(Signal.list["KILL"] + 128, status.exitstatus)
  end

  def test_mise_trusts_the_configuration_of_the_checkout
    project = make_project
    output, = run_ci(project)

    assert_equal(printed(output, "dir"), printed(output, "trusted"))
    refute_equal(project, printed(output, "trusted"))
  end

  def test_the_gate_runs_at_a_lower_priority_than_bin_ci_started_with
    output, = run_ci(make_project)
    started_with = Process.getpriority(Process::PRIO_PROCESS, 0)

    # The lowest priority is 19 on Linux and 20 on macOS, so a run that already has a low one may end up higher.
    assert_operator(Integer(printed(output, "nice"), 10), :>=, [started_with + 10, 19].min)
  end

  def test_a_computer_without_mise_is_told_to_install_it
    folder = temporary_folder
    File.symlink(IO.popen(%w[which git], &:read).chomp, File.join(folder, "git"))
    output, status = run_ci(make_project, path: folder)

    refute_predicate(status, :success?)
    assert_includes(output, "mise is not installed.")
  end

  def test_a_computer_without_git_is_told_to_install_it
    folder = temporary_folder
    %w[nice true].each { |name| File.symlink(IO.popen(["which", name], &:read).chomp, File.join(folder, name)) }
    File.symlink(File.join(folder, "true"), File.join(folder, "mise"))
    output, status = run_ci(make_project, path: folder)

    refute_predicate(status, :success?)
    assert_includes(output, "git is not installed.")
  end

  def test_the_gate_starts_half_as_many_test_processes_as_there_are_processors
    output, = run_ci(make_project)

    assert_equal([Etc.nprocessors / 2, 1].max.to_s, printed(output, "workers"))
  end

  # Bundler reads a relative BUNDLE_PATH from the folder of the Gemfile, which for the gate is the checkout.
  def test_the_gate_gets_the_bundle_path_that_bin_ci_checked
    project = make_project
    output, = run_ci(project, BUNDLE_PATH: "../bundle-beside-the-project")

    assert_equal(File.join(File.dirname(project), "bundle-beside-the-project"), printed(output, "bundle"))
  end

  def test_a_number_of_test_processes_that_is_set_is_kept
    output, = run_ci(make_project, PARALLEL_TEST_PROCESSORS: 3)

    assert_equal("3", printed(output, "workers"))
  end
end
