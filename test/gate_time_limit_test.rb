# frozen_string_literal: true

require_relative("test_helper")
require "open3"
require "rake"
require "rbconfig"
require "tmpdir"
require_relative("../tasks/gate_time_limit")

# Checks that the gate runs its checks at once and ends, naming each check still running, when they run past its time
# limit.
class GateTimeLimitTest < Minitest::Test
  LIMIT = File.expand_path("../tasks/gate_time_limit.rb", __dir__)
  private_constant(:LIMIT)

  # Runs the block with a Rake application of its own, so the tasks a test defines go when it ends.
  def with_tasks
    before = Rake.application
    Rake.application = Rake::Application.new
    yield
  ensure
    Rake.application = before
  end

  # A limit that runs out after about a twentieth of a second.
  def short_limit
    GateTimeLimit.new(0.001, tick: 0.01)
  end

  def test_every_check_runs_and_the_gate_goes_on_when_they_finish_in_time
    ran = Thread::Queue.new
    with_tasks do
      %w[first second].each { |name| Rake::Task.define_task(name) { ran << name } }
      GateTimeLimit.new(1, tick: 0.01).invoke(%w[first second])
    end

    finished = Array.new(ran.size) { ran.pop }

    assert_equal(%w[first second], finished.sort)
  end

  def test_a_check_still_running_at_the_limit_ends_the_gate_with_a_line_that_names_it
    release = Thread::Queue.new
    with_tasks do
      Rake::Task.define_task("stuck") { release.pop }
      Rake::Task.define_task("quick") { nil }
      # Long enough that the check that ends at once has ended, however busy the computer is.
      limit = GateTimeLimit.new(0.01, tick: 0.05)
      _, error = capture_io { assert_raises(SystemExit) { limit.invoke(%w[stuck quick]) } }

      assert_includes(error, "The gate's time limit of 0.01 minutes ran out before these checks finished: stuck\n")
    end
  ensure
    release << :done
  end

  def test_the_gate_ends_with_a_status_other_than_0_and_says_how_to_run_the_check_alone
    release = Thread::Queue.new
    with_tasks do
      Rake::Task.define_task("stuck") { release.pop }
      error = nil
      _, said = capture_io { error = assert_raises(SystemExit) { short_limit.invoke(%w[stuck]) } }

      refute_predicate(error, :success?)
      assert_includes(said, "bundle exec rake stuck")
    end
  ensure
    release << :done
  end

  # A process stopped at the limit prints what it was doing as it ends, as Steep's workers do, and the line that names
  # the checks has to come after it, where a contributor reads it.
  def test_the_line_comes_once_the_processes_it_stopped_have_ended
    Dir.mktmpdir("gate-time-limit-test") do |dir|
      said = File.join(dir, "said")
      with_tasks do
        slow = Process.spawn("sh", "-c", "trap 'sleep 0.3; echo ending > #{said}; exit 1' TERM; sleep 20 & wait")
        Rake::Task.define_task("waiting") { Process.wait(slow) }

        capture_io { assert_raises(SystemExit) { short_limit.invoke(%w[waiting]) } }
      end

      assert_path_exists(said)
    end
  end

  def test_a_process_that_a_check_still_running_started_is_stopped_at_the_limit
    ended = Thread::Queue.new
    with_tasks do
      sleeper = Process.spawn("sleep", "20")
      Rake::Task.define_task("waiting") { ended << Process.wait2(sleeper).last }

      capture_io { assert_raises(SystemExit) { short_limit.invoke(%w[waiting]) } }
    end
    status = ended.pop(timeout: 5)

    assert_equal(Signal.list["TERM"], status&.termsig)
  end

  def test_a_check_that_fails_fails_the_gate_once_the_others_have_finished
    finished = Thread::Queue.new
    with_tasks do
      Rake::Task.define_task("failing") { raise(ArgumentError, "failing broke") }
      Rake::Task.define_task("slow") do
        sleep(0.05)
        finished << "slow"
      end
      error = assert_raises(ArgumentError) { GateTimeLimit.new(1, tick: 0.01).invoke(%w[failing slow]) }

      assert_equal(["failing broke", 1], [error.message, finished.size])
    end
  end

  # The output and status of +rake+ in a new folder whose Rakefile has +source+, and how many seconds it took to end
  # and close its output.
  def rake_with(source)
    Dir.mktmpdir("gate-time-limit-test") do |root|
      File.write(File.join(root, "Rakefile"), source)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      output, status = Open3.capture2e(RbConfig.ruby, "-rbundler/setup", "-S", "rake", chdir: root)
      [output, status, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
    end
  end

  def test_rake_ends_at_the_limit_while_a_check_waits_on_a_process_that_never_ends
    output, status, seconds = rake_with(<<~RUBY)
      require(#{LIMIT.inspect})
      task(:hung) { sh("sleep 20") }
      task(:default) { GateTimeLimit.new(0.01, tick: 0.05).invoke(%w[hung]) }
    RUBY

    refute_predicate(status, :success?, output)
    assert_includes(output, "before these checks finished: hung\n")
    assert_operator(seconds, :<, 15)
  end
end
