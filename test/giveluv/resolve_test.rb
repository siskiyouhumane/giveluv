# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ResolveTest < Minitest::Test
    include TestSupport

    DEFAULTS = { contact_id: "501", contact_name: "Chris Donor", email: "pat@example.com", first_name: "Pat",
                 last_name: "Adopter", phone: "(530) 555-0100", givebutter_phone: "(530) 555-0199",
                 street: "12 Main St", city: "Yreka", state: "CA", zip: "96097",
                 givebutter_address: "9 Elm St, Yreka, CA, 96097", source_id: "1" }.freeze

    def setup
      @contact = build_contact(id: "501", first_name: "Chris", last_name: "Donor", phones: ["+15305550199"],
                               addresses: [build_givebutter_address(id: "7", line1: "9 Elm St")])
      @log = StringIO.new
    end

    def test_applies_the_new_phone_and_address_when_the_contact_still_matches_the_report
      result = resolve(conflict)

      assert_equal({ applied: 1, remaining: 0, blank: 0 }, result.counts)
      assert_equal [FakeGivebutter::Phone.new(contact_id: "501", number: "+15305550100", names: %w[Chris Donor],
                                              texting_off: false)], givebutter.phones
      assert_equal [FakeGivebutter::Address.new(contact_id: "501", address: build_address, names: %w[Chris Donor],
                                                country: "US")], givebutter.addresses
      assert_equal details(phone_applied: 1, address_applied: 1), result.details
      assert_predicate result.remaining, :empty?
    end

    def test_a_note_names_what_was_applied_when_notes_are_on
      result = resolve(conflict(unit: "Apt 4"), notes: true)

      assert_equal 1, result.details[:notes_added]
      text = "giveluv apply, 2026-12-02: Added the phone number (530) 555-0100 as the primary, keeping the old. " \
             "Added the address 12 Main St, Apt 4, Yreka, CA, 96097 as the primary, keeping the old. From a " \
             "reviewed conflict report; source record 1."

      assert_equal [FakeGivebutter::Note.new(contact_id: "501", text: text)], givebutter.notes
    end

    def test_a_note_covers_only_the_detail_applied_and_a_refused_note_is_a_warning
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422, body: "no"), step: :note)

      result = resolve(conflict(street: nil), notes: true)

      assert_equal({ applied: 1, remaining: 0, blank: 0 }, result.counts)
      assert_equal 1, result.details[:notes_rejected]
      assert_includes @log.string, "note rejected: pat@example.com [Givebutter 501]"
      assert_empty givebutter.notes
    end

    def test_nothing_is_noted_on_a_dry_run_or_when_nothing_was_applied
      resolve(conflict, dry_run: true, notes: true)
      resolve(conflict(phone: nil, givebutter_address: "changed"), notes: true)

      assert_empty givebutter.notes
    end

    def test_a_blank_detail_is_left_alone
      resolve(conflict(phone: nil))

      assert_empty givebutter.phones
      assert_equal 1, givebutter.addresses.size
    end

    def test_a_row_with_nothing_new_is_counted_and_not_fetched
      result = resolve(conflict(phone: nil, street: nil))

      assert_equal 1, result.counts[:blank]
      assert_empty givebutter.fetched
    end

    def test_a_contact_whose_phone_changed_since_is_held_back_with_its_current_details
      @contact = @contact.with(phones: ["+15305550177"])

      result = resolve(conflict(street: nil))

      assert_equal 1, result.counts[:remaining]
      assert_empty givebutter.phones
      held = result.remaining.first

      assert_equal "(530) 555-0177", held.givebutter_phone
      assert_equal "(530) 555-0100", held.phone
      assert_equal "Givebutter's phone number changed since the report; check the new value", held.note
      assert_includes @log.string, "held: pat@example.com [Givebutter 501]"
    end

    def test_when_only_the_address_changed_the_phone_is_applied_and_the_held_row_keeps_just_the_address
      @contact = @contact.with(addresses: [build_givebutter_address(id: "8", line1: "1 Oak St")])

      result = resolve(conflict)

      assert_equal 1, givebutter.phones.size
      assert_empty givebutter.addresses
      held = result.remaining.first

      assert_nil held.phone
      assert_equal "12 Main St", held.street
      assert_equal "1 Oak St, Yreka, CA, 96097", held.givebutter_address
      assert_equal details(phone_applied: 1, address_stale: 1), result.details
    end

    def test_an_unreadable_phone_or_a_street_only_address_is_held_back
      result = resolve(conflict(phone: "call me", city: nil, state: nil, zip: nil))

      assert_empty givebutter.calls
      assert_equal "The new phone number can't be read; The new address needs a city, state or ZIP",
                   result.remaining.first.note
      assert_equal details(phone_unusable: 1, address_unusable: 1), result.details
    end

    def test_a_contact_that_no_longer_exists_is_held_back
      result = resolve(conflict(contact_id: "999"))

      assert_equal "No contact with this id in Givebutter", result.remaining.first.note
      assert_equal "(530) 555-0199", result.remaining.first.givebutter_phone
    end

    def test_a_company_is_held_back
      @contact = @contact.with(type: "company")

      result = resolve(conflict)

      assert_equal "The contact is a company", result.remaining.first.note
      assert_empty givebutter.calls
    end

    def test_a_contact_with_no_last_name_borrows_the_rows
      @contact = @contact.with(first_name: "Chris", last_name: "")

      resolve(conflict(last_name: "Adopter"))

      assert_equal [%w[Chris Adopter]], givebutter.phones.map(&:names)
    end

    def test_a_rejected_change_is_a_failure_and_held_back
      givebutter.fail_for("pat@example.com", Givebutter::ValidationError.new(status: 422, body: "Bad phone"),
                          step: :phone)

      result = resolve(conflict(street: nil))

      refute_predicate result, :success?
      assert_includes result.remaining.first.note, "Givebutter rejected the phone"
      assert_equal details(phone_rejected: 1), result.details
    end

    def test_a_dry_run_checks_everything_and_changes_nothing
      result = resolve(conflict, dry_run: true)

      assert_equal details(phone_applied: 1, address_applied: 1), result.details
      assert_equal ["501"], givebutter.fetched
      assert_empty givebutter.calls
    end

    def test_a_rejected_key_aborts
      givebutter.fail_for("pat@example.com", Givebutter::AuthenticationError.new(status: 401), step: :phone)

      assert_raises(Givebutter::AuthenticationError) { resolve(conflict) }
    end

    private

    def conflict(**overrides)
      Conflicts::Conflict.new(**DEFAULTS, **overrides)
    end

    def givebutter
      @givebutter ||= FakeGivebutter.new([@contact])
    end

    def resolve(*conflicts, dry_run: false, notes: false)
      Resolve.new(conflicts: Conflicts.new(conflicts), givebutter: givebutter, config: Config.new({ "notes" => notes }),
                  dry_run: dry_run, logger: Logger.new(@log), clock: FixedClock.new(now: Time.utc(2026, 12, 2))).call
    end

    def details(**given)
      Resolve::DETAILS.to_h { |detail| [detail, 0] }.merge(given)
    end
  end
end
