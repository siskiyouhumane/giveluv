# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ColumnsTest < Minitest::Test
    COLUMNS = Columns.new("widget export", required: %w[ID Email], either: [["Name"], %w[First Last]],
                                           optional: %w[Phone City])

    def test_a_table_with_everything_passes_and_is_returned
      table = Table.new([%w[id EMAIL Name Phone]], path: "w.csv")

      assert_same table, COLUMNS.check!(table)
      assert_same table, Columns.new("x", required: []).check!(table)
    end

    def test_either_alternative_satisfies_the_choice
      assert COLUMNS.check!(Table.new([%w[ID Email First Last]]))
      assert COLUMNS.check!(Table.new([%w[ID Email Name]]))
    end

    def test_missing_required_columns_are_named_with_everything_the_file_should_hold
      error = assert_raises(ExportError) { COLUMNS.check!(Table.new([%w[Name Phone]], path: "w.csv")) }

      assert_equal <<~TEXT.chomp, error.message
        w.csv is missing the ID and Email columns.
        A widget export must include these columns: ID, Email, and either Name, or both First and Last.
        These columns are read when present: Phone, City.
        Export the file again with the missing columns included.
      TEXT
    end

    def test_a_missing_alternative_lists_the_choices
      error = assert_raises(ExportError) { COLUMNS.check!(Table.new([%w[ID Email First]], path: "w.csv")) }

      assert_includes error.message, "w.csv has none of these: Name; First and Last."
    end

    def test_one_missing_column_and_a_nameless_table_read_naturally
      columns = Columns.new("thing", required: %w[ID])

      error = assert_raises(ExportError) { columns.check!(Table.new([%w[Email]])) }

      assert_equal "The file is missing the ID column.\nA thing must include these columns: ID.\n" \
                   "Export the file again with the missing columns included.", error.message
    end
  end
end
