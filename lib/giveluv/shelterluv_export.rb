# frozen_string_literal: true

require "date"

module Giveluv
  # People read from Shelterluv custom reports instead of the API. It
  # answers the same `people(since:)` and `adopters(since:)` as Client, so
  # a sync can run from files when the API isn't available.
  #
  # Each report needs the columns COLUMNS names: Person ID and Primary
  # Email, and either a Name column or First Name and Last Name. The rest
  # are used when present. A report lacking a needed column is refused with
  # a message listing everything to include.
  # Several reports are read in turn, and a person in more than one is
  # taken from the first. A report can't say who adopted, so everyone in it
  # counts as an adopter, and Date Created, when the person was added,
  # stands in for the adoption date.
  class ShelterluvExport
    NAME_COLUMNS = ["First Name", "Last Name"].freeze
    COLUMNS = Columns.new("Shelterluv people report",
                          required: ["Person ID", "Primary Email"], either: [["Name"], NAME_COLUMNS],
                          optional: ["Street Address 1", "Street Address 2", "City", "State", "Zip", "Primary Phone",
                                     "Secondary Email", "Attributes", "Dangerous Flag", "Date Created"])

    # Month, day and year, as US spreadsheets write dates.
    US_DATE = %r{\A(\d{1,2})/(\d{1,2})/(\d{4})}

    def self.load(*paths) = new(*paths.map { |path| Table.load(path) })

    def initialize(*tables)
      @rows = tables.flat_map { |table| rows_in(table) }.uniq { |_, person| person.id }
    end

    # Everyone in the reports, in their order; with `since`, only those
    # created at or after that time, or with no Date Created.
    def people(since: nil)
      return to_enum(:people, since: since) unless block_given?

      @rows.each { |created_at, person| yield person if since.nil? || created_at.nil? || created_at >= since }
    end
    alias adopters people

    private

    def rows_in(table)
      COLUMNS.check!(table)
      table.map { |row| [created_at(row, table.path), person(row)] }
    end

    def person(row)
      first_name, last_name = name(row)
      Person.from_api(
        "ID" => text(row["Person ID"]), "Firstname" => first_name, "Lastname" => last_name,
        "Email" => text(row["Primary Email"]), "Secondary Email" => text(row["Secondary Email"]),
        "Phone" => text(row["Primary Phone"]), "Attributes" => text(row["Attributes"]),
        "Dangerous" => text(row["Dangerous Flag"] || row["Dangerous"]), **address(row)
      )
    end

    def address(row)
      { "Street" => text(row["Street Address 1"]), "Apartment" => text(row["Street Address 2"]),
        "City" => text(row["City"]), "State" => text(row["State"]), "Zip" => zip(row["Zip"]) }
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

    def created_at(row, source)
      value = row["Date Created"]
      return value.getutc if value.is_a?(Time)
      return nil if text(value).empty?

      parse_date(text(value)) || raise(ExportError, "#{source}: unreadable Date Created #{value.inspect}")
    end

    def parse_date(text)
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
