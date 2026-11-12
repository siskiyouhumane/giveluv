# frozen_string_literal: true

require "test_helper"

module Giveluv
  class EmailTest < Minitest::Test
    def test_lowercases_and_trims
      assert_equal "pat@example.com", Email.normalize("  Pat@Example.COM \n")
    end

    def test_accepts_subdomains_and_plus_addressing
      assert_equal "pat+cats@mail.example.co.uk", Email.normalize("pat+cats@mail.example.co.uk")
    end

    def test_blank_values_are_nil
      assert_nil Email.normalize(nil)
      assert_nil Email.normalize("")
      assert_nil Email.normalize("   ")
    end

    def test_values_that_are_not_addresses_are_nil
      ["none", "pat@", "@example.com", "pat@example", "pat @example.com", "pat@@example.com",
       "pat@example..com", "pat@example.com, sam@example.com"].each do |value|
        assert_nil Email.normalize(value), "expected #{value.inspect} to be rejected"
      end
    end
  end
end
