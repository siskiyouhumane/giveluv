# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ReportTest < Minitest::Test
    def setup
      @report = Report.new(months: 24)
    end

    def test_an_empty_report_is_just_the_header_row
      assert_equal [Report::HEADERS], rows
      assert_equal 0, @report.size
    end

    def test_a_row_carries_the_action_the_reason_and_the_adopters_details
      person = build_person(id: "1503822", email: "pat@example.com", phone: "+15305550100",
                            address: build_address(unit: "Apt 4"))
      @report << entry(person, :created_active)

      assert_equal ["Create, subscribed", "Adopted in the last 24 months", "Pat", "Adopter", "pat@example.com",
                    "(530) 555-0100", "12 Main St", "Apt 4", "Yreka", "CA", "96097", "1503822", nil],
                   rows.last
    end

    def test_each_outcome_has_its_own_action_and_reason
      Sync::OUTCOMES.each { |outcome| @report << entry(build_person, outcome) }

      expected = [
        ["Create, subscribed", "Adopted in the last 24 months"],
        ["Create, unsubscribed", "Last adopted more than 24 months ago"],
        ["Update", "Already in Givebutter with the tag; phone and address refreshed from Shelterluv"],
        ["Skip", "Already in Givebutter without the tag; left alone"],
        ["Skip", "On the exclusion list"],
        ["Skip", "No usable email address"],
        ["Skip", "Same email as an earlier adopter in this list"],
        ["Failed", "Givebutter rejected the contact"]
      ]

      assert_equal(expected, rows.drop(1).map { |row| row.first(2) })
    end

    def test_reasons_use_the_reports_own_window
      report = Report.new(months: 36)
      report << entry(build_person, :created_inactive)

      assert_includes report.to_csv, "Last adopted more than 36 months ago"
    end

    def test_a_matched_contacts_givebutter_id_is_shown
      @report << entry(build_person, :existing, contact: build_contact(id: "4821"))

      assert_equal "4821", rows.last.last
    end

    def test_an_unusable_email_is_shown_as_shelterluv_has_it
      @report << entry(build_person(email: nil, raw_email: "pat at example"), :invalid_email)

      assert_equal "pat at example", cell("Email")
    end

    def test_an_adopter_without_an_address_or_phone_leaves_those_columns_blank
      @report << entry(build_person, :created_active)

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
      @report << entry(build_person(phone: "+15305550100"), :created_active)

      assert_equal "(530) 555-0100", cell("Phone")
    end

    def test_an_unusable_phone_number_is_shown_as_shelterluv_has_it_and_marked
      @report << entry(build_person(phone: nil, raw_phone: "555-0100"), :created_active)

      assert_equal "555-0100 (not usable)", cell("Phone")
    end

    def test_ordinary_values_are_left_alone
      @report << entry(build_person(first_name: "Anne-Marie", last_name: "O'Brien, Jr."), :created_active)

      assert_equal "Anne-Marie", cell("First name")
      assert_equal "O'Brien, Jr.", cell("Last name")
    end

    def test_rows_keep_the_order_they_were_added
      @report << entry(build_person(id: "2"), :existing) << entry(build_person(id: "1"), :existing)

      assert_equal(%w[2 1], rows.drop(1).map { |row| row[column("Shelterluv ID")] })
      assert_equal 2, @report.size
    end

    def test_write_saves_utf8_with_a_byte_order_mark_for_excel
      @report << entry(build_person(first_name: "Zoë"), :created_active)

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
      @report << entry(build_person(id: "1"), :created_active) << entry(build_person(id: "2"), :existing) <<
        entry(build_person(id: "3"), :created_inactive)

      kept = @report.only(:created_active, :created_inactive)
      rest = @report.except(:created_active, :created_inactive)

      assert_equal(%w[1 3], kept.entries.map { |e| e.person.id })
      assert_equal(%w[2], rest.entries.map { |e| e.person.id })
      assert_equal [24, 24, 3], [kept.months, rest.months, @report.size]
    end

    private

    def entry(person, outcome, contact: nil)
      Sync::Entry.new(person: person, outcome: outcome, contact: contact)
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
