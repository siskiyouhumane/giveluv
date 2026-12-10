# frozen_string_literal: true

require "test_helper"

module Giveluv
  class GiftTest < Minitest::Test
    def test_the_note_carries_the_source_and_id_first_and_reads_back
      gift = Gift.new(id: "24617235", amount: 25, at: Time.now, note: "General Fund")

      assert_equal "Mightycause #24617235: General Fund", gift.internal_note
      assert_equal [gift.key], Gifts.keys_in(gift.internal_note)
      assert_equal [%w[Mightycause 24617235]], Gifts.keys_in("paid by check; Mightycause #24617235")
      assert_empty Gifts.keys_in("Mightycause gift")
      assert_empty Gifts.keys_in(nil)
    end

    def test_a_gift_is_known_by_its_source_as_well_as_its_id
      mightycause = Gift.new(id: "138", amount: 25, at: Time.now)
      shelterluv = Gift.new(id: " SISK-T-138 ", amount: 25, at: Time.now, source: Gifts::SHELTERLUV,
                            note: "Monthly Donors")

      assert_equal %w[Mightycause 138], mightycause.key
      assert_equal %w[Shelterluv SISK-T-138], shelterluv.key
      refute_equal mightycause.key, Gift.new(id: "138", amount: 25, at: Time.now, source: Gifts::SHELTERLUV).key
      assert_equal "Shelterluv # SISK-T-138 : Monthly Donors", shelterluv.internal_note
      assert_equal [shelterluv.key], Gifts.keys_in("Shelterluv #SISK-T-138: Monthly Donors")
      assert_equal %w[Shelterluv SISK-T-138], Gifts.key("shelterluv", "SISK-T-138")
    end

    def test_the_gift_a_transaction_stands_for_comes_from_its_external_id_under_a_source_or_else_its_note
      labelled = transaction("external_id" => { "label" => "Mightycause", "external_id" => "7" },
                             "internal_note" => "Mightycause #8")
      shelterluv = transaction("external_id" => { "label" => "Shelterluv", "external_id" => "SISK-T-7" })
      foreign = transaction("external_id" => { "label" => "Bloomerang", "external_id" => "7" },
                            "internal_note" => "Mightycause #8")

      assert_equal [%w[Mightycause 7]], Gifts.keys_of(labelled)
      assert_equal [%w[Shelterluv SISK-T-7]], Gifts.keys_of(shelterluv)
      assert_equal [%w[Mightycause 8]], Gifts.keys_of(foreign)
      assert_empty Gifts.keys_of(transaction("external_id" => nil, "internal_note" => "Gala"))
    end

    def test_an_external_id_without_a_label_could_be_any_sources
      both = [%w[Mightycause 9], %w[Shelterluv 9]]

      assert_equal both, Gifts.keys_of(transaction("external_id" => { "external_id" => "9" }))
      assert_equal both, Gifts.keys_of(transaction("external_id" => "9"))
    end

    def test_payment_methods_map_to_givebutters
      assert_equal(%w[card ach check cash other other], ["Credit Card", "Bank Account", "Check", "cash",
                                                         "Donor Advised Fund", nil].map { |m| Gifts.payment_for(m) })
    end

    def test_amounts_are_written_as_money
      assert_equal "$5294.76", Gift.new(id: "1", amount: 5294.76, at: Time.now).amount_text
      assert_equal "$25.00", Gift.new(id: "1", amount: 25, at: Time.now).amount_text
    end

    private

    def transaction(attributes) = ::Givebutter::Transaction.new(attributes)
  end

  class PacificTest < Minitest::Test
    def test_standard_time_in_winter_and_daylight_time_in_summer
      assert_equal "-08:00", Pacific.offset(2026, 12, 1, 20)
      assert_equal "-07:00", Pacific.offset(2026, 7, 4, 12)
    end

    def test_the_switch_falls_on_the_second_sunday_of_march_and_the_first_of_november
      assert_equal "-08:00", Pacific.offset(2026, 3, 8, 1)
      assert_equal "-07:00", Pacific.offset(2026, 3, 8, 2)
      assert_equal "-07:00", Pacific.offset(2026, 11, 1, 1)
      assert_equal "-08:00", Pacific.offset(2026, 11, 1, 2)
      assert_equal 14, Pacific.nth_sunday(2027, 3, 2)
      assert_equal 7, Pacific.nth_sunday(2027, 11, 1)
    end

    def test_builds_a_time_with_the_right_offset
      assert_equal Time.new(2026, 12, 1, 20, 0, 37, "-08:00"), Pacific.time(2026, 12, 1, 20, 0, 37)
      assert_equal Time.new(2026, 7, 4, 0, 0, 0, "-07:00"), Pacific.time(2026, 7, 4)
    end
  end
end
