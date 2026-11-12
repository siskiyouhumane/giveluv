# frozen_string_literal: true

require "test_helper"

module Giveluv
  class PhoneTest < Minitest::Test
    def test_north_american_numbers_however_they_were_typed
      ["(530) 555-0100", "530-555-0100", "530.555.0100", "530 555 0100", "5305550100", " 530-555-0100 ",
       "1-530-555-0100", "1 (530) 555-0100", "15305550100", "+1 530 555 0100", "+1-530-555-0100",
       "+15305550100"].each do |typed|
        assert_equal "+15305550100", Phone.normalize(typed), "expected #{typed.inspect} to normalize"
      end
    end

    def test_extensions_are_dropped
      ["530-555-0100 x12", "530-555-0100x12", "530-555-0100 ext. 12", "530-555-0100 ext 12",
       "530-555-0100 extension 12", "530-555-0100 #12", "(530) 555-0100 X 12"].each do |typed|
        assert_equal "+15305550100", Phone.normalize(typed), "expected #{typed.inspect} to normalize"
      end
    end

    def test_other_countries_need_a_plus_and_keep_their_country_code
      assert_equal "+442079460958", Phone.normalize("+44 20 7946 0958")
      assert_equal "+61291234567", Phone.normalize("+61 (2) 9123-4567")
    end

    def test_without_a_plus_a_foreign_looking_number_is_not_guessed_at
      assert_nil Phone.normalize("44 20 7946 0958")
      assert_nil Phone.normalize("011 44 20 7946 0958")
    end

    def test_numbers_that_are_not_one_complete_phone_number_are_nil
      {
        "555-0100" => "no area code",
        "530-555-010" => "too short",
        "530-555-01000" => "too long",
        "2-530-555-0100" => "eleven digits not starting with 1",
        "030-555-0100" => "area code starting with 0",
        "130-555-0100" => "area code starting with 1",
        "530-155-0100" => "exchange starting with 1",
        "530-055-0100" => "exchange starting with 0",
        "+1 555 0100" => "+1 without an area code",
        "530-555-0100 / 530-555-0199" => "two numbers",
        "+012345678" => "country code starting with 0",
        "+1234567" => "international but too short",
        "+1234567890123456" => "international but too long",
        "call the shelter" => "no digits",
        "" => "empty",
        nil => "nil"
      }.each do |typed, why|
        assert_nil Phone.normalize(typed), "expected #{typed.inspect} to be rejected: #{why}"
      end
    end

    def test_display_writes_north_american_numbers_the_familiar_way
      assert_equal "(530) 555-0100", Phone.display("+15305550100")
    end

    def test_display_leaves_other_numbers_alone
      assert_equal "+442079460958", Phone.display("+442079460958")
      assert_nil Phone.display(nil)
    end
  end
end
