# frozen_string_literal: true

require_relative("bin_ci_fixtures")

# Checks bin/ci, the one command for the gate before a push: it refuses a BUNDLE_PATH that RuboCop and REUSE would
# read. bin_ci_checkout_test.rb and bin_ci_gate_test.rb check the gate it runs.
class BinCiTest < Minitest::Test
  include BinCiFixtures

  def test_an_unset_bundle_path_is_refused
    output, status = run_ci(make_project, BUNDLE_PATH: nil)

    refute_predicate(status, :success?)
    refute_includes(output, "mise exec")
  end

  def test_an_unset_bundle_path_is_refused_with_what_to_set
    output, = run_ci(make_project, BUNDLE_PATH: nil)

    assert_includes(output, "bin/ci: BUNDLE_PATH is not set.")
    assert_includes(output, "Set it to a folder outside the repository")
  end

  def test_a_bundle_path_inside_the_repository_is_refused
    project = make_project
    ["vendor/bundle", project, File.join(project, "tmp", "gems")].each do |inside|
      output, status = run_ci(project, BUNDLE_PATH: inside)

      refute_predicate(status, :success?, inside)
      assert_includes(output, "bin/ci: BUNDLE_PATH is inside the repository", inside)
    end
  end

  def test_a_link_into_the_repository_does_not_hide_a_bundle_inside_it
    project = make_project
    link = File.join(temporary_folder, "link")
    File.symlink(project, link)
    output, status = run_ci(project, BUNDLE_PATH: File.join(link, "gems-here"))

    refute_predicate(status, :success?)
    assert_includes(output, "inside the repository")
  end

  def test_an_empty_bundle_path_is_refused
    output, status = run_ci(make_project, BUNDLE_PATH: "")

    refute_predicate(status, :success?)
    assert_includes(output, "bin/ci: BUNDLE_PATH is not set.")
  end
end
