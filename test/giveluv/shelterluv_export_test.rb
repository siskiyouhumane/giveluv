# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ShelterluvExportTest < Minitest::Test
    HEADERS = ["Date Created", "Person ID", "Name", "Street Address 1", "Street Address 2", "City", "State", "Zip",
               "Primary Phone", "Primary Email"].freeze

    def test_builds_a_person_from_a_report_row
      export = export([[Time.utc(2026, 3, 1), "SISK-P-10", "Mary Ann Smith-Jones", "12 Main St", "Apt 4", "Yreka",
                        "CA", 96_097, "(530) 555-0100", " Mary@Example.com "]])

      person = export.adopters.first

      assert_equal Person.new(id: "SISK-P-10", first_name: "Mary Ann", last_name: "Smith-Jones",
                              email: "mary@example.com", raw_email: "Mary@Example.com",
                              phone: "+15305550100", raw_phone: "(530) 555-0100",
                              address: Address.new(street: "12 Main St", unit: "Apt 4", city: "Yreka", state: "CA",
                                                   zip: "96097")), person
    end

    def test_attributes_are_read_when_the_report_has_them
      table = Table.new([["Person ID", "Name", "Primary Email", "Date Created", "Attributes"],
                         ["1", "Pat Adopter", "pat@example.com", "2026-03-01", "Foster; Volunteer"]])

      assert_equal %w[Foster Volunteer], ShelterluvExport.new(table).people.first.attributes
    end

    def test_several_reports_are_read_in_turn_and_a_repeated_person_is_taken_from_the_first
      first = Table.new([["Person ID", "Name", "Primary Email"], ["1", "Pat Adopter", "pat@example.com"],
                         ["2", "Sam Adopter", "sam@example.com"]])
      second = Table.new([["Person ID", "Name", "Primary Email"], ["2", "Sam Older", "old@example.com"],
                          ["3", "Kim Adopter", "kim@example.com"]])

      people = ShelterluvExport.new(first, second).people.to_a

      assert_equal %w[1 2 3], people.map(&:id)
      assert_equal "sam@example.com", people[1].email
    end

    def test_a_secondary_email_and_a_dangerous_flag_column_are_read
      table = Table.new([["Person ID", "Name", "Primary Email", "Secondary Email", "Dangerous Flag"],
                         ["1", "Pat Adopter", "pat@example.com", "pat@work.test", "Yes"]])

      person = ShelterluvExport.new(table).people.first

      assert_equal %w[pat@example.com pat@work.test], person.emails
      assert_equal ["Dangerous"], person.attributes
    end

    def test_a_dangerous_column_becomes_the_attribute
      table = Table.new([["Person ID", "Name", "Primary Email", "Dangerous"],
                         ["1", "Pat Adopter", "pat@example.com", "Yes"],
                         ["2", "Sam Adopter", "sam@example.com", "No"]])

      assert_equal [["Dangerous"], []], ShelterluvExport.new(table).people.map(&:attributes)
    end

    def test_people_and_adopters_are_the_same_feed
      export = export([[Time.utc(2026, 3, 1), "1", "Pat Adopter", nil, nil, nil, nil, nil, nil, nil]])

      assert_equal export.adopters.to_a, export.people.to_a
      assert_empty export.people(since: Time.utc(2026, 4, 1)).to_a
    end

    def test_a_one_word_name_is_all_first_name
      export = export([[Time.utc(2026, 3, 1), "1", "Cher", nil, nil, nil, nil, nil, nil, nil]])

      assert_equal [["Cher", ""]], names(export)
    end

    def test_separate_first_and_last_name_columns_are_preferred
      table = Table.new([["Person ID", "Primary Email", "Date Created", "Name", "First Name", "Last Name"],
                         ["1", "pat@example.com", "2026-03-01", "Ignored Name", "Pat", "Van Der Berg"]])

      assert_equal [["Pat", "Van Der Berg"]], names(ShelterluvExport.new(table))
    end

    def test_a_zip_code_that_lost_its_leading_zero_gets_it_back
      export = export([[Time.utc(2026, 3, 1), "1", "Pat Adopter", "1 Elm St", nil, "Boston", "MA", 2134, nil, nil]])

      assert_equal "02134", export.adopters.first.address.zip
    end

    def test_optional_columns_may_be_absent
      table = Table.new([["Person ID", "Name", "Primary Email"], ["1", "Pat Adopter", "pat@example.com"]])

      person = ShelterluvExport.new(table).adopters.first

      assert_nil person.address
      assert_nil person.phone
      assert_equal "pat@example.com", person.email
      assert_equal 1, ShelterluvExport.new(table).people(since: Time.utc(2030, 1, 1)).count
    end

    def test_a_blank_date_created_is_allowed
      table = Table.new([["Person ID", "Name", "Primary Email", "Date Created"], ["1", "A B", nil, ""]])

      assert_equal 1, ShelterluvExport.new(table).people(since: Time.utc(2030, 1, 1)).count
    end

    def test_since_keeps_people_created_at_or_after_that_time
      export = export([[Time.utc(2026, 3, 1), "old", "A B", nil, nil, nil, nil, nil, nil, nil],
                       [Time.utc(2026, 6, 1), "edge", "C D", nil, nil, nil, nil, nil, nil, nil],
                       [Time.utc(2026, 9, 1), "new", "E F", nil, nil, nil, nil, nil, nil, nil]])

      assert_equal %w[old edge new], export.adopters.map(&:id)
      assert_equal %w[edge new], export.adopters(since: Time.utc(2026, 6, 1)).map(&:id)
    end

    def test_adopters_is_an_enumerator_without_a_block
      export = export([[Time.utc(2026, 3, 1), "1", "A B", nil, nil, nil, nil, nil, nil, nil]])

      assert_kind_of Enumerator, export.adopters
      assert_equal 1, export.adopters.count
    end

    def test_dates_written_as_text_are_read
      table = Table.new([["Person ID", "Name", "Primary Email", "Date Created"],
                         ["iso", "A B", nil, "2026-03-01 14:00:00"],
                         ["us", "C D", nil, "3/1/2026"]])

      assert_equal %w[iso us], ShelterluvExport.new(table).adopters(since: Time.utc(2026, 3, 1)).map(&:id)
      assert_empty ShelterluvExport.new(table).adopters(since: Time.utc(2026, 3, 2)).to_a
    end

    def test_an_unreadable_date_is_an_export_error
      table = Table.new([["Person ID", "Name", "Primary Email", "Date Created"], ["1", "A B", nil, "someday"]],
                        path: "report.xlsx")

      error = assert_raises(ExportError) { ShelterluvExport.new(table) }

      assert_equal 'report.xlsx: unreadable Date Created "someday"', error.message
    end

    def test_missing_columns_are_named
      table = Table.new([["Person ID", "Name"]], path: "report.xlsx")

      error = assert_raises(ExportError) { ShelterluvExport.new(table) }

      assert_includes error.message, "report.xlsx is missing the Primary Email column."
      assert_includes error.message, "either Name, or both First Name and Last Name."
    end

    def test_a_report_without_any_name_column_is_an_export_error
      table = Table.new([["Person ID", "Primary Email", "First Name"]], path: "report.xlsx")

      error = assert_raises(ExportError) { ShelterluvExport.new(table) }

      assert_includes error.message, "report.xlsx has none of these: Name; First Name and Last Name."
    end

    private

    def export(rows)
      ShelterluvExport.new(Table.new([HEADERS, *rows]))
    end

    def names(export)
      export.adopters.map { |person| [person.first_name, person.last_name] }
    end
  end
end
