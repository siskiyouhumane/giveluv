# frozen_string_literal: true

require "test_helper"

module Giveluv
  class StoreTest < Minitest::Test
    NOON = Time.utc(2026, 11, 12, 12, 0, 0)

    def setup
      @store = Store.new(":memory:")
    end

    def teardown
      super
      @store.close
    end

    def test_an_import_run_does_not_count_as_a_sync
      record_run(mode: :full, started_at: NOON)
      record_run(mode: :import, started_at: NOON + 3600)

      assert_equal NOON, @store.last_sync_started_at
      assert_equal :import, @store.last_run.mode
    end

    def test_a_new_store_has_no_history
      assert_nil @store.last_sync_started_at
      assert_nil @store.last_run
    end

    def test_records_a_run_and_reads_it_back
      record_run(mode: :full, started_at: NOON, counts: { created: 3 })
      run = @store.last_run

      assert_equal :full, run.mode
      assert_equal NOON, run.started_at
      assert_equal NOON + 90, run.finished_at
      assert_equal({ "created" => 3 }, run.counts)
    end

    def test_the_watermark_is_the_start_of_the_newest_run
      record_run(started_at: NOON)
      record_run(started_at: NOON + 3600)
      record_run(started_at: NOON - 3600)

      assert_equal NOON + 3600, @store.last_sync_started_at
      assert_equal NOON + 3600, @store.last_run.started_at
    end

    def test_times_are_stored_in_utc_whatever_zone_they_arrive_in
      record_run(started_at: Time.new(2026, 11, 12, 4, 0, 0, "-08:00"))

      assert_equal NOON, @store.last_sync_started_at
      assert_predicate @store.last_sync_started_at, :utc?
    end

    def test_recording_does_not_change_the_time_it_was_given
      local = Time.new(2026, 11, 12, 4, 0, 0, "-08:00")
      record_run(started_at: local)

      assert_equal(-8 * 3600, local.utc_offset)
    end

    def test_data_survives_reopening_and_the_directory_is_created
      Dir.mktmpdir("giveluv-store") do |dir|
        path = File.join(dir, "nested", "state", "giveluv.db")

        Store.open(path) do |store|
          store.record_run(mode: :full, started_at: NOON, finished_at: NOON, counts: {})
        end

        Store.open(path) { |store| assert_equal NOON, store.last_sync_started_at }
      end
    end

    def test_open_without_a_block_returns_the_store
      store = Store.open(":memory:")

      assert_instance_of Store, store
    ensure
      store&.close
    end

    def test_close_is_safe_to_call_twice
      store = Store.new(":memory:")
      store.close

      assert_nil store.close
    end

    private

    def record_run(mode: :full, started_at: NOON, counts: {})
      @store.record_run(mode: mode, started_at: started_at, finished_at: started_at + 90,
                        counts: counts)
    end
  end
end
