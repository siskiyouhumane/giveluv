# frozen_string_literal: true

require "test_helper"

module Giveluv
  class SyncTest < Minitest::Test
    include TestSupport

    NOW = Time.utc(2026, 11, 12, 12, 0, 0)
    LAST_MONTH = Time.utc(2026, 10, 10)
    THREE_YEARS_AGO = Time.utc(2023, 11, 1)

    def setup
      @shelterluv = FakeShelterluv.new
      @store = Store.new(":memory:")
      @config = Config.new
    end

    def teardown
      super
      @store.close
    end

    # -- creating contacts -------------------------------------------------

    def test_a_recent_adopter_is_created_subscribed_and_tagged_active
      pat = adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal 1, result.counts[:created_active]
      assert_equal [FakeGivebutter::Creation.new(person: pat, tags: ["giveluv-active"], subscribed: true)],
                   givebutter.creations
    end

    def test_an_old_adopter_is_created_unsubscribed_and_tagged_inactive
      pat = adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync

      assert_equal 1, result.counts[:created_inactive]
      assert_equal [FakeGivebutter::Creation.new(person: pat, tags: ["giveluv-inactive"], subscribed: false)],
                   givebutter.creations
    end

    def test_the_cutoff_is_exactly_the_given_number_of_months_back
      adopter("inside@example.com", adopted_at: Time.utc(2024, 11, 12, 12, 0, 0))
      adopter("outside@example.com", adopted_at: Time.utc(2024, 11, 12, 11, 59, 59))

      result = sync

      assert_equal Time.utc(2024, 11, 12, 12, 0, 0), result.cutoff
      assert_equal({ "inside@example.com" => true, "outside@example.com" => false }, subscriptions)
    end

    def test_months_widens_the_window
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync(months: 48)

      assert_equal 1, result.counts[:created_active]
      assert_equal 48, result.months
    end

    def test_months_defaults_to_the_configured_value
      @config = Config.new({ "active_months" => 48 })
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)

      assert_equal 1, sync.counts[:created_active]
    end

    def test_configured_tags_are_applied
      @config = Config.new({ "active_tag" => "Adopter", "inactive_tag" => "Lapsed adopter" })
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)

      sync

      assert_equal [["Adopter"], ["Lapsed adopter"]], givebutter.creations.map(&:tags)
    end

    def test_created_contacts_are_entered_in_the_ledger
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)

      sync

      assert_equal({ "active" => 1, "inactive" => 1 }, @store.contact_counts)
      refute @store.inactive?("9001")
      assert @store.inactive?("9002")
    end

    # -- phone numbers and addresses ---------------------------------------

    def test_phone_and_address_are_added_to_the_new_contact_after_it_is_created
      pat = adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal [[:create, "pat@example.com"], [:phone, "pat@example.com"], [:address, "pat@example.com"]],
                   givebutter.calls
      assert_equal [FakeGivebutter::Phone.new(contact_id: "9001", person: pat)], givebutter.phones
      assert_equal [FakeGivebutter::Address.new(contact_id: "9001", person: pat, country: "US", subscribed: true)],
                   givebutter.addresses
      assert_equal details(phone_added: 1, address_added: 1), result.details
    end

    def test_an_inactive_contacts_address_is_added_unsubscribed_from_mail
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO, address: build_address)

      sync

      assert_equal [false], givebutter.addresses.map(&:subscribed)
    end

    def test_the_configured_country_is_sent_with_the_address
      @config = Config.new({ "country" => "CA" })
      adopter("pat@example.com", adopted_at: LAST_MONTH, address: build_address)

      sync

      assert_equal ["CA"], givebutter.addresses.map(&:country)
    end

    def test_an_adopter_with_neither_gets_no_follow_up_requests
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal [[:create, "pat@example.com"]], givebutter.calls
      assert_equal details, result.details
    end

    def test_a_rejected_phone_number_keeps_the_contact_and_still_tries_the_address
      log = StringIO.new
      givebutter.fail_for("pat@example.com", APIError.new(service: "Givebutter", status: 422), step: :phone)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address, id: "88")

      result = sync(logger: Logger.new(log))

      assert_equal 1, result.counts[:created_active]
      assert_equal 0, result.counts[:failed]
      assert_equal details(phone_rejected: 1, address_added: 1), result.details
      assert_predicate result, :success?
      assert_includes log.string, "phone rejected: pat@example.com [Shelterluv 88]"
    end

    def test_a_rejected_address_keeps_the_contact_and_the_phone_number
      givebutter.fail_for("pat@example.com", APIError.new(service: "Givebutter", status: 422), step: :address)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal details(phone_added: 1, address_rejected: 1), result.details
      assert_equal({ "active" => 1, "inactive" => 0 }, @store.contact_counts)
      assert_predicate result, :success?
    end

    def test_a_rejected_api_key_while_adding_a_phone_number_aborts
      givebutter.fail_for("pat@example.com", AuthenticationError.new(service: "Givebutter", status: 401), step: :phone)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")

      assert_raises(AuthenticationError) { sync }

      assert_nil @store.last_run
    end

    def test_an_unusable_phone_number_is_counted_and_never_sent
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: nil, raw_phone: "555-0100")

      result = sync

      assert_equal 1, result.counts[:created_active]
      assert_equal details(phone_unusable: 1), result.details
      assert_empty givebutter.phones
    end

    def test_an_existing_contact_never_has_its_phone_or_address_changed
      givebutter([build_contact(emails: ["pat@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_empty givebutter.calls
      assert_equal details, result.details
    end

    def test_a_dry_run_counts_the_phones_and_addresses_it_would_add
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)
      adopter("sam@example.com", adopted_at: LAST_MONTH, phone: "+15305550101")

      result = sync(dry_run: true)

      assert_equal details(phone_added: 2, address_added: 1), result.details
      assert_empty givebutter.calls
    end

    # -- the report --------------------------------------------------------

    def test_every_adopter_is_handed_to_the_report_with_its_outcome
      existing = build_contact(id: "77", emails: ["existing@example.com"])
      givebutter([existing])
      known = adopter("existing@example.com", adopted_at: LAST_MONTH)
      fresh = adopter("new@example.com", adopted_at: LAST_MONTH)
      nameless = adopter(nil, adopted_at: LAST_MONTH)
      entries = []

      sync(dry_run: true, report: entries)

      assert_equal [
        Sync::Entry.new(person: known, outcome: :existing, contact: existing),
        Sync::Entry.new(person: fresh, outcome: :created_active, contact: nil),
        Sync::Entry.new(person: nameless, outcome: :invalid_email, contact: nil)
      ], entries
    end

    def test_without_a_report_nothing_is_collected
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      assert_equal 1, sync.adopters
    end

    # -- deduping against Givebutter ---------------------------------------

    def test_an_adopter_already_in_givebutter_is_left_alone
      givebutter([build_contact(emails: ["pat@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.creations
      assert_equal({ "active" => 0, "inactive" => 0 }, @store.contact_counts)
    end

    def test_matching_uses_any_address_on_the_contact
      givebutter([build_contact(emails: ["primary@example.com", "pat@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      assert_equal 1, sync.counts[:existing]
    end

    def test_the_same_address_twice_in_shelterluv_is_only_created_once
      first = adopter("pat@example.com", adopted_at: LAST_MONTH, id: "1")
      adopter("pat@example.com", adopted_at: LAST_MONTH, id: "2")

      result = sync

      assert_equal 1, result.counts[:created_active]
      assert_equal 1, result.counts[:duplicate]
      assert_equal [first], givebutter.creations.map(&:person)
    end

    def test_an_adopter_without_a_usable_email_is_skipped
      adopter(nil, adopted_at: LAST_MONTH)

      result = sync

      assert_equal 1, result.counts[:invalid_email]
      assert_empty givebutter.creations
    end

    # -- the exclusion list ------------------------------------------------

    def test_an_excluded_address_is_not_created
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync(exclusions: Exclusions.new(["PAT@example.com"]))

      assert_equal 1, result.counts[:excluded]
      assert_empty givebutter.creations
    end

    def test_an_excluded_address_is_not_activated_even_with_force
      inactive_contact("pat@example.com", id: "501")
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync(force: true, exclusions: Exclusions.new(["pat@example.com"]))

      assert_equal 1, result.counts[:excluded]
      assert_empty givebutter.activations
    end

    # -- --force -----------------------------------------------------------

    def test_force_activates_an_inactive_contact_now_inside_the_window
      contact = inactive_contact("pat@example.com", id: "501")
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync(force: true, months: 48)

      assert_equal 1, result.counts[:activated]
      assert result.forced
      assert_equal [FakeGivebutter::Activation.new(contact: contact, add_tag: "giveluv-active",
                                                   remove_tag: "giveluv-inactive")],
                   givebutter.activations
      refute @store.inactive?("501")
    end

    def test_without_force_an_inactive_contact_is_left_alone
      inactive_contact("pat@example.com", id: "501")
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync(months: 48)

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.activations
      assert @store.inactive?("501")
    end

    def test_force_leaves_an_adopter_still_outside_the_window_inactive
      inactive_contact("pat@example.com", id: "501")
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync(force: true)

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.activations
    end

    def test_force_ignores_a_tagged_contact_giveluv_did_not_create
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], tags: ["giveluv-inactive"], subscribed: false)])
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync(force: true)

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.activations
    end

    def test_force_ignores_a_contact_whose_inactive_tag_was_removed_by_hand
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], tags: [], subscribed: false)])
      @store.record_contact(shelterluv_id: "1", givebutter_id: "501", email: "pat@example.com", status: :inactive)
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync(force: true)

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.activations
      assert @store.inactive?("501")
    end

    def test_force_never_touches_contacts_that_predate_giveluv
      givebutter([build_contact(id: "77", emails: ["donor@example.com"], tags: ["Donor"], subscribed: false)])
      adopter("donor@example.com", adopted_at: LAST_MONTH)

      sync(force: true)

      assert_empty givebutter.activations
    end

    # -- dry runs ----------------------------------------------------------

    def test_a_dry_run_reports_what_would_happen_and_changes_nothing
      inactive_contact("flip@example.com", id: "501")
      adopter("flip@example.com", adopted_at: LAST_MONTH)
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync(force: true, dry_run: true)

      assert result.dry_run
      assert_equal 1, result.counts[:activated]
      assert_equal 1, result.counts[:created_active]
      assert_equal 1, result.counts[:created_inactive]
      assert_empty givebutter.creations
      assert_empty givebutter.activations
    end

    def test_a_dry_run_leaves_the_ledger_and_the_watermark_alone
      inactive_contact("flip@example.com", id: "501")
      adopter("flip@example.com", adopted_at: LAST_MONTH)
      adopter("new@example.com", adopted_at: LAST_MONTH)

      sync(force: true, dry_run: true)

      assert @store.inactive?("501")
      assert_equal({ "active" => 0, "inactive" => 1 }, @store.contact_counts)
      assert_nil @store.last_run
    end

    # -- full versus incremental -------------------------------------------

    def test_a_full_sync_asks_shelterluv_for_recent_adopters_and_for_everyone
      result = sync

      assert_nil result.since
      assert_equal [Time.utc(2024, 11, 12, 12, 0, 0), nil], @shelterluv.queries
    end

    def test_a_sync_records_its_run
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      sync(months: 36, force: true)
      run = @store.last_run

      assert_equal :full, run.mode
      assert_equal NOW, run.started_at
      assert_equal 36, run.months
      assert run.forced
      assert_equal 1, run.counts["created_active"]
    end

    def test_an_incremental_sync_needs_a_previous_sync
      error = assert_raises(NoPreviousSyncError) { sync(mode: :incremental) }

      assert_includes error.message, "giveluv full"
      assert_empty givebutter.creations
    end

    def test_an_incremental_sync_reads_adopters_since_the_last_run_less_a_day
      last_run_at(NOW - (7 * 86_400))
      adopter("before@example.com", adopted_at: NOW - (30 * 86_400))
      adopter("during-overlap@example.com", adopted_at: NOW - (7 * 86_400) - 3600)
      adopter("after@example.com", adopted_at: NOW - 86_400)

      result = sync(mode: :incremental)

      assert_equal NOW - (8 * 86_400), result.since
      assert_equal [NOW - (8 * 86_400)], @shelterluv.queries
      assert_equal %w[during-overlap@example.com after@example.com], givebutter.creations.map { |c| c.person.email }
      assert_equal [true, true], givebutter.creations.map(&:subscribed)
    end

    def test_an_incremental_sync_moves_the_watermark_forward
      last_run_at(NOW - (7 * 86_400))

      sync(mode: :incremental)

      assert_equal NOW, @store.last_sync_started_at
      assert_equal :incremental, @store.last_run.mode
    end

    def test_an_incremental_sync_after_a_long_gap_still_applies_the_cutoff
      last_run_at(Time.utc(2023, 6, 1))
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)
      adopter("new@example.com", adopted_at: LAST_MONTH)

      result = sync(mode: :incremental)

      assert_equal 1, result.counts[:created_inactive]
      assert_equal 1, result.counts[:created_active]
      assert_equal({ "old@example.com" => false, "new@example.com" => true }, subscriptions)
    end

    def test_an_unknown_mode_is_rejected
      assert_raises(ArgumentError) { sync(mode: :sideways) }
    end

    # -- failures ----------------------------------------------------------

    def test_one_rejected_contact_does_not_stop_the_rest
      rejection = APIError.new(service: "Givebutter", status: 422, body: { "message" => "The name is required." })
      givebutter.fail_for("bad@example.com", rejection)
      bad = adopter("bad@example.com", adopted_at: LAST_MONTH)
      adopter("good@example.com", adopted_at: LAST_MONTH)

      result = sync

      refute_predicate result, :success?
      assert_equal 1, result.counts[:failed]
      assert_equal 1, result.counts[:created_active]
      assert_equal [Sync::Failure.new(person: bad, error: rejection)], result.failures
      assert_equal({ "active" => 1, "inactive" => 0 }, @store.contact_counts)
    end

    def test_a_run_with_failures_is_still_recorded
      givebutter.fail_for("bad@example.com", APIError.new(service: "Givebutter", status: 422))
      adopter("bad@example.com", adopted_at: LAST_MONTH)

      sync

      assert_equal 1, @store.last_run.counts["failed"]
    end

    def test_a_failure_is_logged_with_the_adopter_and_the_reason
      log = StringIO.new
      rejection = APIError.new(service: "Givebutter", status: 422, body: { "message" => "The name is required." })
      givebutter.fail_for("bad@example.com", rejection)
      adopter("bad@example.com", adopted_at: LAST_MONTH, id: "88")

      sync(logger: Logger.new(log))

      assert_includes log.string, "bad@example.com"
      assert_includes log.string, "Shelterluv 88"
      assert_includes log.string, "The name is required."
    end

    def test_a_rejected_api_key_aborts_without_recording_a_run
      givebutter.fail_for("pat@example.com", AuthenticationError.new(service: "Givebutter", status: 401))
      adopter("pat@example.com", adopted_at: LAST_MONTH)
      adopter("sam@example.com", adopted_at: LAST_MONTH)

      assert_raises(AuthenticationError) { sync }

      assert_empty givebutter.creations
      assert_nil @store.last_run
    end

    def test_exhausted_retries_abort_without_recording_a_run
      givebutter.fail_for("pat@example.com", RetriesExhaustedError.new(service: "Givebutter", status: 429))
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      assert_raises(RetriesExhaustedError) { sync }

      assert_nil @store.last_run
    end

    # -- the result --------------------------------------------------------

    def test_the_result_accounts_for_every_adopter_exactly_once
      givebutter([build_contact(emails: ["existing@example.com"])])
      adopter("existing@example.com", adopted_at: LAST_MONTH)
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)
      adopter("skip@example.com", adopted_at: LAST_MONTH)
      adopter(nil, adopted_at: LAST_MONTH)

      result = sync(exclusions: Exclusions.new(["skip@example.com"]))

      assert_equal 6, result.adopters
      assert_equal Sync::OUTCOMES, result.counts.keys
      assert_equal({ created_active: 1, created_inactive: 1, activated: 0, existing: 1,
                     excluded: 1, invalid_email: 1, duplicate: 1, failed: 0 }, result.counts)
      assert_equal 1, result.givebutter_contacts
      assert_predicate result, :success?
    end

    private

    # The fake Givebutter for this test, created on first use. Pass contacts
    # to seed it before the sync runs.
    def givebutter(contacts = nil)
      raise ArgumentError, "the fake Givebutter has already been created" if contacts && @givebutter

      @givebutter ||= FakeGivebutter.new(contacts || [])
    end

    def adopter(email, adopted_at:, id: nil, **details)
      @next_person_id = (@next_person_id || 0) + 1
      person = build_person(id: id || @next_person_id.to_s, email: email, **details)
      @shelterluv.add(person, adopted_at: adopted_at)
      person
    end

    # A contact giveluv created as inactive on an earlier run: tagged and
    # unsubscribed in Givebutter, and present in the ledger.
    def inactive_contact(email, id:)
      contact = build_contact(id: id, emails: [email], tags: ["giveluv-inactive"], subscribed: false)
      givebutter([contact])
      @store.record_contact(shelterluv_id: "ledger-#{id}", givebutter_id: id, email: email, status: :inactive)
      contact
    end

    def last_run_at(time)
      @store.record_run(mode: :full, started_at: time, finished_at: time, months: 24, forced: false, counts: {})
    end

    # The phone and address tallies a sync should report: zero except as given.
    def details(**given)
      Sync::DETAILS.to_h { |detail| [detail, 0] }.merge(given)
    end

    def subscriptions
      givebutter.creations.to_h { |creation| [creation.person.email, creation.subscribed] }
    end

    def sync(mode: :full, **options)
      Sync.new(shelterluv: @shelterluv, givebutter: givebutter, store: @store, config: @config,
               mode: mode, clock: FixedClock.new(now: NOW), **options).call
    end
  end
end
