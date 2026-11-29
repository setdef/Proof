# frozen_string_literal: true

require_relative("resources")

module Proof
  module Room
    def self.holding(host, runs, names = host.runners.map(&:name))
      runs.select { |run| run.placement&.on?(host.name, names) }
    end

    def self.free_on(host, runner, runs)
      on_host = free(host.capacity, holding(host, runs), host.kept)
      on_host.least(free(runner.capacity, holding(host, runs, [runner.name])))
    end

    def self.free(from, runs, kept = Resources.none)
      requests = runs.map { |run| run.queued.resources }
      requests.push(kept).reduce(from, :minus)
    end
    private_class_method(:free)
  end
  private_constant(:Room)
end
