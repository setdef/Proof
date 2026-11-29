# frozen_string_literal: true

require_relative("support/sqlite_every_run")
require "json"

# Checks that every fact of a run turns into a row and back into an equal fact, so a store that keeps the rows loses
# nothing.
class SqliteFactRowsTest < Minitest::Test
  ID = Proof::RunId.parse("20261125-0336-m3d8q")
  private_constant(:ID)

  # docs/contributors/design/sqlite-runs.md, "One row for each fact": a fact is stored as columns or as JSON text,
  # whichever reads back exactly.
  def test_every_fact_comes_back_equal
    SqliteEveryRun::FACTS.each do |fact|
      assert_equal(fact, Proof::Sqlite::FactRows.fact(row_of(fact)), fact.inspect)
    end
  end

  def test_a_row_names_its_run_its_version_and_the_kind_of_fact
    row = Proof::Sqlite::FactRows.row(ID, 3, SqliteEveryRun::PLACED)

    assert_equal(["20261125-0336-m3d8q", 3, "Placed"], row.values_at(:run_id, :version, :kind))
  end

  def test_a_row_keeps_a_time_in_whole_seconds_and_nanoseconds
    row = row_of(Proof::Run::CancelAsked.new(at: Time.at(1_800_000_000, 123_456_789, :nsec)))

    assert_equal([1_800_000_000, 123_456_789], row.values_at(:at_seconds, :at_nanoseconds))
  end

  def test_a_queued_fact_keeps_its_members_in_their_own_columns
    row = row_of(SqliteEveryRun::QUEUED_FOR_TWO_SYSTEMS)

    assert_equal(
      { position: 20, os: '["linux","macos"]', labels: '["GPU","kvm"]', cpus: 4, megabytes: 6144 },
      row.slice(:position, :os, :labels, :cpus, :megabytes)
    )
  end

  def test_a_fact_leaves_the_columns_of_other_facts_empty
    row = row_of(SqliteEveryRun::PLACED)

    assert_equal([nil] * 6, row.values_at(:position, :os, :labels, :cpus, :exit_status, :reason))
  end

  def test_a_time_before_1970_and_after_2262_comes_back_equal
    [Time.at(-1, 999_999_999, :nsec), Time.utc(9999, 12, 31, 23, 59, 59), Time.utc(1)].each do |at|
      assert_equal(at, Proof::Sqlite::FactRows.fact(row_of(Proof::Run::CancelAsked.new(at:))).at)
    end
  end

  def test_a_time_comes_back_in_utc_to_the_nanosecond
    at = Time.new(2026, 11, 25, 4, 36, 0.123456789r, "+01:00")
    back = Proof::Sqlite::FactRows.fact(row_of(Proof::Run::CancelAsked.new(at:))).at

    assert_predicate(back, :utc?)
    assert_equal(at.getutc, back)
    assert_equal(123_456_789, back.nsec)
  end

  def test_a_row_of_an_unknown_kind_is_not_a_fact
    error = assert_raises(Proof::InvalidFactError) { Proof::Sqlite::FactRows.fact(row_of(SqliteEveryRun::STARTED).merge(kind: "Paused")) }

    assert_includes(error.message, "Paused")
  end

  def test_a_row_with_a_missing_member_fails_to_load
    assert_raises(Proof::InvalidFactError) { Proof::Sqlite::FactRows.fact(row_of(SqliteEveryRun::PLACED).merge(host: nil)) }
  end

  def test_a_row_with_os_that_is_not_json_fails_to_load
    assert_raises(Proof::InvalidFactError) { Proof::Sqlite::FactRows.fact(row_of(SqliteEveryRun::QUEUED_FOR_TWO_SYSTEMS).merge(os: "linux")) }
  end

  def test_a_row_with_no_time_fails_to_load
    assert_raises(Proof::InvalidFactError) { Proof::Sqlite::FactRows.fact(row_of(SqliteEveryRun::STARTED).merge(at_seconds: nil)) }
  end

  private def row_of(fact)
    Proof::Sqlite::FactRows.row(ID, 1, fact)
  end
end
