# frozen_string_literal: true

module Giveluv
  # Contacts read from Givebutter's CSV exports instead of the API. It
  # answers the same `contacts` as Client, so a dry run or report can
  # dedupe against the account without an API key. It can't write.
  #
  # Givebutter exports people and companies as separate files; pass both.
  # Every email on a row counts for matching, including a company's point
  # of contact. The exports don't carry phone numbers and addresses in a
  # form giveluv reads, so a report from them lists every Shelterluv phone
  # and address as one to add.
  class GivebutterExport
    PERSON_COLUMNS = ["First Name", "Last Name"].freeze
    COMPANY_COLUMN = "Company Name"
    CONTACT_EMAILS = ["Point Of Contact Primary Email", "Point Of Contact Additional Emails"].freeze
    COLUMNS = Columns.new("Givebutter contact export",
                          required: ["Givebutter Contact ID", "Primary Email", "Additional Emails", "Tags",
                                     "Engage Email Subscribed"],
                          either: [PERSON_COLUMNS, [COMPANY_COLUMN]], optional: CONTACT_EMAILS)

    def self.load(*paths) = new(paths.map { |path| Table.load(path) })

    def initialize(tables)
      @contacts = tables.flat_map { |table| contacts_in(table) }
    end

    def contacts = @contacts.each

    private

    def contacts_in(table)
      COLUMNS.check!(table)
      company = table.column?(COMPANY_COLUMN)
      table.map { |row| contact(row, company: company) }
    end

    def contact(row, company:)
      first_name, last_name = company ? [row[COMPANY_COLUMN], ""] : PERSON_COLUMNS.map { |column| row[column] }
      Contact.from_api(
        "id" => row["Givebutter Contact ID"], "type" => company ? "company" : "individual",
        "first_name" => first_name, "last_name" => last_name,
        "primary_email" => row["Primary Email"], "emails" => additional_emails(row),
        "tags" => row["Tags"], "is_email_subscribed" => row["Engage Email Subscribed"].to_s.casecmp?("true")
      )
    end

    def additional_emails(row)
      ["Additional Emails", *CONTACT_EMAILS].flat_map { |column| row[column].to_s.split(",") }
    end
  end
end
