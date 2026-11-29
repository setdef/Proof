# frozen_string_literal: true

require_relative("bin_ci_fixtures")

# Checks what bin/ci stops: everything the gate started when bin/ci is stopped while its gate runs, and whatever the
# gate leaves running when it ends.
class BinCiStopTest < Minitest::Test
  include BinCiFixtures

  def test_the_checkout_is_removed_when_bin_ci_is_stopped
    project, output, = stopped_run

    assert_checkout_removed(project, output)
  end

  def test_everything_the_gate_started_is_stopped_with_bin_ci
    _, _, child = stopped_run

    assert(eventually? { !running?(child) }, "The gate's child process is still running.")
  end

  def test_a_process_the_gate_leaves_running_is_stopped_when_the_gate_ends
    leftover = File.join(temporary_folder, "leftover")
    run_ci(make_project, BIN_CI_TEST_LEFTOVER: leftover)

    assert(eventually?(seconds: 5) { !running?(Integer(File.read(leftover))) }, "The process the gate left is running.")
  end

  private def running?(process_id)
    Process.kill(0, process_id)
    true
  rescue Errno::ESRCH
    false
  end

  # The output of bin/ci in a new project after it was sent SIGTERM while its gate was running, and the process ID of
  # the child that the gate had started. The gate is the fake mise that writes the child's process ID to a file.
  private def stopped_run
    project = make_project
    started = File.join(temporary_folder, "started")
    pid, log = start_ci(project, BIN_CI_TEST_STARTED: started)

    assert(eventually? { File.exist?(started) }, "The gate did not start.")
    Process.kill("TERM", pid)

    assert(eventually? { Process.wait(pid, Process::WNOHANG) }, "bin/ci did not end.")
    [project, File.read(log), Integer(File.read(started))]
  end
end
