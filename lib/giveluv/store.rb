# frozen_string_literal: true

require "fileutils"
require "json"
require "sqlite3"
require "time"

module Giveluv
  # giveluv's local memory, in one SQLite file: every sync that wrote to
  # Givebutter. The newest one is the watermark an incremental sync starts from.
  class Store
    MIGRATIONS = [
      <<~SQL,
        CREATE TABLE runs (
          id          INTEGER PRIMARY KEY,
          mode        TEXT NOT NULL,
          started_at  TEXT NOT NULL,
          finished_at TEXT NOT NULL,
          months      INTEGER NOT NULL,
          counts      TEXT NOT NULL DEFAULT '{}'
        );
      SQL
      # Syncs no longer have an active window, so the months column goes.
      <<~SQL
        CREATE TABLE runs_without_months (
          id          INTEGER PRIMARY KEY,
          mode        TEXT NOT NULL,
          started_at  TEXT NOT NULL,
          finished_at TEXT NOT NULL,
          counts      TEXT NOT NULL DEFAULT '{}'
        );
        INSERT INTO runs_without_months (id, mode, started_at, finished_at, counts)
          SELECT id, mode, started_at, finished_at, counts FROM runs;
        DROP TABLE runs;
        ALTER TABLE runs_without_months RENAME TO runs;
      SQL
    ].freeze

    Run = Data.define(:mode, :started_at, :finished_at, :counts)

    # Opens the store, yields it, and closes it afterwards. Without a block
    # the caller owns the store and must close it.
    def self.open(path)
      store = new(path)
      return store unless block_given?

      begin
        yield store
      ensure
        store.close
      end
    end

    def initialize(path)
      FileUtils.mkdir_p(File.dirname(path)) unless path == ":memory:"
      @db = SQLite3::Database.new(path)
      @db.results_as_hash = true
      migrate
    end

    def close
      @db.close unless @db.closed?
    end

    def record_run(mode:, started_at:, finished_at:, counts:)
      values = [mode.to_s, stamp(started_at), stamp(finished_at), JSON.generate(counts)]
      @db.execute(<<~SQL, values)
        INSERT INTO runs (mode, started_at, finished_at, counts)
        VALUES (?, ?, ?, ?)
      SQL
    end

    # When the most recent Shelterluv sync began, or nil if there hasn't been
    # one. An import of a donor file is recorded but doesn't count: it read
    # nothing from Shelterluv, so it can't stand in for a sync.
    def last_sync_started_at
      value = @db.get_first_value("SELECT MAX(started_at) FROM runs WHERE mode IN ('full', 'incremental')")
      value && Time.iso8601(value)
    end

    def last_run
      row = @db.get_first_row("SELECT * FROM runs ORDER BY started_at DESC, id DESC LIMIT 1")
      row && Run.new(
        mode: row["mode"].to_sym,
        started_at: Time.iso8601(row["started_at"]),
        finished_at: Time.iso8601(row["finished_at"]),
        counts: JSON.parse(row["counts"])
      )
    end

    private

    def migrate
      version = @db.get_first_value("PRAGMA user_version")
      MIGRATIONS.drop(version).each.with_index(version + 1) do |sql, number|
        @db.transaction do
          @db.execute_batch(sql)
          @db.execute("PRAGMA user_version = #{number}")
        end
      end
    end

    def stamp(time)
      time.getutc.iso8601
    end
  end
end
