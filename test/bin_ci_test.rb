# frozen_string_literal: true

require_relative("test_helper")
require "open3"
require "rbconfig"
require "tmpdir"

# Checks bin/ci, the one command for the gate before a push: it refuses a BUNDLE_PATH that RuboCop and REUSE would
# read. bin_ci_checkout_test.rb checks the gate it runs.
class BinCiTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  BIN_CI = File.join(ROOT, "bin", "ci")
  # A mise that prints what it was asked to run and then fails the way a failing gate does.
  FAKE_MISE = "#!/bin/sh\necho \"mise $*\"\nexit 7\n"
  private_constant(:ROOT, :BIN_CI, :FAKE_MISE)

  # The output and status of bin/ci run from +dir+, in the environment of a shell that has set the +variables+ and
  # has +path+ as its path, which is the one of a person, not the one of this test run's bundle.
  def run_ci(variables, path:, dir: ROOT)
    Bundler.with_unbundled_env do
      Open3.capture2e(variables.merge([["PATH", path]].to_h), RbConfig.ruby, BIN_CI, chdir: dir)
    end
  end

  # The same, with a mise in front of the real one on the path.
  def run_with_fake_mise(variables, dir: ROOT)
    Dir.mktmpdir("bin-ci-test") do |bin|
      File.write(File.join(bin, "mise"), FAKE_MISE, perm: 0o755)
      run_ci(variables, path: [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR), dir:)
    end
  end

  def test_an_unset_bundle_path_is_refused
    output, status = run_with_fake_mise([["BUNDLE_PATH", nil]].to_h)

    refute_predicate(status, :success?)
    refute_includes(output, "mise exec")
  end

  def test_an_unset_bundle_path_is_refused_with_what_to_set
    output, = run_with_fake_mise([["BUNDLE_PATH", nil]].to_h)

    assert_includes(output, "bin/ci: BUNDLE_PATH is not set.")
    assert_includes(output, "Set it to a folder outside the repository")
  end

  def test_a_bundle_path_inside_the_repository_is_refused
    ["vendor/bundle", ROOT, File.join(ROOT, "tmp", "gems")].each do |inside|
      output, status = run_with_fake_mise([["BUNDLE_PATH", inside]].to_h)

      refute_predicate(status, :success?, inside)
      assert_includes(output, "bin/ci: BUNDLE_PATH is inside the repository", inside)
    end
  end

  def test_a_link_into_the_repository_does_not_hide_a_bundle_inside_it
    Dir.mktmpdir("bin-ci-link") do |dir|
      File.symlink(ROOT, File.join(dir, "link"))
      output, status = run_with_fake_mise([["BUNDLE_PATH", File.join(dir, "link", "gems-here")]].to_h)

      refute_predicate(status, :success?)
      assert_includes(output, "inside the repository")
    end
  end

  def test_an_empty_bundle_path_is_refused
    output, status = run_with_fake_mise([["BUNDLE_PATH", ""]].to_h)

    refute_predicate(status, :success?)
    assert_includes(output, "bin/ci: BUNDLE_PATH is not set.")
  end
end
