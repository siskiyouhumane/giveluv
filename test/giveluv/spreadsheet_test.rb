# frozen_string_literal: true

require "test_helper"

module Giveluv
  class SpreadsheetTest < Minitest::Test
    include TestSupport

    def setup
      @dir = Dir.mktmpdir("giveluv-xlsx")
      @path = File.join(@dir, "report.xlsx")
    end

    def teardown
      super
      FileUtils.remove_entry(@dir)
    end

    def test_reads_each_kind_of_cell_as_a_ruby_value
      Xlsx.write(@path, [["Date", "ID", "Zip", "Score", "Active"],
                         [Time.utc(2024, 11, 13), "SISK-P-1", 96_025, 2.5, true]])

      rows = Spreadsheet.read(@path)

      assert_equal [["Date", "ID", "Zip", "Score", "Active"],
                    [Time.utc(2024, 11, 13), "SISK-P-1", 96_025, 2.5, true]], rows
    end

    def test_a_missing_cell_leaves_a_gap_so_columns_line_up
      Xlsx.write(@path, [["A", "B", "C"], ["a", nil, "c"], [nil, nil, "only c"]])

      assert_equal [["A", "B", "C"], ["a", nil, "c"], [nil, nil, "only c"]], Spreadsheet.read(@path)
    end

    def test_whole_numbers_come_back_as_integers
      Xlsx.write(@path, [[96_025.0, 12.0, 0.5]])

      assert_equal [[96_025, 12, 0.5]], Spreadsheet.read(@path)
    end

    def test_rich_text_and_inline_strings_are_read_as_plain_text
      Xlsx.write(@path, [[Xlsx::Rich.new(["Mary ", "Smith"]), Xlsx::Inline.new("Yreka"), "a & b <c>"]])

      assert_equal [["Mary Smith", "Yreka", "a & b <c>"]], Spreadsheet.read(@path)
    end

    def test_dates_keep_their_time_of_day
      Xlsx.write(@path, [[Time.utc(2024, 11, 13, 10, 30, 15)]])

      assert_equal [[Time.utc(2024, 11, 13, 10, 30, 15)]], Spreadsheet.read(@path)
    end

    def test_a_custom_date_format_is_recognized
      Xlsx.write(@path, [[Time.utc(2026, 1, 2)]], date_format: "mm/dd/yyyy")

      assert_equal [[Time.utc(2026, 1, 2)]], Spreadsheet.read(@path)
    end

    def test_a_custom_number_format_mentioning_days_only_in_quotes_is_not_a_date
      Xlsx.write(@path, [[Time.utc(2026, 1, 2)]], date_format: '0 "days"')

      assert_equal [[46_024]], Spreadsheet.read(@path)
    end

    def test_the_1904_date_system_is_honoured
      Xlsx.write(@path, [[Time.utc(2026, 1, 2)]], date1904: true)

      assert_equal [[Time.utc(2026, 1, 2)]], Spreadsheet.read(@path)
    end

    def test_the_first_sheet_is_found_through_the_workbook_relationships
      Xlsx.write(@path, [["found"]], sheet: "worksheets/data.xml")

      assert_equal [["found"]], Spreadsheet.read(@path)
    end

    def test_columns_past_z_are_placed_correctly
      Xlsx.write(@path, [Array.new(28) { |i| i }])

      assert_equal [Array.new(28) { |i| i }], Spreadsheet.read(@path)
    end

    def test_a_file_that_is_not_a_zip_is_an_export_error
      File.write(@path, "Date,ID\n")

      error = assert_raises(ExportError) { Spreadsheet.read(@path) }

      assert_includes error.message, "not a spreadsheet"
    end

    def test_a_zip_without_a_workbook_is_an_export_error
      buffer = Zip::OutputStream.write_buffer { |zip| zip.put_next_entry("hello.txt") && zip.write("hi") }
      File.binwrite(@path, buffer.string)

      error = assert_raises(ExportError) { Spreadsheet.read(@path) }

      assert_includes error.message, "missing xl/workbook.xml"
    end
  end
end
