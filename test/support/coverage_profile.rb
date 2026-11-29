# frozen_string_literal: true

require "simplecov"

# The coverage the gate demands, which the test helper starts in every test process.
SimpleCov.profiles.define(:proof) do
  # A deprecated SimpleCov setting raises instead of warning.
  deprecations(:raise)
  cover("lib/**/*.rb")
  cover("gems/*/lib/**/*.rb")
  cover("tasks/critic_faults.rb")
  cover("tasks/critic_gem.rb")
  cover("tasks/doc_examples.rb")
  cover("tasks/gate_time_limit.rb")
  cover("tasks/process_tree.rb")
  cover("tasks/release_version.rb")
  cover("tasks/steep_loads.rb")
  cover("tasks/doc_examples/**/*.rb")
  cover("tasks/ruby_doc_comments.rb")
  enable_coverage(:branch)
  minimum_coverage(line: 100, branch: 100)
  coverage(:line) { minimum(100, per: :file) }
  coverage(:branch) { minimum(100, per: :file) }
  # Merging would add the coverage of an earlier run, named differently, to this
  # run's, and report lines no test in this run executes. A parallel run is the
  # exception: each worker holds a slice of the suite, so the run's coverage is
  # the merge of the workers' slices. rake test:ruby deletes the earlier
  # resultsets before it starts the workers.
  merging(ENV.key?("TEST_ENV_NUMBER"))
  refuse_coverage_drop
end
