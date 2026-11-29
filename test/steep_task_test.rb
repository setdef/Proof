# frozen_string_literal: true

require_relative("test_helper")
require "open3"
require "rbconfig"
require "tmpdir"

# Checks that +rake steep:check+ gives Steep as many workers as the gate gives the tests, and leaves Steep its own
# number when the gate gives none. It runs the task with a fake bundle, which prints what it was asked to run.
class SteepTaskTest < Minitest::Test
  TASKS = File.expand_path("../tasks/shared/steep.rake", __dir__)
  FAKE_BUNDLE = "#!/bin/sh\necho \"ran bundle $*\"\n"
  private_constant(:TASKS, :FAKE_BUNDLE)

  # What +rake steep:check+ prints with PARALLEL_TEST_PROCESSORS set to +processors+, or unset when it is nil.
  def steep_check_with(processors)
    Dir.mktmpdir("steep-task-test") do |root|
      File.write(File.join(root, "Rakefile"), "load(#{TASKS.inspect})\n")
      File.write(File.join(root, "bundle"), FAKE_BUNDLE, perm: 0o755)
      path = [root, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
      environment = [["PATH", path], ["PARALLEL_TEST_PROCESSORS", processors]].to_h
      command = [RbConfig.ruby, "-rbundler/setup", "-S", "rake", "steep:check"]
      output, status = Open3.capture2e(environment, *command, chdir: root)

      assert_predicate(status, :success?, output)
      output
    end
  end

  def test_steep_gets_as_many_workers_as_the_gate_gives_the_tests
    assert_includes(steep_check_with("3"), "ran bundle exec steep check --jobs=3\n")
  end

  def test_steep_keeps_its_own_number_of_workers_when_the_gate_gives_none
    [nil, ""].each do |processors|
      assert_includes(steep_check_with(processors), "ran bundle exec steep check\n", processors.inspect)
    end
  end
end
