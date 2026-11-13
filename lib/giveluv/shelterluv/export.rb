# frozen_string_literal: true

require "date"

module Giveluv
  module Shelterluv
    # Adopters read from a Shelterluv custom report instead of the API. It
    # answers the same `adopters(since:)` as Client, so a dry run or report
    # works without an API key.
    #
    # The report needs Person ID, Primary Email and Date Created columns, and
    # either a Name column or First Name and Last Name. Street Address 1,
    # Street Address 2, City, State, Zip and Primary Phone are used when
    # present. Shelterluv doesn't export an adoption date, so Date Created,
    # when the person was added, stands in for it.
    class Export
      REQUIRED = ["Person ID", "Primary Email", "Date Created"].freeze
      NAME_COLUMNS = ["First Name", "Last Name"].freeze

      # Month, day and year, as US spreadsheets write dates.
      US_DATE = %r{\A(\d{1,2})/(\d{1,2})/(\d{4})}

      def self.load(path) = new(Table.load(path))

      def initialize(table)
        table.require(*REQUIRED)
        table.require("Name") unless NAME_COLUMNS.all? { |column| table.column?(column) }
        @source = table.path
        @adoptions = table.map { |row| [created_at(row), person(row)] }
      end

      # Everyone in the report, in the report's order; with `since`, only
      # those created at or after that time.
      def adopters(since: nil)
        return to_enum(:adopters, since: since) unless block_given?

        @adoptions.each { |created_at, person| yield person if since.nil? || created_at >= since }
      end

      private

      def person(row)
        first_name, last_name = name(row)
        Person.from_api(
          "ID" => text(row["Person ID"]), "Firstname" => first_name, "Lastname" => last_name,
          "Email" => text(row["Primary Email"]), "Phone" => text(row["Primary Phone"]),
          "Street" => text(row["Street Address 1"]), "Apartment" => text(row["Street Address 2"]),
          "City" => text(row["City"]), "State" => text(row["State"]), "Zip" => zip(row["Zip"])
        )
      end

      # A single Name column is split on its last word: "Mary Ann Smith" is
      # Mary Ann / Smith. A one-word name is all first name.
      def name(row)
        return [text(row["First Name"]), text(row["Last Name"])] if row["First Name"] || row["Last Name"]

        words = text(row["Name"]).split
        last_name = words.size > 1 ? words.pop : ""
        [words.join(" "), last_name]
      end

      # A spreadsheet turns a ZIP code into a number and drops a leading zero.
      def zip(value)
        code = text(value)
        code.match?(/\A\d{3,4}\z/) ? code.rjust(5, "0") : code
      end

      def created_at(row)
        value = row["Date Created"]
        return value.getutc if value.is_a?(Time)

        parse_date(text(value)) || raise(ExportError, "#{@source}: unreadable Date Created #{value.inspect}")
      end

      def parse_date(text)
        return nil if text.empty?

        date = text.match(US_DATE)
        return Time.utc(date[3].to_i, date[1].to_i, date[2].to_i) if date

        date = Date.parse(text)
        Time.utc(date.year, date.month, date.day)
      rescue Date::Error
        nil
      end

      def text(value)
        value.to_s.strip
      end
    end
  end
end
