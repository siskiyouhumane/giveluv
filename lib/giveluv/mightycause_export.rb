# frozen_string_literal: true

module Giveluv
  # The donors in one or more Mightycause donation exports, as people the
  # sync can load. It answers `people` as ShelterluvAPI does, so a
  # Sync in :import mode can read it.
  #
  # Each row is one donation: the donor's name, email, address and phone,
  # and the gift itself (amount, date and time, payment method, event,
  # designation and dedication), which becomes a Giveluv::Gift on the
  # person when the file has Amount and Date columns. A donor who gave
  # more than once appears once per gift; the sync takes the first row for
  # an email as the person and records every row's gift. Anonymous gifts
  # have "Anonymous" for a name and an email; they are marked as such and
  # never loaded. A donor with a name but no email, as a check brings, is
  # loaded all the same so the gift has a contact to go on.
  #
  # Mightycause names its phone column after the custom field that asked
  # for it ("Primary Phone Number (ID9681)"), so the column is found by the
  # start of its name.
  class MightycauseExport
    GIFT_COLUMNS = %w[Amount Date].freeze
    PHONE_COLUMN = "primary phone number"
    ANONYMOUS = "Anonymous"
    COLUMNS = Columns.new("Mightycause donations export",
                          required: ["Tracking #", "Donor First Name", "Donor Last Name", "Email"],
                          optional: ["Amount", "Date", "Time (Pacific)", "Payment Method", "Refund", "Address", "City",
                                     "State", "Zip", "Primary Phone Number", "Giving Event Name", "Designation",
                                     "Dedication Type", "Dedication Name"])

    # Month, day and year, then hours, minutes and seconds, as the file writes them.
    US_DATE = %r{\A(\d{1,2})/(\d{1,2})/(\d{4})\z}
    CLOCK = /\A(\d{1,2}):(\d{2})(?::(\d{2}))?\z/

    # Reads the exports at `paths`. Every person gets `tags`, which become
    # Givebutter tags, so one import can mark everyone in it.
    def self.load(*paths, tags: []) = new(*paths.map { |path| Table.load(path) }, tags: tags)

    def initialize(*tables, tags: [])
      @tags = tags.map(&:to_s).map(&:strip).reject(&:empty?)
      @people = tables.flat_map { |table| people_in(table) }
    end

    # Everyone in the exports, in file order. `since` is accepted so a Sync
    # can call this as it calls Shelterluv, but an export knows no dates.
    def people(since: nil) # rubocop:disable Lint/UnusedMethodArgument
      @people.each
    end

    def size = @people.size

    private

    def people_in(table)
      COLUMNS.check!(table)
      phone_column = table.headers.find { |header| header.downcase.start_with?(PHONE_COLUMN) }
      gifts = GIFT_COLUMNS.all? { |column| table.column?(column) }
      table.map { |row| person(row, phone_column, gifts) }
    end

    def person(row, phone_column, gifts)
      person = Person.from_api(fields(row, phone_column))
      person = person.with(anonymous: true) if anonymous?(row)
      gifts ? person.with(gift: gift(row, person.id)) : person
    end

    # Mightycause writes "Anonymous" for the name and the email of a donor
    # who chose not to be named.
    def anonymous?(row)
      ["Donor First Name", "Donor Last Name", "Email"].any? { |column| text(row[column]).casecmp?(ANONYMOUS) }
    end

    def fields(row, phone_column)
      { "ID" => text(row["Tracking #"]), "Firstname" => text(row["Donor First Name"]),
        "Lastname" => text(row["Donor Last Name"]), "Email" => text(row["Email"]),
        "Phone" => phone_column && text(row[phone_column]), "Attributes" => @tags,
        "Street" => text(row["Address"]), "City" => text(row["City"]), "State" => text(row["State"]),
        "Zip" => zip(row["Zip"]) }
    end

    # The row's gift, or nil when it has no readable amount or date.
    def gift(row, id)
      amount = amount(row["Amount"])
      at = time(row["Date"], row["Time (Pacific)"])
      return nil if amount.nil? || at.nil?

      Gift.new(id: id, source: Gifts::MIGHTYCAUSE, amount: amount, at: at,
               payment: Gifts.payment_for(row["Payment Method"]), note: note(row), refund: presence(row["Refund"]))
    end

    # "$ 1,000.00" is 1000.0. Nil when there is no number.
    def amount(value)
      digits = text(value).delete("^0-9.")
      digits.match?(/\d/) ? Float(digits).round(2) : nil
    end

    def time(date, clock)
      d = text(date).match(US_DATE)
      return nil if d.nil?

      t = text(clock).match(CLOCK) || [nil, 0, 0, 0]
      Pacific.time(d[3].to_i, d[1].to_i, d[2].to_i, t[1].to_i, t[2].to_i, t[3].to_i)
    end

    # What the file says about the gift, for the transaction's note: the
    # event, the designation and any dedication.
    def note(row)
      dedication = [presence(row["Dedication Type"]), presence(row["Dedication Name"])].compact.join(" ")
      parts = [presence(row["Giving Event Name"]), presence(row["Designation"]), presence(dedication)]
      presence(parts.compact.join("; "))
    end

    def presence(value)
      value = text(value)
      value.empty? ? nil : value
    end

    # A spreadsheet turns a ZIP code into a number and drops a leading zero.
    def zip(value)
      code = text(value)
      code.match?(/\A\d{3,4}\z/) ? code.rjust(5, "0") : code
    end

    def text(value)
      value.to_s.strip
    end
  end
end
