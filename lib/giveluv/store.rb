# frozen_string_literal: true

require "fileutils"
require "json"
require "sqlite3"
require "time"

module Giveluv
  # giveluv's local memory, in one SQLite file. It holds two things:
  #
  # * `runs`: every sync that wrote to Givebutter. The newest successful one
  #   is the watermark an incremental sync starts from.
  # * `contacts`: a ledger of the Givebutter contacts giveluv created, and
  #   whether it created each one active or inactive. `--force` only ever
  #   activates contacts found here.
  class Store
    MIGRATIONS = [
      <<~SQL
        CREATE TABLE runs (
          id          INTEGER PRIMARY KEY,
          mode        TEXT NOT NULL,
          started_at  TEXT NOT NULL,
          finished_at TEXT NOT NULL,
          months      INTEGER NOT NULL,
          forced      INTEGER NOT NULL DEFAULT 0,
          counts      TEXT NOT NULL DEFAULT '{}'
        );
        CREATE TABLE contacts (
          shelterluv_id TEXT PRIMARY KEY,
          givebutter_id TEXT NOT NULL,
          email         TEXT NOT NULL,
          status        TEXT NOT NULL CHECK (status IN ('active', 'inactive')),
          created_at    TEXT NOT NULL,
          updated_at    TEXT NOT NULL
        );
        CREATE INDEX contacts_givebutter_id ON contacts (givebutter_id);
      SQL
    ].freeze

    Run = Data.define(:mode, :started_at, :finished_at, :months, :forced, :counts)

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

    def record_run(mode:, started_at:, finished_at:, months:, forced:, counts:)
      values = [mode.to_s, stamp(started_at), stamp(finished_at), months, forced ? 1 : 0, JSON.generate(counts)]
      @db.execute(<<~SQL, values)
        INSERT INTO runs (mode, started_at, finished_at, months, forced, counts)
        VALUES (?, ?, ?, ?, ?, ?)
      SQL
    end

    # When the most recent sync began, or nil if there hasn't been one.
    def last_sync_started_at
      value = @db.get_first_value("SELECT MAX(started_at) FROM runs")
      value && Time.iso8601(value)
    end

    def last_run
      row = @db.get_first_row("SELECT * FROM runs ORDER BY started_at DESC, id DESC LIMIT 1")
      row && Run.new(
        mode: row["mode"].to_sym,
        started_at: Time.iso8601(row["started_at"]),
        finished_at: Time.iso8601(row["finished_at"]),
        months: row["months"],
        forced: row["forced"] == 1,
        counts: JSON.parse(row["counts"])
      )
    end

    # Adds a contact giveluv created to the ledger, or updates its status.
    def record_contact(shelterluv_id:, givebutter_id:, email:, status:, at: Time.now)
      values = [shelterluv_id.to_s, givebutter_id.to_s, email, status.to_s, stamp(at), stamp(at)]
      @db.execute(<<~SQL, values)
        INSERT INTO contacts (shelterluv_id, givebutter_id, email, status, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (shelterluv_id) DO UPDATE SET
          givebutter_id = excluded.givebutter_id,
          email         = excluded.email,
          status        = excluded.status,
          updated_at    = excluded.updated_at
      SQL
    end

    # True when giveluv created this Givebutter contact as inactive and has
    # not activated it since.
    def inactive?(givebutter_id)
      sql = "SELECT 1 FROM contacts WHERE givebutter_id = ? AND status = 'inactive' LIMIT 1"
      !@db.get_first_value(sql, [givebutter_id.to_s]).nil?
    end

    def activate(givebutter_id, at: Time.now)
      @db.execute(
        "UPDATE contacts SET status = 'active', updated_at = ? WHERE givebutter_id = ?",
        [stamp(at), givebutter_id.to_s]
      )
    end

    # => { "active" => 12, "inactive" => 340 }
    def contact_counts
      counts = @db.execute("SELECT status, COUNT(*) AS total FROM contacts GROUP BY status")
      { "active" => 0, "inactive" => 0 }.merge(counts.to_h { |row| [row["status"], row["total"]] })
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
