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

    def test_a_new_store_has_no_history
      assert_nil @store.last_sync_started_at
      assert_nil @store.last_run
      assert_equal({ "active" => 0, "inactive" => 0 }, @store.contact_counts)
    end

    def test_records_a_run_and_reads_it_back
      record_run(mode: :full, started_at: NOON, months: 36, forced: true, counts: { created_active: 3 })
      run = @store.last_run

      assert_equal :full, run.mode
      assert_equal NOON, run.started_at
      assert_equal NOON + 90, run.finished_at
      assert_equal 36, run.months
      assert run.forced
      assert_equal({ "created_active" => 3 }, run.counts)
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

    def test_a_contact_created_inactive_is_inactive_until_activated
      record_contact(givebutter_id: "501", status: :inactive)

      assert @store.inactive?("501")

      @store.activate("501", at: NOON)

      refute @store.inactive?("501")
      assert_equal({ "active" => 1, "inactive" => 0 }, @store.contact_counts)
    end

    def test_a_contact_created_active_is_not_inactive
      record_contact(givebutter_id: "501", status: :active)

      refute @store.inactive?("501")
    end

    def test_a_contact_giveluv_never_created_is_not_inactive
      refute @store.inactive?("999")
    end

    def test_givebutter_ids_match_whether_given_as_strings_or_integers
      record_contact(givebutter_id: 501, status: :inactive)

      assert @store.inactive?("501")
      assert @store.inactive?(501)
    end

    def test_recording_the_same_shelterluv_person_again_updates_the_entry
      record_contact(shelterluv_id: "7", givebutter_id: "501", status: :inactive)
      record_contact(shelterluv_id: "7", givebutter_id: "502", status: :active)

      refute @store.inactive?("501")
      assert_equal({ "active" => 1, "inactive" => 0 }, @store.contact_counts)
    end

    def test_rejects_an_unknown_status
      assert_raises(SQLite3::ConstraintException) { record_contact(status: :paused) }
    end

    def test_counts_contacts_by_status
      record_contact(shelterluv_id: "1", givebutter_id: "501", status: :active)
      record_contact(shelterluv_id: "2", givebutter_id: "502", status: :inactive)
      record_contact(shelterluv_id: "3", givebutter_id: "503", status: :inactive)

      assert_equal({ "active" => 1, "inactive" => 2 }, @store.contact_counts)
    end

    def test_data_survives_reopening_and_the_directory_is_created
      Dir.mktmpdir("giveluv-store") do |dir|
        path = File.join(dir, "nested", "state", "giveluv.db")

        Store.open(path) do |store|
          store.record_run(mode: :full, started_at: NOON, finished_at: NOON, months: 24, forced: false, counts: {})
          store.record_contact(shelterluv_id: "1", givebutter_id: "501", email: "pat@example.com", status: :inactive)
        end

        Store.open(path) do |store|
          assert_equal NOON, store.last_sync_started_at
          assert store.inactive?("501")
        end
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

    def record_run(mode: :full, started_at: NOON, months: 24, forced: false, counts: {})
      @store.record_run(mode: mode, started_at: started_at, finished_at: started_at + 90,
                        months: months, forced: forced, counts: counts)
    end

    def record_contact(shelterluv_id: "1", givebutter_id: "501", email: "pat@example.com", status: :inactive)
      @store.record_contact(shelterluv_id: shelterluv_id, givebutter_id: givebutter_id,
                            email: email, status: status, at: NOON)
    end
  end
end
