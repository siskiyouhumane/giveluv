# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ReportTest < Minitest::Test
    def setup
      @report = Report.new
    end

    def test_an_empty_report_is_just_the_header_row
      assert_equal [Report::HEADERS], rows
      assert_equal 0, @report.size
    end

    def test_a_row_carries_the_action_the_reason_the_persons_details_and_the_changes
      person = build_person(id: "1503822", emails: %w[pat@example.com pat@work.test], phone: "+15305550100",
                            address: build_address(unit: "Apt 4"), attributes: %w[Foster Volunteer])
      changes = Changes.new(tags: %w[Foster Volunteer], emails: ["pat@work.test"], phone: :add,
                            address: :add)
      @report << entry(person, :created, changes: changes)

      assert_equal ["Create", "Not in Givebutter yet; new contact, subscribed", "Pat", "Adopter",
                    "pat@example.com", "pat@work.test", "(530) 555-0100", "12 Main St", "Apt 4", "Yreka", "CA", "96097",
                    "Foster, Volunteer", "Foster, Volunteer", "pat@work.test", "Add", "Add", nil, nil, nil,
                    "1503822", nil, nil, nil, nil, nil],
                   rows.last
    end

    def test_each_outcome_has_its_own_action_and_reason
      Sync::OUTCOMES.each { |outcome| @report << entry(build_person, outcome) }

      expected = [
        ["Create", "Not in Givebutter yet; new contact, subscribed"],
        ["Update", "Already in Givebutter; changed as marked"],
        ["Skip", "Already in Givebutter with nothing to add"],
        ["Skip", "On the exclusion list"],
        ["Skip", "No usable email address"],
        ["Skip", "Anonymous donor; nothing to load"],
        ["Skip", "Same email as an earlier person in this list"],
        ["Skip", "Same donor as an earlier person in this list"],
        ["Skip", "No name in Shelterluv"],
        ["Failed", "Givebutter rejected the contact"]
      ]

      assert_equal(expected, rows.drop(1).map { |row| row.first(2) })
    end

    def test_a_matched_contacts_givebutter_id_and_name_are_shown
      @report << entry(build_person, :existing, contact: build_contact(id: "4821", first_name: "Chris",
                                                                       last_name: "Donor"))

      assert_equal "4821", cell("Givebutter ID")
      assert_equal "Chris Donor", cell("Givebutter name")
    end

    def test_the_matched_contacts_phone_and_address_are_shown_so_a_conflict_can_be_judged
      contact = build_contact(phones: ["+15305550199", "garbage"],
                              addresses: [build_givebutter_address(line2: "Apt 2"),
                                          build_givebutter_address(line1: "9 Elm St", zip: nil)])
      changes = Changes.new(tags: [], emails: [], phone: :conflict, address: :present)
      @report << entry(build_person(phone: "+15305550100"), :updated, contact: contact, changes: changes)

      assert_equal "(530) 555-0199, garbage", cell("Givebutter phone")
      assert_equal "12 Main St, Apt 2, Yreka, CA, 96097, 9 Elm St, Yreka, CA", cell("Givebutter address")
      assert_equal "Differs; see the conflict report", cell("Phone change")
      assert_equal "Givebutter has it already", cell("Address change")
    end

    def test_a_gift_is_shown_with_what_became_of_it
      gift = Gift.new(id: "7", amount: 1000, at: Pacific.time(2026, 12, 1, 20, 0, 37), payment: "card")
      @report << entry(build_person(gift: gift), :created, changes: Changes.new(tags: [], emails: [], phone: :none,
                                                                                address: :none))
      @report << entry(build_person(gift: gift), :invalid_email)
      @report << entry(build_person(gift: gift), :created, changes: Changes.new(tags: [], emails: [], phone: :none,
                                                                                address: :none))
      [[1, :recorded], [2, :gift_unattached], [3, nil]].each do |index, outcome|
        @report.entries[index - 1] = @report.entries[index - 1].with(gift: outcome)
      end

      assert_equal([["$1000.00", "2026-12-01", "Record"], ["$1000.00", "2026-12-01", "Not recorded: no contact"],
                    ["$1000.00", "2026-12-01", nil]],
                   rows.drop(1).map { |row| row.values_at(column("Amount"), column("Gift date"), column("Gift")) })
    end

    def test_a_repeat_donors_row_says_the_gift_is_still_recorded
      gift = Gift.new(id: "7", amount: 10, at: Time.utc(2026, 12, 1))
      @report << entry(build_person(gift: gift), :repeat).with(gift: :recorded)
      @report << entry(build_person(gift: gift), :repeat).with(gift: :gift_present)
      @report << entry(build_person, :duplicate)

      assert_equal(["Same donor as an earlier person in this list; their gift is still recorded",
                    "Same donor as an earlier person in this list",
                    "Same email as an earlier person in this list"], rows.drop(1).map { |row| row[1] })
      assert_equal(["Record", "Already in Givebutter", nil], rows.drop(1).map { |row| row[column("Gift")] })
    end

    def test_the_source_names_the_id_column_and_the_reasons
      report = Report.new(source: "Mightycause")
      report << entry(build_person(id: "24617235", first_name: "", last_name: ""), :no_name)
      rows = CSV.parse(report.to_csv)

      assert_includes rows.first, "Mightycause ID"
      refute_includes rows.first, "Shelterluv ID"
      assert_equal "No name in Mightycause", rows.last[1]
      assert_equal "24617235", rows.last[rows.first.index("Mightycause ID")]
      assert_equal "Mightycause", report.except(:created).source
    end

    def test_the_email_the_contact_was_matched_on_is_named
      person = build_person(emails: %w[pat@example.com pat@work.test])
      @report << entry(person, :existing, contact: build_contact, matched_on: "pat@example.com")
      @report << entry(person, :existing, contact: build_contact, matched_on: "pat@work.test")
      @report << entry(person, :created)

      assert_equal(["Primary email", "Secondary email", nil], rows.drop(1).map { |row| row[column("Matched on")] })
    end

    def test_each_kind_of_change_has_its_own_wording
      @report << entry(build_person, :updated,
                       changes: Changes.new(tags: [], emails: [], phone: :present, address: :none))
      @report << entry(build_person, :updated,
                       changes: Changes.new(tags: ["Foster"], emails: [], phone: :unusable,
                                            address: :skipped))

      assert_equal([[nil, "Givebutter has it already", nil], ["Foster", "Not usable", "Not added to a company"]],
                   rows.drop(1).map do |row|
                     row.values_at(column("Tags to add"), column("Phone change"),
                                   column("Address change"))
                   end)
    end

    def test_a_contact_created_without_an_email_says_so
      @report << entry(build_person(email: nil), :created)

      assert_equal "Not in Givebutter yet; new contact without an email", cell("Reason")
      assert_nil cell("Email")
    end

    def test_a_match_by_name_says_what_else_matched
      Report::MATCHES.each_key { |how| @report << entry(build_person(email: nil), :updated, matched_on: how) }

      assert_equal(["Name and phone", "Name and address", "Name; the contact has no email"],
                   rows.drop(1).map { |row| row[column("Matched on")] })
    end

    def test_a_skipped_person_has_no_change_columns
      @report << entry(build_person, :excluded)

      assert_equal [nil, nil, nil], rows.last.values_at(*["Tags to add", "Phone change", "Address change"].map do |h|
        column(h)
      end)
    end

    def test_an_unusable_email_is_shown_as_shelterluv_has_it
      @report << entry(build_person(email: nil, raw_email: "pat at example"), :invalid_email)

      assert_equal "pat at example", cell("Email")
    end

    def test_an_adopter_without_an_address_or_phone_leaves_those_columns_blank
      @report << entry(build_person, :created)

      assert_equal [nil] * 6, rows.last.values_at(*%w[Phone Street Unit City State ZIP].map { |h| column(h) })
    end

    def test_values_a_spreadsheet_would_run_as_formulas_are_made_plain_text
      person = build_person(first_name: "=HYPERLINK(\"http://evil.test\")", last_name: "@cmd",
                            email: nil, raw_email: "-1+1", phone: "+442079460958")
      @report << entry(person, :invalid_email)

      assert_equal "'=HYPERLINK(\"http://evil.test\")", cell("First name")
      assert_equal "'@cmd", cell("Last name")
      assert_equal "'-1+1", cell("Email")
      assert_equal "'+442079460958", cell("Phone")
    end

    def test_a_north_american_phone_number_is_written_readably
      @report << entry(build_person(phone: "+15305550100"), :created)

      assert_equal "(530) 555-0100", cell("Phone")
    end

    def test_an_unusable_phone_number_is_shown_as_shelterluv_has_it_and_marked
      @report << entry(build_person(phone: nil, raw_phone: "555-0100"), :created)

      assert_equal "555-0100 (not usable)", cell("Phone")
    end

    def test_ordinary_values_are_left_alone
      @report << entry(build_person(first_name: "Anne-Marie", last_name: "O'Brien, Jr."), :created)

      assert_equal "Anne-Marie", cell("First name")
      assert_equal "O'Brien, Jr.", cell("Last name")
    end

    def test_rows_keep_the_order_they_were_added
      @report << entry(build_person(id: "2"), :existing) << entry(build_person(id: "1"), :existing)

      assert_equal(%w[2 1], rows.drop(1).map { |row| row[column("Shelterluv ID")] })
      assert_equal 2, @report.size
    end

    def test_write_saves_utf8_with_a_byte_order_mark_for_excel
      @report << entry(build_person(first_name: "Zoë"), :created)

      Dir.mktmpdir("giveluv-report") do |dir|
        path = File.join(dir, "review.csv")
        @report.write(path)
        text = File.read(path, encoding: "UTF-8")

        assert text.start_with?(Report::BYTE_ORDER_MARK)
        assert_equal @report.to_csv, text.delete_prefix(Report::BYTE_ORDER_MARK)
        assert_includes text, "Zoë"
      end
    end

    def test_only_and_except_split_the_report_by_outcome
      @report << entry(build_person(id: "1"), :created) << entry(build_person(id: "2"), :existing) <<
        entry(build_person(id: "3"), :updated)

      kept = @report.only(:created, :updated)
      rest = @report.except(:created, :updated)

      assert_equal(%w[1 3], kept.entries.map { |e| e.person.id })
      assert_equal(%w[2], rest.entries.map { |e| e.person.id })
      assert_equal 3, @report.size
    end

    private

    def entry(person, outcome, contact: nil, matched_on: nil, changes: nil)
      Sync::Entry.new(person: person, outcome: outcome, contact: contact, matched_on: matched_on, changes: changes)
    end

    def rows
      CSV.parse(@report.to_csv)
    end

    def column(header)
      Report::HEADERS.index(header)
    end

    def cell(header)
      rows.last[column(header)]
    end
  end
end
