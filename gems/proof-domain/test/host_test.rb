# frozen_string_literal: true

require_relative("support/pool")
require_relative("test_helper")

# Checks what a host is: its capacity, what it could ever have free, and what it keeps for a person.
class HostTest < Minitest::Test
  include Pool

  # Glossary, "capacity": "A host's capacity is the most that any of its
  # runners reports, of each."
  def test_a_hosts_capacity_is_the_most_any_runner_reports_of_each
    pc = host("pc", runner("pc-windows", has: [16, "8GB"]), runner("pc-wsl", has: [4, "64GB"]))

    assert_equal(size(16, "64GB"), pc.capacity)
  end

  # A host with no runners has nothing.
  def test_a_host_with_no_runners_has_no_capacity
    assert_equal(Proof::Resources.new(cpus: 0, megabytes: 0), host("nuc").capacity)
  end

  # Server design, "Placement": "Judge each host by what it could ever have
  # free, within its runner's capacity", which keeps the memory share and,
  # with nobody active, none of the CPUs.
  def test_what_a_host_could_ever_have_keeps_only_the_memory_share
    windows = runner("pc-windows", has: [16, "64GB"])
    wsl = runner("pc-wsl", has: [16, "8GB"])
    pc = host("pc", windows, wsl, share: size(4, "16GB"), active: true)

    assert_equal(size(16, "48GB"), pc.ever_on(windows))
    assert_equal(size(16, "8GB"), pc.ever_on(wsl))
  end

  # Glossary, "share": "The memory is free always ... and the CPUs are free
  # while a person is active".
  def test_a_host_keeps_its_share_by_whether_a_person_is_active
    assert_equal(size(2, "4GB"), host("nuc", share: size(2, "4GB"), active: true).kept)
    assert_equal(Proof::Resources.new(cpus: 0, megabytes: 4096), host("nuc", share: size(2, "4GB")).kept)
  end

  # Each value a host holds is checked.
  def test_a_host_with_a_value_of_the_wrong_kind_is_refused
    names = [nil, "", " ", "\t", :nuc].map { |name| { name: } }
    bad = [*names, { share: "4GB" }, { person_active: 1 }]

    bad.each { |values| assert_raises(Proof::InvalidHostError) { Proof::Host.new(**good_values, **values) } }
  end

  # The message for a name says what a name is and gives one that works.
  def test_the_message_for_a_blank_name_says_what_a_name_is
    error = assert_raises(Proof::InvalidHostError) { Proof::Host.new(**good_values, name: " ") }

    assert_equal(
      "a host's name is text with at least one character that isn't white space, such as nuc, not \" \"",
      error.message
    )
  end

  # A host's runners are an Array of runners, and two runners of one host have
  # different names.
  def test_a_host_with_runners_of_the_wrong_kind_is_refused
    twice = [runner("nuc-linux"), runner("nuc-linux")]
    bad = [{ runners: [nil] }, { runners: twice }, { runners: Set[runner("nuc-linux")] }]

    bad.each { |values| assert_raises(Proof::InvalidHostError) { Proof::Host.new(**good_values, **values) } }
  end

  # A host keeps a frozen copy of its name, so a change to the string it was
  # given doesn't rename it.
  def test_a_host_keeps_a_frozen_copy_of_its_name
    given = +"nuc"

    assert_predicate(host(given).name, :frozen?)
    assert_predicate(host(given), :frozen?)
  end

  # A host keeps its own copy of its runners.
  def test_a_host_keeps_a_frozen_copy_of_its_runners
    given = [runner("nuc-linux")]
    nuc = host("nuc", *given)
    given << runner("nuc-wsl")

    assert_equal(1, nuc.runners.size)
    assert_predicate(nuc.runners, :frozen?)
  end

  private def good_values
    { name: "nuc", share: size(2, "4GB"), person_active: false, runners: [] }
  end
end
