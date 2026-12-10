# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ShelterluvDonationsExportTest < Minitest::Test
    # The columns of Shelterluv's Donations Taken report, in its order.
    HEADERS = ["Item Name", "Transaction ID", "Transaction Type", "Transaction Date", "Fund / GL Code", "Department",
               "Donation Amount", "By (User)", "Cash Drawer", "Payment Type", "Donation Memo", "Person ID",
               "Person First Name", "Person Last Name", "Person Street Address 1", "Person Street Address 2",
               "Person City", "Person State", "Person Zip", "Person Home Phone", "Person Cell Phone",
               "Person Work Phone", "Person Primary Email"].freeze

    DAY = Time.utc(2026, 11, 30)

    def test_a_row_is_a_donor_carrying_the_gift
      person = export(row(id: "SISK-T-138", amount: 25, fund: "Monthly Donors", memo: "Monthly gift",
                          address: ["12 Main St", "Apt 4", "Yreka", "CA", 96_097], cell: "(530) 555-0100",
                          email: " Pat@Example.com ")).people.first

      assert_equal Person.new(id: "SISK-T-138", first_name: "Pat", last_name: "Donor", email: "pat@example.com",
                              raw_email: "Pat@Example.com", phone: "+15305550100", raw_phone: "(530) 555-0100",
                              address: Address.new(street: "12 Main St", unit: "Apt 4", city: "Yreka", state: "CA",
                                                   zip: "96097"),
                              gift: Gift.new(id: "SISK-T-138", source: "Shelterluv", amount: 25.0,
                                             at: Time.new(2026, 11, 30, 0, 0, 0, "-08:00"), payment: "card",
                                             note: "Monthly Donors; Monthly gift")), person
      assert_equal "Shelterluv #SISK-T-138: Monthly Donors; Monthly gift", person.gift.internal_note
      assert_equal %w[Shelterluv SISK-T-138], person.gift.key
    end

    def test_a_fee_covered_on_top_of_a_donation_is_noted_and_counted_but_is_no_part_of_the_gift
      export = export(row(id: "SISK-T-5", item: "Covered Fee Donation", amount: 1.03, fund: "Fund Not Assigned",
                          memo: "Donation added by customer during Shelterluv checkout."),
                      row(id: "SISK-T-5", amount: 25, fund: "General Donation",
                          memo: "Donation added by customer during Shelterluv checkout."))
      gift = export.people.first.gift

      assert_equal 1, export.size
      assert_in_delta 25.0, gift.amount
      assert_equal "General Donation; the donor also covered a card fee of $1.03; Donation added by customer " \
                   "during Shelterluv checkout.", gift.note
      assert_equal [ShelterluvDonationsExport::LeftOut.new(reason: :fee_beside, count: 1, total: 1.03)],
                   export.left_out
    end

    def test_a_covered_fee_with_no_donation_alongside_is_left_out_unless_asked_for
      rows = [row(id: "SISK-T-7", item: "Covered Fee Donation", amount: 4.19, fund: "Adoption"),
              row(id: "SISK-T-8", amount: 10, donor: "SISK-P-2", first: "Sam")]
      export = export(*rows)

      assert_equal ["SISK-T-8"], export.people.map(&:id)
      assert_equal [ShelterluvDonationsExport::LeftOut.new(reason: :fee_alone, count: 1, total: 4.19)],
                   export.left_out

      with = export(*rows, fees_alone: true)

      assert_equal([[4.19, "Adoption; Covered Fee Donation"], [10.0, "General Donation"]],
                   with.people.map { |person| [person.gift.amount, person.gift.note] })
      assert_empty with.left_out
    end

    def test_payment_types_become_givebutters_methods_and_a_check_keeps_its_number
      gifts = gifts_in(row(id: "SISK-T-1", payment: "Shelterpay Credit/Debit"),
                       row(id: "SISK-T-2", payment: "Check (3141)", fund: "Fund Not Assigned"),
                       row(id: "SISK-T-3", payment: "Cash"),
                       row(id: "SISK-T-4", payment: "External Reader Credit/Debit"),
                       row(id: "SISK-T-5", payment: "Check"), row(id: "SISK-T-6", payment: "Money Order"),
                       row(id: "SISK-T-7", payment: nil))

      assert_equal %w[card check cash card check other other], gifts.map(&:payment)
      assert_equal ["General Donation", "check 3141", "General Donation", "General Donation", "General Donation",
                    "General Donation; paid by Money Order", "General Donation"], gifts.map(&:note)
    end

    def test_a_refund_cancels_the_latest_matching_donation_made_before_it
      export = export(row(id: "SISK-T-10", amount: 25), row(id: "SISK-T-20", amount: 25),
                      row(id: "SISK-T-30", amount: 25),
                      row(id: "SISK-T-25", item: "Refunded: Donation", type: "Refund", amount: -25))

      assert_equal({ "SISK-T-10" => nil, "SISK-T-20" => "refunded", "SISK-T-30" => nil },
                   export.people.to_h { |person| [person.id, person.gift.refund] })
      assert_equal([25.0, 25.0, 25.0], export.people.map { |person| person.gift.amount })
      assert_empty export.unmatched_refunds
    end

    def test_a_refund_only_cancels_the_same_donors_same_item_of_the_same_amount
      export = export(row(id: "SISK-T-10", amount: 25, donor: "SISK-P-2"), row(id: "SISK-T-11", amount: 30),
                      row(id: "SISK-T-12", item: "Covered Fee Donation", amount: 25),
                      row(id: "SISK-T-20", item: "Refunded: Donation", type: "Refund", amount: -25))

      assert_empty(export.people.select { |person| person.gift.refunded? })
      assert_equal [ShelterluvDonationsExport::Refund.new(id: "SISK-T-20", amount: 25.0,
                                                          at: Time.new(2026, 11, 30, 0, 0, 0, "-08:00"),
                                                          name: "Pat Donor")], export.unmatched_refunds
    end

    def test_a_donation_and_its_fee_refunded_in_two_transactions_is_refunded_and_nothing_is_left_of_the_fee
      export = export(row(id: "SISK-T-10", amount: 50),
                      row(id: "SISK-T-10", item: "Covered Fee Donation", amount: 2),
                      row(id: "SISK-T-11", item: "Refunded: Donation", type: "Refund", amount: -50),
                      row(id: "SISK-T-12", item: "Refunded: Covered Fee Donation", type: "Refund", amount: -2))

      assert_equal([[50.0, "refunded"]], export.people.map { |person| [person.gift.amount, person.gift.refund] })
      assert_empty export.left_out
      assert_empty export.unmatched_refunds
    end

    def test_a_donation_refunded_while_its_covered_fee_was_kept_is_refunded_all_the_same
      export = export(row(id: "SISK-T-10", amount: 50),
                      row(id: "SISK-T-10", item: "Covered Fee Donation", amount: 3.92),
                      row(id: "SISK-T-11", item: "Refunded: Donation", type: "Refund", amount: -50))
      gift = export.people.first.gift

      assert_equal [50.0, "refunded"], [gift.amount, gift.refund]
      assert_equal [ShelterluvDonationsExport::LeftOut.new(reason: :fee_beside, count: 1, total: 3.92)],
                   export.left_out
    end

    def test_a_transaction_of_two_donations_with_one_refunded_is_a_gift_of_the_other
      gifts = gifts_in(row(id: "SISK-T-10", amount: 50, memo: "Dog food"), row(id: "SISK-T-10", amount: 20),
                       row(id: "SISK-T-11", item: "Refunded: Donation", type: "Refund", amount: -20))

      assert_equal [50.0], gifts.map(&:amount)
      refute_predicate gifts.first, :refunded?
      assert_equal "General Donation; Dog food; $20.00 of it refunded", gifts.first.note
    end

    def test_a_void_cancels_the_donation_in_its_own_transaction
      gifts = gifts_in(row(id: "SISK-T-9", amount: 40), row(id: "SISK-T-10", amount: 40),
                       row(id: "SISK-T-10", item: "Voided: Donation", type: "Void", amount: -40))

      assert_equal [nil, "voided"], gifts.map(&:refund)
    end

    def test_a_donors_transactions_come_together_oldest_first_whatever_the_order_of_the_file
      people = export(row(id: "SISK-T-30"), row(id: "SISK-T-20", donor: "SISK-P-2", first: "Sam"),
                      row(id: "SISK-T-10"), row(id: "SISK-T-5", donor: "SISK-P-2", first: "Sam")).people

      assert_equal %w[SISK-T-5 SISK-T-20 SISK-T-10 SISK-T-30], people.map(&:id)
    end

    def test_funds_and_donors_named_in_the_settings_are_left_out_and_counted
      export = export(row(id: "SISK-T-1", amount: 32_200, fund: "Grant (Development)"),
                      row(id: "SISK-T-2", amount: 20, donor: "SISK-P-1", first: "Test", last: "Person"),
                      row(id: "SISK-T-3", amount: 5),
                      row(id: "SISK-T-4", item: "Refunded: Donation", type: "Refund", amount: -7, donor: "SISK-P-1"),
                      ignore_funds: ["grant (development)"], ignore_donors: ["sisk-p-1"])

      assert_equal ["SISK-T-3"], export.people.map(&:id)
      assert_equal [ShelterluvDonationsExport::LeftOut.new(reason: :fund, count: 1, total: 32_200.0),
                    ShelterluvDonationsExport::LeftOut.new(reason: :donor, count: 1, total: 20.0)], export.left_out
      assert_empty export.unmatched_refunds
    end

    def test_what_is_recorded_and_what_is_left_out_add_up_to_the_report
      rows = [row(id: "SISK-T-1", amount: 25), row(id: "SISK-T-1", item: "Covered Fee Donation", amount: 1.03),
              row(id: "SISK-T-2", amount: 500, fund: "Impound"),
              row(id: "SISK-T-2", item: "Covered Fee Donation", amount: 18.9, fund: "Impound"),
              row(id: "SISK-T-3", item: "Covered Fee Donation", amount: 4.19),
              row(id: "SISK-T-4", amount: 40), row(id: "SISK-T-5", item: "Refunded: Donation", amount: -40)]
      export = export(*rows, ignore_funds: ["Impound"])
      recorded = export.people.map(&:gift).reject(&:refunded?).sum(&:amount)

      assert_equal({ fee_beside: 1.03, fund: 518.9, fee_alone: 4.19 },
                   export.left_out.to_h { |left| [left.reason, left.total] })
      assert_in_delta rows.sum { |cells| cells[6] }, recorded + export.left_out.sum(&:total)
    end

    def test_single_transactions_named_in_the_settings_are_left_out_and_counted
      export = export(row(id: "SISK-T-41", amount: 300, payment: "Check (3141)"),
                      row(id: "SISK-T-42", amount: 5),
                      row(id: "SISK-T-43", item: "Refunded: Donation", type: "Refund", amount: -50),
                      ignore_transactions: ["sisk-t-41", " SISK-T-43 "])

      assert_equal ["SISK-T-42"], export.people.map(&:id)
      assert_equal [ShelterluvDonationsExport::LeftOut.new(reason: :transaction, count: 1, total: 300.0)],
                   export.left_out
      assert_empty export.unmatched_refunds
    end

    def test_the_first_usable_phone_is_taken_cell_before_home_before_work
      people = export(row(id: "SISK-T-1", cell: "555-0100", home: "530 555 0101", work: "530 555 0102"),
                      row(id: "SISK-T-2", donor: "SISK-P-2", cell: "555-0100"),
                      row(id: "SISK-T-3", donor: "SISK-P-3", work: 5_305_550_102)).people

      assert_equal ["+15305550101", nil, "+15305550102"], people.map(&:phone)
      assert_equal ["530 555 0101", "555-0100", "5305550102"], people.map(&:raw_phone)
    end

    def test_a_donor_without_an_email_is_known_by_name
      person = export(row(id: "SISK-T-1", first: "CHRIS", last: "CHECK", email: nil)).people.first

      assert_nil person.email
      assert_nil person.raw_email
      assert_equal "name:chrischeck", person.key
      assert_equal "Chris Check", person.name
    end

    def test_amounts_and_dates_written_as_text_are_read_as_a_csv_has_them
      gifts = gifts_in(row(id: "SISK-T-1", amount: "$1,250.50", date: "11/30/2026"),
                       row(id: "SISK-T-2", amount: "25", date: "2026-07-04"))

      assert_equal [1250.5, 25.0], gifts.map(&:amount)
      assert_equal [Time.new(2026, 11, 30, 0, 0, 0, "-08:00"), Time.new(2026, 7, 4, 0, 0, 0, "-07:00")], gifts.map(&:at)
    end

    def test_a_negative_amount_written_as_text_is_a_refund
      gifts = gifts_in(row(id: "SISK-T-1", amount: "$25.00"),
                       row(id: "SISK-T-2", item: "Refunded: Donation", amount: "($25.00)"),
                       row(id: "SISK-T-3", amount: 30),
                       row(id: "SISK-T-4", item: "Refunded: Donation", amount: "-30"))

      assert_equal %w[refunded refunded], gifts.map(&:refund)
    end

    def test_a_row_without_an_amount_or_a_line_of_totals_is_passed_over
      totals = Array.new(HEADERS.size).tap { |cells| cells[HEADERS.index("Donation Amount")] = 35 }
      export = export(row(id: "SISK-T-1", amount: 0), row(id: "SISK-T-2", amount: 35), totals)

      assert_equal ["SISK-T-2"], export.people.map(&:id)
    end

    def test_a_donation_that_cannot_be_read_stops_the_run_rather_than_being_dropped
      amount = assert_raises(ExportError) { export(row(id: "SISK-T-1", amount: "lots"), path: "d.xlsx") }
      date = assert_raises(ExportError) { export(row(id: "SISK-T-2", date: "soon"), path: "d.xlsx") }
      id = assert_raises(ExportError) { export(row(id: nil), path: "d.xlsx") }

      assert_equal 'd.xlsx: transaction SISK-T-1 has an unreadable Donation Amount: "lots"', amount.message
      assert_equal 'd.xlsx: transaction SISK-T-2 has an unreadable Transaction Date: "soon"', date.message
      assert_equal "d.xlsx has a donation without a Transaction ID", id.message
    end

    def test_a_transaction_in_two_overlapping_reports_is_taken_from_the_first
      first = Table.new([HEADERS, row(id: "SISK-T-1", amount: 10), row(id: "SISK-T-2", amount: 20)])
      second = Table.new([HEADERS, row(id: "SISK-T-2", amount: 20), row(id: "SISK-T-3", amount: 30)])

      export = ShelterluvDonationsExport.new(first, second)

      assert_equal %w[SISK-T-1 SISK-T-2 SISK-T-3], export.people.map(&:id)
      assert_equal 3, export.size
    end

    def test_a_long_memo_is_cut_to_fit_a_note
      gift = gifts_in(row(id: "SISK-T-1", memo: "x" * 2000)).first

      assert_equal ShelterluvDonationsExport::NOTE_LENGTH, gift.note.size
    end

    def test_a_missing_column_is_reported_with_what_the_report_should_hold
      table = Table.new([HEADERS - ["Transaction ID"], []], path: "donations.xlsx")

      error = assert_raises(ExportError) { ShelterluvDonationsExport.new(table) }

      assert_includes error.message, "donations.xlsx is missing the Transaction ID column."
      assert_includes error.message, "A Shelterluv Donations Taken report must include these columns: Transaction ID,"
    end

    def test_loads_a_spreadsheet_from_disk
      Dir.mktmpdir("giveluv-donations") do |dir|
        path = TestSupport::Xlsx.write(File.join(dir, "donations-taken.xlsx"), [HEADERS, row(id: "SISK-T-1")])

        gift = ShelterluvDonationsExport.load(path, fees_alone: true).people.first.gift

        assert_equal [25.0, Time.new(2026, 11, 30, 0, 0, 0, "-08:00")], [gift.amount, gift.at]
      end
    end

    private

    # One row of the report, as a spreadsheet gives it: the date a Time at
    # midnight, the amount a number.
    def row(id: "SISK-T-1", item: "Donation", type: "Sale", date: DAY, fund: "General Donation", amount: 25,
            payment: "Shelterpay Credit/Debit", memo: nil, donor: "SISK-P-28", first: "Pat", last: "Donor",
            address: Array.new(5), home: nil, cell: nil, work: nil, email: "pat@example.com")
      [item, id, type, date, fund, "Shelter", amount, "sisk.staff", nil, payment, memo, donor, first, last, *address,
       home, cell, work, email]
    end

    def export(*rows, path: nil, **settings)
      ShelterluvDonationsExport.new(Table.new([HEADERS, *rows], path: path), **settings)
    end

    def gifts_in(*rows) = export(*rows).people.map(&:gift)
  end
end
