# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Shelterluv
    class ExportTest < Minitest::Test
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

      def test_a_one_word_name_is_all_first_name
        export = export([[Time.utc(2026, 3, 1), "1", "Cher", nil, nil, nil, nil, nil, nil, nil]])

        assert_equal [["Cher", ""]], names(export)
      end

      def test_separate_first_and_last_name_columns_are_preferred
        table = Table.new([["Person ID", "Primary Email", "Date Created", "Name", "First Name", "Last Name"],
                           ["1", "pat@example.com", "2026-03-01", "Ignored Name", "Pat", "Van Der Berg"]])

        assert_equal [["Pat", "Van Der Berg"]], names(Export.new(table))
      end

      def test_a_zip_code_that_lost_its_leading_zero_gets_it_back
        export = export([[Time.utc(2026, 3, 1), "1", "Pat Adopter", "1 Elm St", nil, "Boston", "MA", 2134, nil, nil]])

        assert_equal "02134", export.adopters.first.address.zip
      end

      def test_optional_columns_may_be_absent
        table = Table.new([["Person ID", "Name", "Primary Email", "Date Created"],
                           ["1", "Pat Adopter", "pat@example.com", "2026-03-01"]])

        person = Export.new(table).adopters.first

        assert_nil person.address
        assert_nil person.phone
        assert_equal "pat@example.com", person.email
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

        assert_equal %w[iso us], Export.new(table).adopters(since: Time.utc(2026, 3, 1)).map(&:id)
        assert_empty Export.new(table).adopters(since: Time.utc(2026, 3, 2)).to_a
      end

      def test_an_unreadable_date_is_an_export_error
        table = Table.new([["Person ID", "Name", "Primary Email", "Date Created"], ["1", "A B", nil, "someday"]],
                          path: "report.xlsx")

        error = assert_raises(ExportError) { Export.new(table) }

        assert_equal 'report.xlsx: unreadable Date Created "someday"', error.message
      end

      def test_missing_columns_are_named
        table = Table.new([["Person ID", "Name"]], path: "report.xlsx")

        error = assert_raises(ExportError) { Export.new(table) }

        assert_equal "report.xlsx has no Primary Email, Date Created columns", error.message
      end

      def test_a_report_without_any_name_column_is_an_export_error
        table = Table.new([["Person ID", "Primary Email", "Date Created", "First Name"]], path: "report.xlsx")

        error = assert_raises(ExportError) { Export.new(table) }

        assert_equal "report.xlsx has no Name column", error.message
      end

      private

      def export(rows)
        Export.new(Table.new([HEADERS, *rows]))
      end

      def names(export)
        export.adopters.map { |person| [person.first_name, person.last_name] }
      end
    end
  end
end
