# frozen_string_literal: true

require_relative("support/pool")
require_relative("test_helper")

# Checks how room counts what a host and its runners have free from the runs they hold.
class RoomTest < Minitest::Test
  include Pool

  ROOM = Proof.const_get(:Room)
  private_constant(:ROOM)

  # Server design, "Placement": "Count CPUs and memory per host, summing every
  # runner on it".
  def test_runs_on_every_runner_of_a_host_count_against_it
    windows = runner("pc-windows", has: [16, "64GB"])
    wsl = runner("pc-wsl", has: [16, "64GB"])
    runs = [holding("aaaaa", "pc", "pc-wsl", asks: [4, "8GB"])]

    assert_equal(size(12, "56GB"), ROOM.free_on(host("pc", windows, wsl), windows, runs))
  end

  # Server design, "Placement": "Two runners on one host must never be offered
  # the host's resources twice."
  def test_runs_on_two_runners_add_up
    windows = runner("pc-windows", has: [16, "64GB"])
    wsl = runner("pc-wsl", has: [16, "64GB"])
    on_wsl = holding("aaaaa", "pc", "pc-wsl", asks: [4, "4GB"])
    runs = [on_wsl, holding("bbbbb", "pc", "pc-windows", asks: [6, "4GB"], position: 2)]

    assert_equal(6, ROOM.free_on(host("pc", windows, wsl), wsl, runs).cpus)
  end

  # Server design, "Placement": "A run must fit its runner's capacity as well
  # as its host's free resources."
  def test_a_runner_with_less_than_its_host_gives_no_more_than_it_has
    windows = runner("pc-windows", has: [16, "64GB"])
    wsl = runner("pc-wsl", has: [16, "8GB"])

    assert_equal(size(16, "8GB"), ROOM.free_on(host("pc", windows, wsl), wsl, []))
  end

  # A runner's own runs count against its capacity, so WSL can't take two runs
  # that together need more memory than WSL has.
  def test_a_runners_own_runs_count_against_its_capacity
    wsl = runner("pc-wsl", has: [16, "8GB"])
    pc = host("pc", runner("pc-windows", has: [16, "64GB"]), wsl)

    assert_equal(size(14, "2GB"), ROOM.free_on(pc, wsl, [holding("aaaaa", "pc", "pc-wsl", asks: [2, "6GB"])]))
  end

  # Server design, "Placement": "A host keeps its memory share free always".
  def test_a_host_keeps_its_memory_share_with_nobody_active
    nuc_linux = runner("nuc-linux", has: [8, "32GB"])
    nuc = host("nuc", nuc_linux, share: size(2, "4GB"))

    assert_equal(size(8, "28GB"), ROOM.free_on(nuc, nuc_linux, []))
  end

  # Server design, "Placement": a host keeps "its CPU share free while a
  # person is active".
  def test_a_host_keeps_its_cpu_share_while_a_person_is_active
    nuc_linux = runner("nuc-linux", has: [8, "32GB"])
    nuc = host("nuc", nuc_linux, share: size(2, "4GB"), active: true)

    assert_equal(size(6, "28GB"), ROOM.free_on(nuc, nuc_linux, []))
  end

  # What is free never goes below zero, even when runs and the share together
  # take more than the host has.
  def test_what_is_free_never_goes_below_zero
    nuc_linux = runner("nuc-linux", has: [2, "4GB"])
    nuc = host("nuc", nuc_linux, share: size(2, "4GB"), active: true)

    none = Proof::Resources.new(cpus: 0, megabytes: 0)

    assert_equal(none, ROOM.free_on(nuc, nuc_linux, [holding("aaaaa", "nuc", "nuc-linux")]))
  end

  # Runs on another host, or by a runner that is no longer this host's, hold
  # nothing here. Server design, "Runs and their records": a lost run's
  # resources stay held "until the runner reports that the run's processes
  # ended, or the runner is revoked".
  def test_only_runs_on_this_hosts_runners_count
    nuc_linux = runner("nuc-linux")
    runs = [holding("aaaaa", "pc", "nuc-linux"), holding("bbbbb", "nuc", "nuc-old", position: 2)]

    assert_empty(ROOM.holding(host("nuc", nuc_linux), runs))
  end

  # A queued run is placed nowhere, so it holds nothing.
  def test_a_queued_run_holds_nothing
    assert_empty(ROOM.holding(host("nuc", runner("nuc-linux")), [run_of(queued)]))
  end
end
