# frozen_string_literal: true

require_relative("room")
require_relative("wait_check")

module Proof
  module RunnerChoice
    def self.first(queued, hosts, holding)
      queued.each do |run|
        found = best(run.queued, hosts, holding)
        return chosen(run, found) if found
      end
      nil
    end

    def self.chosen(run, pair)
      # Steep reads a splat in an Array literal as a list, so the three are named here, where it can see the tuple.
      host, runner = pair
      [run, host, runner]
    end

    def self.best(queued, hosts, holding)
      fitting = WaitCheck.pairs_of(queued, hosts).select { |pair| WaitCheck.verdict(queued, pair, holding) == :fits }
      # The emptiest runner goes first, so runs spread out and each host keeps the most room for a person.
      fitting.min_by { |pair| emptiest_first(pair, holding) }
    end

    def self.emptiest_first(pair, holding)
      host, runner = pair
      free = Room.free_on(host, runner, holding)
      [-free.megabytes, -free.cpus, runner.name, host.name]
    end
    private_class_method(:chosen)
  end
  private_constant(:RunnerChoice)
end
