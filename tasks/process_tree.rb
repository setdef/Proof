# frozen_string_literal: true

# The processes that descend from one process, as ps lists them at one moment, to stop them together.
#
# A process whose parent has exited has another parent by then, so it isn't found. ps is the one way to list another
# process's children that macOS and Linux share.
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
    new(descendants(pid, table))
  end

  # The processes with the IDs +pids+.
  def initialize(pids)
    @pids = pids
  end

  # Sends SIGTERM to each process, and waits up to five seconds for every one of them to end. A process that ended
  # after ps listed it, as ps itself has, gets no signal.
  def stop
    signaled = @pids.select { |pid| signal("TERM", pid) }
    POLLS.times do
      break if signaled.none? { |pid| signal(0, pid) }

      sleep(POLL)
    end
  end

  # Each process's ID and its parent's ID, as ps lists them.
  def self.table
    IO.popen(%w[ps -A -o pid= -o ppid=], &:read).lines.map { |line| line.split.map { |number| Integer(number) } }
  end
  private_class_method(:table)

  # The IDs of the processes that descend from the process +pid+, in +table+, a list of ID and parent ID pairs.
  def self.descendants(pid, table)
    children = table.filter_map { |child, parent| child if parent == pid }
    children + children.flat_map { |child| descendants(child, table) }
  end
  private_class_method(:descendants)

  # Sends +name+ to the process +pid+, and whether it is still there to get it.
  private def signal(name, pid)
    Process.kill(name, pid)
    true
  rescue Errno::ESRCH
    false
  end
end
