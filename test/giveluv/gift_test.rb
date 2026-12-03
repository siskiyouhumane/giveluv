# frozen_string_literal: true

require "test_helper"

module Giveluv
  class GiftTest < Minitest::Test
    def test_the_note_carries_the_id_first_and_reads_back
      gift = Gift.new(id: "24617235", amount: 25, at: Time.now, note: "General Fund")

      assert_equal "Mightycause #24617235: General Fund", gift.internal_note
      assert_equal "24617235", Gifts.id_in(gift.internal_note)
      assert_equal "24617235", Gifts.id_in("paid by check; Mightycause #24617235")
      assert_nil Gifts.id_in("Mightycause gift")
      assert_nil Gifts.id_in(nil)
    end

    def test_the_id_of_a_transaction_comes_from_its_external_id_under_our_label_or_else_its_note
      labelled = ::Givebutter::Transaction.new("external_id" => { "label" => "Mightycause", "external_id" => "7" },
                                               "internal_note" => "Mightycause #8")
      unlabelled = ::Givebutter::Transaction.new("external_id" => { "external_id" => "7" })
      foreign = ::Givebutter::Transaction.new("external_id" => { "label" => "Bloomerang", "external_id" => "7" },
                                              "internal_note" => "Mightycause #8")
      bare = ::Givebutter::Transaction.new("external_id" => "9")

      assert_equal "7", Gifts.id_of(labelled)
      assert_equal "7", Gifts.id_of(unlabelled)
      assert_equal "8", Gifts.id_of(foreign)
      assert_equal "9", Gifts.id_of(bare)
      assert_nil Gifts.id_of(::Givebutter::Transaction.new("external_id" => nil, "internal_note" => "Gala"))
    end

    def test_payment_methods_map_to_givebutters
      assert_equal(%w[card ach check cash other other], ["Credit Card", "Bank Account", "Check", "cash",
                                                         "Donor Advised Fund", nil].map { |m| Gifts.payment_for(m) })
    end

    def test_amounts_are_written_as_money
      assert_equal "$5294.76", Gift.new(id: "1", amount: 5294.76, at: Time.now).amount_text
      assert_equal "$25.00", Gift.new(id: "1", amount: 25, at: Time.now).amount_text
    end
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
