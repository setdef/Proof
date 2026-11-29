# frozen_string_literal: true

# The processes that descend from one process, as pgrep lists them, to stop them together.
#
# A process whose parent has exited has another parent by then, so it isn't found. pgrep lists another process's
# children on macOS and Linux alike, one generation for each call. ps lists them too, but on macOS a computer under
# heavy load made one ps of every process wait for half a minute, where pgrep answered in a tenth of a second.
#
# === Examples
#
#   ProcessTree.below(Process.pid).stop
class ProcessTree
  # How many times, and how many seconds apart, stop looks for a process that hasn't ended yet.
  POLLS = 50
  POLL = 0.1
  private_constant(:POLLS, :POLL)

  # The processes that descend from the process +pid+.
  def self.below(pid)
    found = []
    parents = [pid]
    found.concat(parents = children(parents)) until parents.empty?
    new(found)
  end

  # The processes with the IDs +pids+.
  def initialize(pids)
    @pids = pids
  end

  # Sends SIGTERM to each process, and waits up to five seconds for every one of them to end. A process that ended
  # after pgrep listed it gets no signal.
  def stop
    signaled = @pids.select { |pid| signal("TERM", pid) }
    POLLS.times do
      break if signaled.none? { |pid| signal(0, pid) }

      sleep(POLL)
    end
  end

  # The IDs of the processes whose parents are the processes +parents+. pgrep never lists itself.
  def self.children(parents)
    IO.popen(["pgrep", "-P", parents.join(",")], &:read).split.map { |number| Integer(number) }
  end
  private_class_method(:children)

  # Sends +name+ to the process +pid+, and whether it is still there to get it.
  private def signal(name, pid)
    Process.kill(name, pid)
    true
  rescue Errno::ESRCH
    false
  end
end
