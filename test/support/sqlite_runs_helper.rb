# frozen_string_literal: true

require_relative("../test_helper")
require "proof/testing"
require "sequel"
require "tmpdir"

# What the tests of the store of runs on SQLite share: a store over a file in a folder of its own, a second connection
# to the file as another process would have, and the loggers that make a call pause.
module SqliteRunsHelper
  FIXTURES = Proof::Testing::RunFixtures
  public_constant(:FIXTURES)

  # The base of the loggers here and in the tests that use them. Sequel tells a logger about each statement after the
  # statement ran, at `info` when it worked and at `error` when the database refused it.
  class Watcher
    # Ignores a refused statement.
    def error(_statement); end

    # Ignores a slow statement.
    def warn(_statement); end
  end

  # A logger that sleeps after each read. A call that has read is still running when another thread's call reads.
  class Pause < Watcher
    # Pauses after a `SELECT`.
    def info(statement)
      sleep(0.02) if statement.include?("SELECT")
    end
  end

  def setup
    @folder = Dir.mktmpdir("proof-runs")
    @opened = []
  end

  def teardown
    @opened.each(&:close)
    FileUtils.remove_entry(@folder)
  end

  # A store over a file of its own.
  def build_runs
    open_runs(File.join(@folder, "runs-#{@opened.size}.db"))
  end

  # A store over the same file, as after a restart.
  def reopen_runs(runs)
    open_runs(runs.path)
  end

  # A store over a file of its own, with a logger that sleeps after each read, so the contract's two-thread tests
  # overlap their calls.
  def build_runs_pausing_after_reads
    build_runs.tap { |runs| runs.use_logger(Pause.new) }
  end

  # `fact` as the `version`th fact of a run, written through a connection of its own, as another process would.
  def insert(runs, version, fact, id: FIXTURES.id)
    Sequel.sqlite(runs.path) { |database| database[:facts].insert(**Proof::Sqlite::FactRows.row(id, version, fact)) }
  end

  # The number of rows in the file.
  def row_count(runs)
    Sequel.sqlite(runs.path) { |database| database[:facts].count }
  end

  private def open_runs(path)
    Proof::Sqlite::Runs.new(path:).tap { |runs| @opened << runs }
  end
end
