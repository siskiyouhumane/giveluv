# frozen_string_literal: true

require "test_helper"

module Giveluv
  class GivebutterExportTest < Minitest::Test
    PEOPLE = ["Givebutter Contact ID", "First Name", "Last Name", "Primary Email", "Additional Emails", "Tags",
              "Engage Email Subscribed"].freeze
    COMPANIES = ["Givebutter Contact ID", "Company Name", "Point Of Contact First Name",
                 "Point Of Contact Primary Email", "Point Of Contact Additional Emails", "Primary Email",
                 "Additional Emails", "Tags", "Engage Email Subscribed"].freeze

    def test_builds_a_contact_from_a_people_row
      row = ["12345678", "Pat", "Adopter", "Pat@Example.com", "pat.work@example.com, pat@example.com",
             "Adopter, Giving Tuesday", "TRUE"]
      export = GivebutterExport.new([Table.new([PEOPLE, row])])

      assert_equal [Contact.new(id: "12345678", first_name: "Pat", last_name: "Adopter",
                                emails: ["pat@example.com", "pat.work@example.com"],
                                tags: ["Adopter", "Giving Tuesday"], subscribed: true)], export.contacts.to_a
    end

    def test_false_and_blank_subscription_flags_are_unsubscribed
      export = GivebutterExport.new([Table.new([PEOPLE, ["1", "A", "B", "a@example.com", "", "", "FALSE"],
                                                ["2", "C", "D", "c@example.com", "", "", nil]])])

      assert_equal [false, false], export.contacts.map(&:subscribed)
    end

    def test_a_company_row_matches_on_its_own_and_its_contacts_emails
      export = GivebutterExport.new([Table.new([COMPANIES, ["99", "Acme Pet Supply", "Sam", "sam@acme.example",
                                                            "sam.home@example.com", "hello@acme.example", "", "donor",
                                                            "FALSE"]])])

      contact = export.contacts.first

      assert_equal ["Acme Pet Supply", ""], [contact.first_name, contact.last_name]
      assert_predicate contact, :company?
      assert_equal ["hello@acme.example", "sam@acme.example", "sam.home@example.com"], contact.emails
      assert_equal ["donor"], contact.tags
    end

    def test_contacts_from_every_file_are_listed_in_order
      people = Table.new([PEOPLE, ["1", "A", "B", "a@example.com", "", "", "TRUE"]])
      companies = Table.new([COMPANIES, ["2", "Acme", nil, nil, nil, "acme@example.com", "", "", "TRUE"]])

      assert_equal %w[1 2], GivebutterExport.new([people, companies]).contacts.map(&:id)
    end

    def test_a_people_file_without_name_columns_is_an_export_error
      table = Table.new([["Givebutter Contact ID", "Primary Email", "Additional Emails", "Tags",
                          "Engage Email Subscribed"]], path: "contacts.csv")

      error = assert_raises(ExportError) { GivebutterExport.new([table]) }

      assert_includes error.message, "contacts.csv has none of these: First Name and Last Name; Company Name."
    end

    def test_a_file_that_is_not_a_givebutter_export_is_an_export_error
      error = assert_raises(ExportError) { GivebutterExport.new([Table.new([%w[Name Email]], path: "other.csv")]) }

      assert_includes error.message, "other.csv is missing the Givebutter Contact ID, Primary Email, Additional " \
                                     "Emails, Tags and Engage Email Subscribed columns."
    end
  end
end
