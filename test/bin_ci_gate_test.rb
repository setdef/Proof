# frozen_string_literal: true

require_relative("git_fixtures")
require "etc"

# Checks how bin/ci hands the gate to mise: where it runs, at what priority, and with how many test processes.
class BinCiGateTest < Minitest::Test
  include GitFixtures

  BIN_CI = File.expand_path("../bin/ci", __dir__)
  # A mise that prints what it was asked to run, and where, and the environment of the gate. It then fails the way a
  # failing gate does.
  FAKE_MISE = <<~SH
    #!/bin/sh
    echo "mise $*"
    echo "trusted=$MISE_TRUSTED_CONFIG_PATHS"
    echo "dir=$(pwd -P)"
    echo "workers=$PARALLEL_TEST_PROCESSORS"
    echo "nice=$(ps -o ni= -p $$ | tr -d " ")"
    exit 7
  SH
  private_constant(:BIN_CI, :FAKE_MISE)

  # A new repository that has its own copy of bin/ci.
  def make_project
    project = make_repository
    write_file(project, "bin/ci", File.read(BIN_CI))
    File.chmod(0o755, File.join(project, "bin", "ci"))
    commit_all(project)
    project
  end

  # The output and status of bin/ci in a new repository, run in a shell that has a fake mise in front of the +path+, a
  # BUNDLE_PATH outside the repository, and the +named+ variables.
  def run_ci(path: nil, **named)
    mise = temporary_folder
    File.write(File.join(mise, "mise"), FAKE_MISE, perm: 0o755)
    path ||= [mise, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
    environment = variables(PATH: path, BUNDLE_PATH: File.join(temporary_folder, "bundle"), **named)
    Bundler.with_unbundled_env do
      Open3.capture2e(environment, RbConfig.ruby, File.join(make_project, "bin", "ci"), chdir: temporary_folder)
    end
  end

  def printed(output, name)
    output[/^#{name}=(.*)$/, 1]
  end

  def test_the_gate_runs_through_mise_and_ends_with_its_status
    output, status = run_ci

    assert_equal(7, status.exitstatus)
    assert_includes(output, "mise exec -- bundle exec rake\n")
  end

  def test_mise_trusts_the_configuration_of_the_checkout
    output, = run_ci

    assert_equal(printed(output, "dir"), printed(output, "trusted"))
  end

  def test_the_gate_runs_at_a_lower_priority_than_bin_ci_started_with
    output, = run_ci
    started_with = Process.getpriority(Process::PRIO_PROCESS, 0)

    # The lowest priority is 19 on Linux and 20 on macOS, so a run that already has a low one may end up higher.
    assert_operator(Integer(printed(output, "nice"), 10), :>=, [started_with + 10, 19].min)
  end

  def test_a_computer_without_mise_is_told_to_install_it
    folder = temporary_folder
    File.symlink(IO.popen(%w[which git], &:read).chomp, File.join(folder, "git"))
    output, status = run_ci(path: folder)

    refute_predicate(status, :success?)
    assert_includes(output, "mise is not installed.")
  end

  def test_the_gate_starts_half_as_many_test_processes_as_there_are_processors
    output, = run_ci

    assert_equal([Etc.nprocessors / 2, 1].max.to_s, printed(output, "workers"))
  end

  def test_a_number_of_test_processes_that_is_set_is_kept
    output, = run_ci(PARALLEL_TEST_PROCESSORS: 3)

    assert_equal("3", printed(output, "workers"))
  end
end
