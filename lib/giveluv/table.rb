# frozen_string_literal: true

require "csv"

module Giveluv
  # A file of rows under a header row, read from a .csv or .xlsx export.
  # Columns are looked up by header, ignoring case and surrounding space, so
  # exports survive a system renaming "Zip" to "ZIP".
  class Table
    include Enumerable

    # One row, addressable by column header.
    Row = Struct.new(:table, :cells) do
      def [](header)
        index = table.index(header)
        index && cells[index]
      end
    end

    attr_reader :path, :headers

    def self.load(path)
      raise ExportError, "No such file: #{path}" unless File.file?(path)

      case File.extname(path).downcase
      when ".csv" then new(CSV.read(path, encoding: "bom|utf-8"), path: path)
      when ".xlsx" then new(Spreadsheet.read(path), path: path)
      else raise ExportError, "#{path}: expected a .csv or .xlsx file"
      end
    rescue CSV::MalformedCSVError => e
      raise ExportError, "#{path} is not valid CSV: #{e.message}"
    end

    def initialize(rows, path: nil)
      headers, *@rows = rows
      @path = path
      @headers = Array(headers).map { |header| header.to_s.strip }
      @index = @headers.each_with_index.to_h { |header, index| [normalize(header), index] }
      @rows.reject! { |row| row.nil? || row.all?(&:nil?) }
    end

    def index(header) = @index[normalize(header)]
    def column?(header) = @index.key?(normalize(header))
    def size = @rows.size

    # Raises unless every named column is present.
    def require(*names)
      missing = names.reject { |name| column?(name) }
      return self if missing.empty?

      raise ExportError, "#{path || 'The export'} has no #{missing.join(', ')} column#{'s' if missing.size > 1}"
    end

    def each
      return to_enum(:each) unless block_given?

      @rows.each { |cells| yield Row.new(self, cells) }
    end

    private

    def normalize(header)
      header.to_s.strip.squeeze(" ").downcase
    end
  end
end
