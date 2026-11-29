# frozen_string_literal: true

require "rdoc/task"
require_relative("tasks/gate_time_limit")

RDoc::Task.new do |rdoc|
  rdoc.rdoc_dir = ENV.fetch("RDOC_OUTPUT", "tmp/rdoc")
  # The documentation lives in sig/**/*.rbs, which RDoc reads only as input.
  rdoc.rdoc_files.include("lib/**/*.rb", "sig/**/*.rbs", "gems/*/lib/**/*.rb", "gems/*/sig/**/*.rbs")
end

# Import shared quality tasks (owned by ruby_quality) plus per-repo tasks.
Dir.glob("tasks/**/*.rake").each { |r| import(r) }

# The checks of the gate, and never a fixer. They are independent, so they run at once, each on the cores it needs, and
# the longest one sets the time.
GATE_CHECKS = %w[
  bundle:frozen
  test:ruby
  rubocop
  rubycritic
  steep
  steep:loads
  reuse:lint
  rdoc:coverage
  docs:placement
  docs:examples
  usage:lint
  usage:references
].freeze
# How long the checks may run before the gate stops them, in minutes: far longer than any of them takes on a busy
# computer, and short enough that CI, which ends a job at 20 minutes, shows which check stopped answering.
GATE_MINUTES = 15

desc "Run every check of the gate at once, and stop them after #{GATE_MINUTES} minutes: tests, RuboCop, Steep, " \
  "RubyCritic, REUSE, RDoc coverage, docs, CLI spec"
task :default do
  GateTimeLimit.new(GATE_MINUTES).invoke(GATE_CHECKS)
end
