# frozen_string_literal: true

require "test_helper"

module Giveluv
  class TableTest < Minitest::Test
    include TestSupport

    def setup
      @dir = Dir.mktmpdir("giveluv-table")
    end

    def teardown
      super
      FileUtils.remove_entry(@dir)
    end

    def test_loads_a_csv_with_a_byte_order_mark_and_trims_headers
      path = write("people.csv", "﻿\"Person ID\",\" Primary Email \"\n1,pat@example.com\n")

      table = Table.load(path)

      assert_equal ["Person ID", "Primary Email"], table.headers
      assert_equal(["pat@example.com"], table.map { |row| row["Primary Email"] })
    end

    def test_loads_an_xlsx
      path = Xlsx.write(File.join(@dir, "people.xlsx"), [%w[Zip Name], [96_097, "Pat"]])

      table = Table.load(path)

      assert_equal([[96_097, "Pat"]], table.map { |row| [row["Zip"], row["Name"]] })
    end

    def test_columns_are_found_regardless_of_case_and_spacing
      table = Table.new([["Primary  Email"], ["pat@example.com"]])

      assert table.column?("primary email")
      assert_equal "pat@example.com", table.first["PRIMARY EMAIL"]
    end

    def test_an_absent_column_reads_as_nil
      table = Table.new([["Name"], ["Pat"]])

      refute table.column?("Phone")
      assert_nil table.first["Phone"]
    end

    def test_blank_rows_are_dropped
      table = Table.new([["Name"], ["Pat"], [nil], [], ["Sam"]])

      assert_equal 2, table.size
      assert_equal(%w[Pat Sam], table.map { |row| row["Name"] })
    end

    def test_require_names_every_missing_column
      table = Table.new([["Name"]], path: "people.csv")

      error = assert_raises(ExportError) { table.require("Name", "Email", "Phone") }

      assert_equal "people.csv has no Email, Phone columns", error.message
    end

    def test_require_returns_the_table_when_satisfied
      table = Table.new([["Name"]])

      assert_same table, table.require("name")
    end

    def test_a_missing_file_is_an_export_error
      error = assert_raises(ExportError) { Table.load(File.join(@dir, "nope.csv")) }

      assert_includes error.message, "No such file"
    end

    def test_an_unknown_extension_is_an_export_error
      path = write("people.numbers", "x")

      error = assert_raises(ExportError) { Table.load(path) }

      assert_includes error.message, "expected a .csv or .xlsx file"
    end

    def test_malformed_csv_is_an_export_error
      path = write("people.csv", "Name\n\"unclosed\n")

      error = assert_raises(ExportError) { Table.load(path) }

      assert_includes error.message, "not valid CSV"
    end

    private

    def write(name, text)
      path = File.join(@dir, name)
      File.write(path, text)
      path
    end
  end
end
