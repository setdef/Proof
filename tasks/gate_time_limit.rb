# frozen_string_literal: true

require "rake"
require_relative("process_tree")

# Runs the checks of the gate at once, and ends the gate when they run past a time limit.
#
# A check can crash in a way that leaves it waiting forever, as Steep's type checker does when one of the workers it
# forks dies, and Rake waits for a task with no limit. This class invokes each check in a thread of its own and waits
# for all of them. When the limit runs out first, it stops every process the checks started, and aborts with a line
# that lists each check still running. Rake's multitask also runs its prerequisites at once, but it can't say which of
# them are still running.
#
# This class counts ticks of waiting against the limit rather than reading a clock. On macOS, Ruby's monotonic clock
# goes on counting while the computer sleeps, so a gate running on a computer that slept for longer than the limit
# would end the moment the computer woke.
#
# === Examples
#
#   GateTimeLimit.new(15).invoke(%w[test:ruby steep])
#   # aborts, if steep runs past 15 minutes, with
#   # "The gate's time limit of 15 minutes ran out before these checks finished: steep"
class GateTimeLimit
  # A limit of +minutes+, counted in ticks of +tick+ seconds each.
  def initialize(minutes, tick: 1)
    @minutes = minutes
    @tick = tick
  end

  # Invokes the Rake tasks named +names+ at once, and waits for all of them. Then raises the error of the first one, in
  # the order of +names+, that failed. Aborts, naming each one still running, when they haven't all finished within the
  # limit.
  def invoke(names)
    finished = Thread::Queue.new
    checks = names.map { |name| start(name, finished) }
    running = names - ended(finished, names.size)
    give_up(running) unless running.empty?
    checks.each(&:value)
  end

  # Stops every process that this one started, then aborts with the line that lists the checks still +running+. A
  # process left running would outlive the gate, and would hold the gate's output open, so that whatever reads it would
  # go on waiting. A stopped process can print a great deal as it ends, as Steep's workers do, so this prints the line
  # after they have ended, where a contributor reads it, and prints it even when the processes can't be stopped.
  private def give_up(running)
    ProcessTree.below(Process.pid).stop
  ensure
    abort(message(running))
  end

  # A thread that invokes the task named +name+, and puts the name in +finished+ when the task ends, however it ends.
  private def start(name, finished)
    Thread.new do
      Thread.current.report_on_exception = false
      Rake::Task[name].invoke
    ensure
      finished << name
    end
  end

  # The names of the checks that end within the limit, out of +count+. A tick that a check ends cuts short counts as a
  # whole one, so the limit can run out up to +count+ ticks early.
  private def ended(finished, count)
    names = []
    (@minutes * 60 / @tick).ceil.times do
      break if names.size == count

      name = finished.pop(timeout: @tick)
      names << name if name
    end
    names
  end

  # The line that lists the checks still +running+, and what to do next.
  private def message(running)
    <<~MESSAGE
      The gate's time limit of #{@minutes} minutes ran out before these checks finished: #{running.join(', ')}
      A check that runs this long has crashed or hung, or the computer is too busy to run it.
      Run each one alone, as in `bundle exec rake #{running.first}`, to see which.
    MESSAGE
  end
end
