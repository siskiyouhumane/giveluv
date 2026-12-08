# frozen_string_literal: true

require "test_helper"

module Giveluv
  class MightycauseExportTest < Minitest::Test
    HEADERS = ["Tracking #", "Type", "Donor First Name", "Donor Last Name", "Address", "City", "State", "Zip",
               "Country", "Email", "Amount", "Primary Phone Number (ID9681)"].freeze

    GIFT_HEADERS = ["Tracking #", "Donor First Name", "Donor Last Name", "Email", "Amount", "Date", "Time (Pacific)",
                    "Payment Method", "Giving Event Name", "Designation", "Dedication Type", "Dedication Name",
                    "Refund"].freeze

    def test_builds_a_person_from_a_donation_row
      person = export([["24617235", "Online", "Brenda", "Ling", "P.O. Box 67", "Castella", "CA", "96017", "USA",
                        " BLeigh@Example.com ", "$ 25.00", "530 312 4313"]], tags: ["GT2026"]).people.first

      assert_nil person.gift # the file has no Date column

      assert_equal Person.new(id: "24617235", first_name: "Brenda", last_name: "Ling",
                              email: "bleigh@example.com", raw_email: "BLeigh@Example.com",
                              phone: "+15303124313", raw_phone: "530 312 4313",
                              address: Address.new(street: "P.O. Box 67", unit: nil,
                                                   city: "Castella", state: "CA",
                                                   zip: "96017"),
                              attributes: ["GT2026"]), person
    end

    def test_the_phone_column_is_found_however_the_form_field_is_numbered
      table = Table.new([["Tracking #", "Donor First Name", "Donor Last Name", "Email", "Primary Phone Number (ID1)"],
                         ["1", "Pat", "Donor", "pat@example.com", "(530) 555-0100"]])

      assert_equal "+15305550100", MightycauseExport.new(table).people.first.phone
    end

    def test_a_file_without_a_phone_column_still_reads
      table = Table.new([["Tracking #", "Donor First Name", "Donor Last Name", "Email"],
                         ["1", "Pat", "Donor", "pat@example.com"]])

      person = MightycauseExport.new(table).people.first

      assert_nil person.phone
      assert_nil person.raw_phone
      assert_nil person.address
    end

    def test_an_anonymous_gift_is_marked_and_has_no_usable_email
      person = export([["2", "Online", "Anonymous", "Anonymous", "Anonymous", "Mt Shasta", "CA", "96067", "USA",
                        "Anonymous", "$ 500.00", "Anonymous"]]).people.first

      assert_predicate person, :anonymous?
      assert_nil person.email
      assert_equal "Anonymous", person.raw_email
      assert_nil person.phone
    end

    def test_a_donor_without_an_email_is_not_anonymous
      person = export([["3", "Offline", "Chris", "Check", "3 Pine St", "Yreka", "CA", "96097", "USA", "", "$ 100.00",
                        ""]]).people.first

      refute_predicate person, :anonymous?
      assert_nil person.email
      assert_nil person.raw_email
      assert_equal "name:chrischeck", person.key
    end

    def test_a_zip_code_that_lost_its_leading_zero_is_restored
      person = export([["3", "Online", "Pat", "Donor", "1 Main St", "Boston", "MA", 2134, "USA", "pat@example.com",
                        "$ 5.00", ""]]).people.first

      assert_equal "02134", person.address.zip
    end

    def test_blank_tags_are_dropped
      assert_equal ["GT2026"], export([row], tags: ["GT2026", " ", ""]).people.first.attributes
      assert_empty export([row]).people.first.attributes
    end

    def test_every_row_is_read_in_order_across_files
      first = Table.new([HEADERS, row(id: "1"), row(id: "2")])
      second = Table.new([HEADERS, row(id: "3")])

      assert_equal %w[1 2 3], MightycauseExport.new(first, second).people.map(&:id)
    end

    def test_reads_the_gift_from_a_row_in_pacific_time
      table = Table.new([GIFT_HEADERS, ["24617235", "Pat", "Donor", "pat@example.com", "$ 1,000.50", "12/01/2026",
                                        "20:00:37", "Credit Card", "North State Giving Tuesday 2026",
                                        "General Fund", "On behalf of", "Mr. Moe Money", ""]])

      gift = MightycauseExport.new(table).people.first.gift

      assert_equal Gift.new(id: "24617235", amount: 1000.5, at: Time.new(2026, 12, 1, 20, 0, 37, "-08:00"),
                            payment: "card", note: "North State Giving Tuesday 2026; General Fund; On behalf of " \
                                                   "Mr. Moe Money"), gift
      assert_equal "2026-12-02T04:00:37Z", gift.at.getutc.iso8601
      refute_predicate gift, :refunded?
    end

    def test_a_gift_without_a_time_is_dated_midnight_pacific_and_other_methods_are_other
      table = Table.new([GIFT_HEADERS, ["1", "Pat", "Donor", "pat@example.com", "$ 50.00", "7/4/2026", "",
                                        "Donor Advised Fund", "", "", "", "", "yes"]])

      gift = MightycauseExport.new(table).people.first.gift

      assert_equal Time.new(2026, 7, 4, 0, 0, 0, "-07:00"), gift.at
      assert_equal "other", gift.payment
      assert_equal "Mightycause #1", gift.internal_note
      assert_predicate gift, :refunded?
    end

    def test_a_row_without_a_readable_amount_or_date_has_no_gift
      table = Table.new([GIFT_HEADERS, ["1", "Pat", "Donor", "pat@example.com", "", "12/01/2026", "", "", "", "", "",
                                        "", ""],
                         ["2", "Pat", "Donor", "pat@example.com", "$ 5.00", "soon", "", "", "", "", "", "", ""]])

      assert_equal [nil, nil], MightycauseExport.new(table).people.map(&:gift)
    end

    def test_a_missing_column_is_reported
      table = Table.new([["Tracking #", "Donor First Name", "Email"], ["1", "Pat", "pat@example.com"]], path: "d.csv")

      error = assert_raises(ExportError) { MightycauseExport.new(table) }

      assert_includes error.message, "d.csv is missing the Donor Last Name column."
    end

    def test_loads_a_csv_from_disk
      Dir.mktmpdir("giveluv-mightycause") do |dir|
        path = File.join(dir, "Donations.csv")
        CSV.open(path, "w") { |csv| csv << HEADERS << row }

        assert_equal ["pat@example.com"], MightycauseExport.load(path, tags: ["GT2026"]).people.map(&:email)
      end
    end

    private

    def row(id: "1")
      [id, "Online", "Pat", "Donor", "12 Main St", "Yreka", "CA", "96097", "USA", "pat@example.com", "$ 10.00",
       "530 555 0100"]
    end

    def export(rows, tags: [])
      MightycauseExport.new(Table.new([HEADERS, *rows]), tags: tags)
    end
  end
end
