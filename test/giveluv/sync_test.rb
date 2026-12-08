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
      # Notes have their own tests; elsewhere they would clutter the calls counted.
      @config = Config.new({ "notes" => false })
    end

    def teardown
      super
      @store.close
    end

    # -- creating contacts -------------------------------------------------

    def test_a_new_person_is_created_whether_or_not_they_adopted
      pat = adopter("pat@example.com", adopted_at: THREE_YEARS_AGO)
      sam = person("sam@example.com", added_at: LAST_MONTH)

      result = sync

      assert_equal 2, result.counts[:created]
      assert_equal [FakeGivebutter::Creation.new(person: pat, tags: [], emails: []),
                    FakeGivebutter::Creation.new(person: sam, tags: [], emails: [])], givebutter.creations
    end

    # -- attributes become tags --------------------------------------------

    def test_attributes_are_the_tags_on_a_new_contact
      adopter("pat@example.com", adopted_at: LAST_MONTH, attributes: %w[Foster Volunteer])

      sync

      assert_equal [%w[Foster Volunteer]], givebutter.creations.map(&:tags)
    end

    def test_attributes_are_trimmed_to_givebutters_limit_and_not_repeated
      adopter("pat@example.com", adopted_at: LAST_MONTH, attributes: ["foster", "Foster", "x" * 70])

      sync

      assert_equal [["foster", "x" * 64]], givebutter.creations.map(&:tags)
    end

    def test_ignored_attributes_are_left_out
      @config = Config.new({ "ignore_attributes" => ["do not adopt"] })
      adopter("pat@example.com", adopted_at: LAST_MONTH, attributes: ["Do Not Adopt", "Foster"])

      sync

      assert_equal [["Foster"]], givebutter.creations.map(&:tags)
    end

    # -- secondary emails --------------------------------------------------

    def test_a_secondary_email_goes_on_the_new_contact
      adopter("pat@example.com", adopted_at: LAST_MONTH, emails: %w[pat@example.com pat@work.test])

      sync

      assert_equal [%w[pat@work.test]], givebutter.creations.map(&:emails)
    end

    def test_a_secondary_email_counts_in_the_tally
      adopter("pat@example.com", adopted_at: LAST_MONTH, emails: %w[pat@example.com pat@work.test])

      assert_equal details(emails_added: 1), sync.details
    end

    def test_a_secondary_email_another_contact_has_matches_that_contact_instead_of_creating
      givebutter([build_contact(id: "501", emails: ["shared@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH, emails: %w[pat@example.com shared@example.com])

      result = sync

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.creations
    end

    def test_a_person_matched_on_their_secondary_email_leaves_the_contacts_emails_alone
      contact = build_contact(id: "501", emails: ["pat@work.test"])
      givebutter([contact])
      pat = adopter("pat@example.com", adopted_at: LAST_MONTH, emails: %w[pat@example.com pat@work.test])
      entries = []

      result = sync(report: entries)

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.calls
      assert_equal Sync::Entry.new(person: pat, outcome: :existing, contact: contact, matched_on: "pat@work.test",
                                   changes: Changes.new(tags: [], emails: [], phone: :none,
                                                        address: :none)), entries.first
    end

    def test_a_secondary_email_an_earlier_person_used_is_not_added
      adopter("pat@example.com", adopted_at: LAST_MONTH)
      adopter("sam@example.com", adopted_at: LAST_MONTH, emails: %w[sam@example.com pat@example.com])

      result = sync

      assert_equal 2, result.counts[:created]
      assert_equal [[], []], givebutter.creations.map(&:emails)
    end

    def test_a_person_whose_primary_was_an_earlier_persons_secondary_is_a_duplicate
      adopter("pat@example.com", adopted_at: LAST_MONTH, emails: %w[pat@example.com sam@example.com])
      adopter("sam@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal({ created: 1, duplicate: 1 }, result.counts.slice(:created, :duplicate))
    end

    def test_an_excluded_secondary_email_excludes_the_person
      adopter("pat@example.com", adopted_at: LAST_MONTH, emails: %w[pat@example.com nope@example.com])

      result = sync(exclusions: Exclusions.new(["nope@example.com"]))

      assert_equal 1, result.counts[:excluded]
    end

    # -- phone numbers and addresses ---------------------------------------

    def test_phone_and_address_are_added_to_the_new_contact_after_it_is_created
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal [[:create, "pat@example.com"], [:phone, "pat@example.com"], [:address, "pat@example.com"]],
                   givebutter.calls
      assert_equal [FakeGivebutter::Phone.new(contact_id: "9001", number: "+15305550100", names: %w[Pat Adopter],
                                              texting_off: true)], givebutter.phones
      assert_equal [FakeGivebutter::Address.new(contact_id: "9001", address: build_address, names: %w[Pat Adopter],
                                                country: "US")], givebutter.addresses
      assert_equal details(phone_added: 1, address_added: 1), result.details
    end

    def test_the_configured_country_is_sent_with_the_address
      @config = Config.new({ "country" => "CA" })
      adopter("pat@example.com", adopted_at: LAST_MONTH, address: build_address)

      sync

      assert_equal ["CA"], givebutter.addresses.map(&:country)
    end

    def test_a_person_with_neither_gets_no_follow_up_requests
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal [[:create, "pat@example.com"]], givebutter.calls
      assert_equal details, result.details
    end

    def test_a_rejected_phone_number_keeps_the_contact_and_still_tries_the_address
      log = StringIO.new
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422), step: :phone)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address, id: "88")

      result = sync(logger: Logger.new(log))

      assert_equal 1, result.counts[:created]
      assert_equal 0, result.counts[:failed]
      assert_equal details(phone_rejected: 1, address_added: 1), result.details
      assert_predicate result, :success?
      assert_includes log.string, "phone rejected: pat@example.com [Shelterluv 88]"
    end

    def test_a_rejected_address_keeps_the_contact_and_the_phone_number
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422), step: :address)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal details(phone_added: 1, address_rejected: 1), result.details
      assert_predicate result, :success?
    end

    def test_a_rejected_api_key_while_setting_a_phone_number_aborts
      givebutter.fail_for("pat@example.com", Givebutter::AuthenticationError.new(status: 401), step: :phone)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")

      assert_raises(Givebutter::AuthenticationError) { sync }

      assert_nil @store.last_run
    end

    def test_an_unusable_phone_number_is_counted_and_never_sent
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: nil, raw_phone: "555-0100")

      result = sync

      assert_equal 1, result.counts[:created]
      assert_equal details(phone_unusable: 1), result.details
      assert_empty givebutter.phones
    end

    def test_a_dry_run_counts_the_phones_and_addresses_it_would_add
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)
      adopter("sam@example.com", adopted_at: LAST_MONTH, phone: "+15305550101")

      result = sync(dry_run: true)

      assert_equal details(phone_added: 2, address_added: 1), result.details
      assert_empty givebutter.calls
    end

    # -- contacts already in Givebutter ------------------------------------

    def test_an_existing_contact_gets_the_tags_phone_and_address_it_lacks
      contact = build_contact(id: "501", emails: ["pat@example.com"], tags: ["Donor"])
      givebutter([contact])
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO, phone: "+15305550100", address: build_address,
                                 attributes: ["Foster"])

      result = sync

      assert_equal 1, result.counts[:updated]
      assert_equal [[:tags, "pat@example.com"], [:phone, "pat@example.com"], [:address, "pat@example.com"]],
                   givebutter.calls
      assert_equal [FakeGivebutter::Tagging.new(contact_id: "501", tags: ["Foster"])], givebutter.taggings
      assert_equal [FakeGivebutter::Phone.new(contact_id: "501", number: "+15305550100", names: %w[Pat Adopter],
                                              texting_off: false)], givebutter.phones
      assert_equal details(tags_added: 1, phone_added: 1, address_added: 1), result.details
    end

    def test_updating_an_existing_contact_only_adds_details
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], subscribed: false)])
      adopter("pat@example.com", adopted_at: THREE_YEARS_AGO, address: build_address)

      sync

      assert_empty givebutter.creations
      assert_equal ["501"], givebutter.addresses.map(&:contact_id)
      assert_empty givebutter.phones
    end

    def test_only_the_tags_the_contact_lacks_are_added_ignoring_case
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], tags: %w[foster])])
      adopter("pat@example.com", adopted_at: LAST_MONTH, attributes: %w[Foster Volunteer])

      sync

      assert_equal [FakeGivebutter::Tagging.new(contact_id: "501", tags: ["Volunteer"])], givebutter.taggings
    end

    def test_a_contact_that_has_a_phone_number_and_an_address_keeps_them_whatever_shelterluv_says
      contact = build_contact(id: "501", emails: ["pat@example.com"], phones: ["+15305550199"],
                              addresses: [build_givebutter_address(line1: "1 Elm St")])
      givebutter([contact])
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.calls
      assert_equal details(phone_conflict: 1, address_conflict: 1), result.details
    end

    def test_a_contact_with_nearly_the_same_address_keeps_it_and_the_difference_is_counted_apart
      contact = build_contact(id: "501", emails: ["pat@example.com"], phones: ["+15305550100"],
                              addresses: [build_givebutter_address(line1: "12 Main Street Apt 4")])
      givebutter([contact])
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_empty givebutter.calls
      assert_equal details(phone_present: 1, address_near: 1), result.details
      assert_equal 1, result.conflicts.size
    end

    def test_a_contact_with_only_a_phone_number_gets_just_the_address
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], phones: ["+15305550199"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal 1, result.counts[:updated]
      assert_equal [[:address, "pat@example.com"]], givebutter.calls
      assert_equal details(phone_conflict: 1, address_added: 1), result.details
    end

    def test_a_contact_with_everything_already_is_left_alone
      givebutter([build_contact(id: "501", emails: ["pat@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.calls
    end

    def test_a_company_matched_through_its_contact_gets_tags_but_no_emails_phone_or_address
      company = build_contact(id: "501", type: "company", first_name: "Acme Pet Supply", last_name: "",
                              emails: ["pat@acme.example"])
      givebutter([company])
      adopter("pat@acme.example", adopted_at: LAST_MONTH, emails: %w[pat@acme.example pat@home.test],
                                  phone: "+15305550100", address: build_address, attributes: ["Volunteer"])
      entries = []

      result = sync(report: entries)

      assert_equal 1, result.counts[:updated]
      assert_equal [[:tags, "pat@acme.example"]], givebutter.calls
      assert_equal Changes.new(tags: ["Volunteer"], emails: [], phone: :skipped, address: :skipped),
                   entries.first.changes
      assert_equal details(tags_added: 1), result.details
    end

    def test_rejected_tags_on_an_existing_contact_are_a_warning_not_a_failure
      givebutter([build_contact(id: "501", emails: ["pat@example.com"])])
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422), step: :tags)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", attributes: ["Foster"])

      result = sync

      assert_equal 1, result.counts[:updated]
      assert_equal details(tags_rejected: 1, phone_added: 1), result.details
      assert_predicate result, :success?
    end

    def test_a_rejected_detail_on_an_existing_contact_is_a_warning_not_a_failure
      givebutter([build_contact(id: "501", emails: ["pat@example.com"])])
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422), step: :phone)
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")

      result = sync

      assert_equal 1, result.counts[:updated]
      assert_equal details(phone_rejected: 1), result.details
      assert_predicate result, :success?
    end

    def test_a_contact_without_a_last_name_is_updated_under_a_name_split_from_its_first
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], first_name: "Jack & Patricia Graham",
                                last_name: "")])
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")

      sync

      assert_equal [["Jack & Patricia", "Graham"]], givebutter.phones.map(&:names)
    end

    def test_a_contact_with_no_last_name_anywhere_gets_no_phone_or_address_and_a_warning
      log = StringIO.new
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], first_name: "Cher", last_name: "")])
      adopter("pat@example.com", adopted_at: LAST_MONTH, last_name: "", phone: "+15305550100",
                                 address: build_address, attributes: ["Foster"])

      result = sync(logger: Logger.new(log))

      assert_equal 1, result.counts[:updated]
      assert_equal [[:tags, "pat@example.com"]], givebutter.calls
      assert_equal details(tags_added: 1, phone_rejected: 1, address_rejected: 1), result.details
      assert_includes log.string, "address rejected: pat@example.com [Shelterluv 1]: the contact has no last name"
    end

    def test_matching_uses_any_address_on_the_contact
      givebutter([build_contact(emails: ["primary@example.com", "pat@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      assert_equal 1, sync.counts[:existing]
    end

    # -- the report --------------------------------------------------------

    def test_every_person_is_handed_to_the_report_with_its_outcome_and_changes
      existing = build_contact(id: "77", emails: ["existing@example.com"])
      givebutter([existing])
      known = adopter("existing@example.com", adopted_at: LAST_MONTH)
      fresh = adopter("new@example.com", adopted_at: LAST_MONTH, phone: "+15305550100", attributes: ["Foster"])
      nameless = adopter(nil, adopted_at: LAST_MONTH)
      entries = []

      sync(dry_run: true, report: entries)

      assert_equal [
        Sync::Entry.new(person: known, outcome: :existing, contact: existing, matched_on: "existing@example.com",
                        changes: Changes.new(tags: [], emails: [], phone: :none, address: :none)),
        Sync::Entry.new(person: fresh, outcome: :created, contact: nil,
                        changes: Changes.new(tags: ["Foster"], emails: [], phone: :add,
                                             address: :none)),
        Sync::Entry.new(person: nameless, outcome: :invalid_email, contact: nil, changes: nil)
      ], entries
    end

    def test_without_a_report_nothing_is_collected
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      assert_equal 1, sync.people
    end

    # -- deduping within Shelterluv ----------------------------------------

    def test_the_same_address_twice_in_shelterluv_is_only_created_once
      first = adopter("pat@example.com", adopted_at: LAST_MONTH, id: "1")
      adopter("pat@example.com", adopted_at: LAST_MONTH, id: "2")

      result = sync

      assert_equal 1, result.counts[:created]
      assert_equal 1, result.counts[:duplicate]
      assert_equal [first], givebutter.creations.map(&:person)
    end

    def test_a_person_without_a_usable_email_is_skipped
      adopter(nil, adopted_at: LAST_MONTH)

      result = sync

      assert_equal 1, result.counts[:invalid_email]
      assert_empty givebutter.creations
    end

    def test_a_person_without_a_name_is_skipped_and_does_not_claim_the_email
      adopter("pat@example.com", adopted_at: LAST_MONTH, first_name: "", last_name: "")
      named = adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      assert_equal 1, result.counts[:no_name]
      assert_equal [named], givebutter.creations.map(&:person)
    end

    # -- the exclusion list ------------------------------------------------

    def test_an_excluded_address_is_not_created
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync(exclusions: Exclusions.new(["PAT@example.com"]))

      assert_equal 1, result.counts[:excluded]
      assert_empty givebutter.creations
    end

    def test_an_excluded_address_is_not_updated_even_when_it_matches
      givebutter([build_contact(id: "501", emails: ["pat@example.com"])])
      adopter("pat@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")

      result = sync(exclusions: Exclusions.new(["pat@example.com"]))

      assert_equal 1, result.counts[:excluded]
      assert_empty givebutter.calls
    end

    # -- dry runs ----------------------------------------------------------

    def test_a_dry_run_reports_what_would_happen_and_changes_nothing
      givebutter([build_contact(id: "501", emails: ["known@example.com"])])
      adopter("known@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)

      result = sync(dry_run: true)

      assert result.dry_run
      assert_equal({ updated: 1, created: 2 }, result.counts.slice(:updated, :created))
      assert_empty givebutter.calls
      assert_nil @store.last_run
    end

    # -- full versus incremental -------------------------------------------

    def test_a_full_sync_asks_shelterluv_for_everyone_once
      result = sync

      assert_nil result.since
      assert_equal [[:people, nil]], @shelterluv.queries
    end

    def test_a_sync_records_its_run
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      sync
      run = @store.last_run

      assert_equal :full, run.mode
      assert_equal NOW, run.started_at
      assert_equal 1, run.counts["created"]
    end

    def test_an_incremental_sync_needs_a_previous_sync
      error = assert_raises(NoPreviousSyncError) { sync(mode: :incremental) }

      assert_includes error.message, "giveluv full"
      assert_empty givebutter.creations
    end

    def test_an_incremental_sync_reads_people_added_or_adopting_since_the_last_run_less_a_day
      last_run_at(NOW - (7 * 86_400))
      adopter("before@example.com", adopted_at: NOW - (30 * 86_400))
      adopter("during-overlap@example.com", adopted_at: NOW - (7 * 86_400) - 3600)
      person("added@example.com", added_at: NOW - 86_400)
      adopter("adopted@example.com", adopted_at: NOW - 86_400, added_at: NOW - (90 * 86_400))

      result = sync(mode: :incremental)

      assert_equal NOW - (8 * 86_400), result.since
      assert_equal [[:people, NOW - (8 * 86_400)], [:adopters, NOW - (8 * 86_400)]], @shelterluv.queries
      assert_equal(%w[during-overlap@example.com added@example.com adopted@example.com],
                   givebutter.creations.map { |c| c.person.email })
    end

    def test_an_incremental_sync_counts_a_person_on_both_feeds_once
      last_run_at(NOW - (7 * 86_400))
      adopter("pat@example.com", adopted_at: NOW - 86_400, added_at: NOW - 86_400)

      result = sync(mode: :incremental)

      assert_equal 1, result.people
      assert_equal 1, result.counts[:created]
    end

    def test_an_incremental_sync_moves_the_watermark_forward
      last_run_at(NOW - (7 * 86_400))

      sync(mode: :incremental)

      assert_equal NOW, @store.last_sync_started_at
      assert_equal :incremental, @store.last_run.mode
    end

    # -- conflicts ---------------------------------------------------------

    def test_a_contact_with_a_different_phone_and_address_keeps_them_and_is_listed_as_a_conflict
      contact = build_contact(id: "501", phones: ["+15305550199"],
                              addresses: [build_givebutter_address(line1: "9 Elm St")])
      givebutter([contact])
      pat = person("pat@example.com", added_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal 1, result.counts[:existing]
      assert_empty givebutter.calls
      assert_equal details(phone_conflict: 1, address_conflict: 1), result.details
      assert_equal [Sync::Entry.new(person: pat, outcome: :updated, contact: contact,
                                    changes: Changes.new(tags: [], emails: [], phone: :conflict,
                                                         address: :conflict))], result.conflicts
    end

    def test_the_same_phone_and_address_differently_written_are_no_conflict
      givebutter([build_contact(id: "501", phones: ["530-555-0100"],
                                addresses: [build_givebutter_address(line1: "12 Main Street", city: "YREKA")])])
      person("pat@example.com", added_at: LAST_MONTH, phone: "+15305550100", address: build_address)

      result = sync

      assert_equal details(phone_present: 1, address_present: 1), result.details
      assert_empty result.conflicts
    end

    def test_a_conflict_on_one_detail_does_not_stop_the_other_being_filled
      givebutter([build_contact(id: "501", phones: ["+15305550199"])])
      person("pat@example.com", added_at: LAST_MONTH, phone: "+15305550100", address: build_address,
                                attributes: ["GT2026"])

      result = sync

      assert_equal 1, result.counts[:updated]
      assert_equal [[:tags, "pat@example.com"], [:address, "pat@example.com"]], givebutter.calls
      assert_equal details(tags_added: 1, phone_conflict: 1, address_added: 1), result.details
      assert_equal 1, result.conflicts.size
    end

    # -- importing a donor file ----------------------------------------------

    def test_an_import_creates_new_donors_with_the_tags_phone_and_address
      person("pat@example.com", added_at: LAST_MONTH, phone: "+15305550100", address: build_address,
                                attributes: ["GT2026"])

      result = sync(mode: :import)

      assert_equal 1, result.counts[:created]
      assert_equal [["GT2026"]], givebutter.creations.map(&:tags)
      assert_equal details(phone_added: 1, address_added: 1), result.details
    end

    def test_an_import_reads_everyone_and_asks_for_no_dates
      person("pat@example.com", added_at: THREE_YEARS_AGO)
      last_run_at(LAST_MONTH)

      result = sync(mode: :import)

      assert_nil result.since
      assert_equal [[:people, nil]], @shelterluv.queries
      assert_equal 1, result.counts[:created]
    end

    def test_an_import_is_recorded_but_does_not_move_the_incremental_watermark
      last_run_at(LAST_MONTH)
      person("pat@example.com", added_at: THREE_YEARS_AGO)

      sync(mode: :import)

      assert_equal :import, @store.last_run.mode
      assert_equal LAST_MONTH, @store.last_sync_started_at
    end

    # -- looking contacts up by email ------------------------------------------

    def test_a_lookup_sync_asks_givebutter_for_the_peoples_emails_instead_of_listing_every_contact
      pat = build_contact(id: "501", emails: ["pat@example.com"], tags: ["Foster"])
      givebutter([pat, build_contact(id: "502", emails: ["other@example.com"])])
      person("pat@example.com", added_at: LAST_MONTH, emails: ["pat@example.com", "pat@work.test"])
      person("sam@example.com", added_at: LAST_MONTH)

      result = sync(lookup: true)

      assert_equal [["pat@example.com", "pat@work.test", "sam@example.com"]], givebutter.lookups
      assert_equal({ created: 1, existing: 1 }, result.counts.select { |_, n| n.positive? })
      assert_equal 1, result.givebutter_contacts
      assert result.lookup
      refute sync.lookup
    end

    # -- notes on contacts -----------------------------------------------------

    def test_a_created_contact_gets_a_note_saying_what_was_done
      @config = Config.new
      person("pat@example.com", added_at: LAST_MONTH, attributes: %w[Foster Volunteer], phone: "+15305550100",
                                emails: ["pat@example.com", "pat@work.test"], address: build_address)

      result = sync

      text = "giveluv, Shelterluv full sync, 2026-11-12: Created the contact, subscribed to email, with tags Foster, " \
             "Volunteer. Added the email pat@work.test. Added a phone number. Added an address. " \
             "Source record: Shelterluv 1."

      assert_equal [FakeGivebutter::Note.new(contact_id: "9001", text: text)], givebutter.notes
      assert_equal 1, result.details[:notes_added]
    end

    def test_an_updated_contact_gets_a_note_and_an_untouched_one_does_not
      @config = Config.new
      givebutter([build_contact(id: "501", emails: ["pat@example.com"], phones: ["+15305550199"]),
                  build_contact(id: "502", emails: ["sam@example.com"], tags: ["Foster"])])
      person("pat@example.com", added_at: LAST_MONTH, attributes: ["Foster"], phone: "+15305550100",
                                address: build_address)
      person("sam@example.com", added_at: LAST_MONTH, attributes: ["Foster"])

      sync(mode: :incremental).then { last_run_at(LAST_MONTH) }
    rescue NoPreviousSyncError
      last_run_at(LAST_MONTH)
      sync(mode: :incremental)

      assert_equal ["501"], givebutter.notes.map(&:contact_id)
      assert_equal "giveluv, Shelterluv incremental sync, 2026-11-12: Added the tags Foster. Added an address. " \
                   "Source record: Shelterluv 1.", givebutter.notes.first.text
    end

    def test_an_import_note_names_the_gift_and_the_tracking_number
      @config = Config.new
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("24617235"))

      sync(mode: :import, origin: "Mightycause")

      assert_equal "giveluv, Mightycause import, 2026-11-12: Created the contact, subscribed to email. Recorded a " \
                   "gift of $25.00 made 2026-12-01. Source record: tracking # 1.", givebutter.notes.first.text
    end

    def test_a_rejected_note_is_a_warning_and_the_contact_still_counts
      @config = Config.new
      log = StringIO.new
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422, body: "no"), step: :note)
      person("pat@example.com", added_at: LAST_MONTH)
      person("sam@example.com", added_at: LAST_MONTH)

      result = sync(logger: Logger.new(log))

      assert_equal({ created: 2 }, result.counts.select { |_, n| n.positive? })
      assert_equal 1, result.details[:notes_rejected]
      assert_equal 1, result.details[:notes_added]
      assert_includes log.string, "note rejected: pat@example.com [Shelterluv 1]"
    end

    def test_nothing_is_noted_on_a_dry_run_or_when_notes_are_switched_off
      @config = Config.new
      person("kim@example.com", added_at: LAST_MONTH)

      assert_equal 0, sync(dry_run: true).details[:notes_added]
      assert_empty givebutter.notes
      @givebutter = nil
      @config = Config.new({ "notes" => false })

      assert_equal 0, sync.details[:notes_added]
      assert_empty givebutter.notes
    end

    # -- gifts already recorded -------------------------------------------------

    def test_gifts_already_on_the_contact_are_found_by_external_id_or_note_and_only_that_contacts_transactions_are_read
      @givebutter = FakeGivebutter.new(
        [build_contact(id: "501", emails: ["pat@example.com"])],
        transactions: [{ "contact_id" => 501, "external_id" => { "label" => "Mightycause", "external_id" => "1" } },
                       { "contact_id" => 501, "internal_note" => "Mightycause #2: Old style" },
                       { "contact_id" => 777, "external_id" => { "label" => "Mightycause", "external_id" => "3" } },
                       { "contact_id" => 501, "external_id" => { "label" => "Other system", "external_id" => "4" } }]
      )
      %w[1 2 3 4].each { |id| person("pat@example.com", added_at: LAST_MONTH, gift: gift(id)) }

      result = sync(mode: :import)

      assert_equal gifts(recorded: 2, gift_present: 2), result.gifts
      assert_equal(%w[3 4], givebutter.gifts.map { |t| t.gift.id })
      assert_equal ["501"], givebutter.transactions_asked.uniq
    end

    # -- gifts ---------------------------------------------------------------

    def test_a_gift_is_recorded_on_the_new_contact
      pat = person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))

      result = sync(mode: :import)

      assert_equal gifts(recorded: 1), result.gifts
      assert_equal [FakeGivebutter::Transaction.new(contact_id: "9001", gift: pat.gift, campaign: "YBLI3G")],
                   givebutter.gifts
    end

    def test_a_gift_is_recorded_on_the_matched_contact_and_every_gift_from_a_repeat_donor_counts
      givebutter([build_contact(id: "501")])
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("2"))
      entries = []

      result = sync(mode: :import, report: entries)

      assert_equal 1, result.counts[:duplicate]
      assert_equal gifts(recorded: 2), result.gifts
      assert_in_delta 50.0, result.gift_total
      assert_equal %w[501 501], givebutter.gifts.map(&:contact_id)
      assert_equal %i[recorded recorded], entries.map(&:gift)
    end

    def test_a_repeat_donors_second_gift_lands_on_the_contact_created_for_the_first
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("2"))

      sync(mode: :import)

      assert_equal %w[9001 9001], givebutter.gifts.map(&:contact_id)
    end

    def test_a_gift_givebutter_already_holds_by_id_is_left_alone
      @givebutter = FakeGivebutter.new([], transactions: [{ "internal_note" => "Mightycause #1: General Fund" }])
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))
      person("sam@example.com", added_at: LAST_MONTH, gift: gift("2"))

      result = sync(mode: :import)

      assert_equal gifts(recorded: 1, gift_present: 1), result.gifts
      assert_equal(["2"], givebutter.gifts.map { |t| t.gift.id })
    end

    def test_a_gift_from_someone_without_a_contact_or_refunded_is_not_recorded
      person(nil, added_at: LAST_MONTH, raw_email: "pat at example", gift: gift("1"))
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("2", refund: "$ 25.00"))
      givebutter.fail_for("sam@example.com", Givebutter::ValidationError.new(status: 422, body: "No name"))
      person("sam@example.com", added_at: LAST_MONTH, gift: gift("3"))
      entries = []

      result = sync(mode: :import, report: entries)

      assert_equal gifts(gift_unattached: 2, gift_refunded: 1), result.gifts
      assert_empty givebutter.gifts
      assert_equal %i[gift_unattached gift_refunded gift_unattached], entries.map(&:gift)
    end

    # -- donors without an email -------------------------------------------

    def test_a_donor_with_no_email_is_created_by_name_so_their_gift_can_be_recorded
      donor = person(nil, added_at: LAST_MONTH, gift: gift("1"), address: build_address)

      result = sync(mode: :import)

      assert_equal 1, result.counts[:created]
      assert_equal [donor], givebutter.creations.map(&:person)
      assert_equal(["12 Main St"], givebutter.addresses.map { |added| added.address.street })
      assert_equal gifts(recorded: 1), result.gifts
      assert_equal %w[9001], givebutter.gifts.map(&:contact_id)
    end

    def test_a_person_whose_email_cannot_be_read_is_skipped_even_with_a_gift
      person(nil, added_at: LAST_MONTH, raw_email: "pat at example", gift: gift("1"))

      result = sync(mode: :import)

      assert_equal 1, result.counts[:invalid_email]
      assert_equal gifts(gift_unattached: 1), result.gifts
      assert_empty givebutter.creations
    end

    def test_a_shelterluv_person_without_an_email_is_still_skipped
      adopter(nil, adopted_at: LAST_MONTH, address: build_address, phone: "+15305550100")

      result = sync

      assert_equal 1, result.counts[:invalid_email]
      assert_empty givebutter.creations
    end

    def test_a_donor_with_no_email_is_matched_by_name_and_address_and_the_gift_goes_on_that_contact
      existing = build_contact(id: "77", emails: ["pat@example.com"], addresses: [build_givebutter_address])
      givebutter([existing])
      person(nil, added_at: LAST_MONTH, gift: gift("1"), address: build_address, attributes: ["GT2026"])
      entries = []

      result = sync(mode: :import, report: entries)

      assert_equal 1, result.counts[:updated]
      assert_empty givebutter.creations
      assert_equal [FakeGivebutter::Tagging.new(contact_id: "77", tags: ["GT2026"])], givebutter.taggings
      assert_equal %w[77], givebutter.gifts.map(&:contact_id)
      assert_equal([[existing, :name_and_address]], entries.map { |entry| [entry.contact, entry.matched_on] })
    end

    def test_a_donor_with_no_email_is_not_matched_by_name_alone_to_a_contact_that_has_one
      givebutter([build_contact(id: "77", emails: ["pat@example.com"])])
      person(nil, added_at: LAST_MONTH, gift: gift("1"))

      result = sync(mode: :import)

      assert_equal 1, result.counts[:created]
      assert_equal %w[9001], givebutter.gifts.map(&:contact_id)
    end

    def test_a_donor_with_no_email_is_matched_by_name_to_a_contact_without_one
      givebutter([build_contact(id: "77", emails: [])])
      person(nil, added_at: LAST_MONTH, gift: gift("1"))

      result = sync(mode: :import)

      assert_equal 1, result.counts[:existing]
      assert_equal %w[77], givebutter.gifts.map(&:contact_id)
    end

    def test_two_rows_of_one_donor_without_an_email_make_one_contact_carrying_both_gifts
      person(nil, added_at: LAST_MONTH, gift: gift("1"))
      person(nil, added_at: LAST_MONTH, gift: gift("2"))

      result = sync(mode: :import)

      assert_equal 1, result.counts[:created]
      assert_equal 1, result.counts[:duplicate]
      assert_equal %w[9001 9001], givebutter.gifts.map(&:contact_id)
    end

    def test_a_contact_created_without_an_email_is_noted_as_such
      @config = Config.new
      person(nil, added_at: LAST_MONTH, gift: gift("1"))

      sync(mode: :import)

      assert_includes givebutter.notes.first.text, "Created the contact, without an email address."
    end

    def test_an_anonymous_gift_is_skipped_and_not_recorded
      person(nil, added_at: LAST_MONTH, first_name: "Anonymous", last_name: "Anonymous", raw_email: "Anonymous",
                  anonymous: true, gift: gift("1"))

      result = sync(mode: :import)

      assert_equal 1, result.counts[:anonymous]
      assert_equal gifts(gift_unattached: 1), result.gifts
      assert_empty givebutter.creations
    end

    def test_a_rejected_gift_is_a_warning_and_the_person_still_counts_as_created
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422, body: "Bad amount"),
                          step: :gift)
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))
      log = StringIO.new

      result = sync(mode: :import, logger: Logger.new(log))

      assert_equal 1, result.counts[:created]
      assert_equal gifts(gift_rejected: 1), result.gifts
      assert_predicate result, :success?
      assert_includes log.string, "gift rejected: pat@example.com [tracking # 1]: Givebutter responded with HTTP 422"
      assert_includes log.string, "gift rejected: pat@example.com [tracking # 1]: $25.00 on 2026-12-01"
      assert_in_delta 0.0, result.gift_total
    end

    def test_a_dry_run_counts_gifts_without_recording_them
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("2"))

      result = sync(mode: :import, dry_run: true)

      assert_equal gifts(recorded: 2), result.gifts
      assert_empty givebutter.gifts
    end

    def test_gifts_need_a_campaign_unless_switched_off
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))

      error = assert_raises(ConfigError) { sync(mode: :import, campaign: nil) }

      assert_includes error.message, "Pass --campaign CODE"
      assert_empty givebutter.creations
      assert_equal 1, sync(mode: :import, campaign: nil, gifts: false).counts[:created]
    end

    def test_the_campaign_comes_from_the_config_by_default
      @config = Config.new({ "campaign" => "MRQOQO" })
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))

      Sync.new(source: @shelterluv, givebutter: givebutter, store: @store, config: @config, mode: :import).call

      assert_equal ["MRQOQO"], givebutter.gifts.map(&:campaign)
    end

    def test_gifts_can_be_switched_off
      person("pat@example.com", added_at: LAST_MONTH, gift: gift("1"))

      result = sync(mode: :import, gifts: false)

      assert_equal gifts, result.gifts
      refute_predicate result, :gifts?
      refute_predicate givebutter, :transactions_listed?
    end

    def test_a_sync_without_gifts_never_reads_transactions
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      result = sync

      refute_predicate result, :gifts?
      refute_predicate givebutter, :transactions_listed?
    end

    def test_an_unknown_mode_is_rejected
      assert_raises(ArgumentError) { sync(mode: :sideways) }
    end

    # -- failures ----------------------------------------------------------

    def test_one_rejected_contact_does_not_stop_the_rest
      rejection = Givebutter::ValidationError.new(status: 422, body: { "message" => "The name is required." })
      givebutter.fail_for("bad@example.com", rejection)
      bad = adopter("bad@example.com", adopted_at: LAST_MONTH)
      adopter("good@example.com", adopted_at: LAST_MONTH)

      result = sync

      refute_predicate result, :success?
      assert_equal 1, result.counts[:failed]
      assert_equal 1, result.counts[:created]
      assert_equal [Sync::Failure.new(person: bad, error: rejection)], result.failures
    end

    def test_a_run_with_failures_is_still_recorded
      givebutter.fail_for("bad@example.com", Givebutter::ValidationError.new(status: 422))
      adopter("bad@example.com", adopted_at: LAST_MONTH)

      sync

      assert_equal 1, @store.last_run.counts["failed"]
    end

    def test_a_failure_is_logged_with_the_person_and_the_reason
      log = StringIO.new
      rejection = Givebutter::ValidationError.new(status: 422, body: { "message" => "The name is required." })
      givebutter.fail_for("bad@example.com", rejection)
      adopter("bad@example.com", adopted_at: LAST_MONTH, id: "88")

      sync(logger: Logger.new(log))

      assert_includes log.string, "bad@example.com"
      assert_includes log.string, "Shelterluv 88"
      assert_includes log.string, "The name is required."
    end

    def test_a_rejected_api_key_aborts_without_recording_a_run
      givebutter.fail_for("pat@example.com", Givebutter::AuthenticationError.new(status: 401))
      adopter("pat@example.com", adopted_at: LAST_MONTH)
      adopter("sam@example.com", adopted_at: LAST_MONTH)

      assert_raises(Givebutter::AuthenticationError) { sync }

      assert_empty givebutter.creations
      assert_nil @store.last_run
    end

    def test_exhausted_retries_abort_without_recording_a_run
      givebutter.fail_for("pat@example.com", Givebutter::RateLimitError.new(status: 429))
      adopter("pat@example.com", adopted_at: LAST_MONTH)

      assert_raises(Givebutter::RateLimitError) { sync }

      assert_nil @store.last_run
    end

    # -- the result --------------------------------------------------------

    def test_the_result_accounts_for_every_person_exactly_once
      givebutter([build_contact(id: "1", emails: ["existing@example.com"]),
                  build_contact(id: "2", emails: ["tagged@example.com"])])
      adopter("existing@example.com", adopted_at: LAST_MONTH)
      adopter("tagged@example.com", adopted_at: LAST_MONTH, phone: "+15305550100")
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("new@example.com", adopted_at: LAST_MONTH)
      adopter("old@example.com", adopted_at: THREE_YEARS_AGO)
      adopter("skip@example.com", adopted_at: LAST_MONTH)
      adopter("nameless@example.com", adopted_at: LAST_MONTH, first_name: "", last_name: "")
      adopter(nil, adopted_at: LAST_MONTH)

      result = sync(exclusions: Exclusions.new(["skip@example.com"]))

      assert_equal 8, result.people
      assert_equal Sync::OUTCOMES, result.counts.keys
      assert_equal({ created: 2, updated: 1, existing: 1, excluded: 1, invalid_email: 1, anonymous: 0, duplicate: 1,
                     no_name: 1, failed: 0 }, result.counts)
      assert_equal 2, result.givebutter_contacts
      assert_predicate result, :success?
    end

    private

    # The fake Givebutter for this test, created on first use. Pass contacts
    # to seed it before the sync runs.
    def givebutter(contacts = nil)
      raise ArgumentError, "the fake Givebutter has already been created" if contacts && @givebutter

      @givebutter ||= FakeGivebutter.new(contacts || [])
    end

    def adopter(email, adopted_at:, added_at: adopted_at, id: nil, **details)
      register(email, id, details) { |person| @shelterluv.add(person, adopted_at: adopted_at, added_at: added_at) }
    end

    # Someone in Shelterluv who never adopted: a foster, a volunteer, a donor.
    def person(email, added_at:, id: nil, **details)
      register(email, id, details) { |person| @shelterluv.add(person, added_at: added_at) }
    end

    def register(email, id, details)
      @next_person_id = (@next_person_id || 0) + 1
      person = build_person(id: id || @next_person_id.to_s, email: email, **details)
      yield person
      person
    end

    def last_run_at(time)
      @store.record_run(mode: :full, started_at: time, finished_at: time, counts: {})
    end

    # The tag, email, phone and address tallies a sync should report: zero except as given.
    def details(**given)
      Sync::DETAILS.to_h { |detail| [detail, 0] }.merge(given)
    end

    def gifts(**given)
      Sync::GIFTS.to_h { |gift| [gift, 0] }.merge(given)
    end

    def gift(id, **fields)
      Gift.new(id: id, amount: 25.0, at: Time.utc(2026, 12, 1), payment: "card", **fields)
    end

    def sync(mode: :full, campaign: "YBLI3G", **)
      Sync.new(source: @shelterluv, givebutter: givebutter, store: @store, config: @config,
               mode: mode, campaign: campaign, clock: FixedClock.new(now: NOW), **).call
    end
  end
end
